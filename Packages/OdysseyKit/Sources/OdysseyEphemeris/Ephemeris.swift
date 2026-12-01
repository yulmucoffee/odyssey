import Foundation
import OdysseyCore

/// Geocentric astrometric position of a solar-system body.
public struct EquatorialPosition: Sendable, Hashable, Codable {
    /// Right ascension, degrees in [0, 360), J2000 equator and equinox.
    public var ra: Double
    /// Declination, degrees, J2000.
    public var dec: Double
    /// Distance from Earth's centre, astronomical units.
    public var distanceAU: Double

    public init(ra: Double, dec: Double, distanceAU: Double) {
        self.ra = ra; self.dec = dec; self.distanceAU = distanceAU
    }

    public var distanceKm: Double { distanceAU * Ephemeris.kmPerAU }
    public var distanceLy: Double { distanceAU / Ephemeris.auPerLightYear }
}

/// Low-precision ephemerides for the solar tour (Moon…Pluto).
///
/// - Planets: JPL "Approximate Positions of the Planets" (E. M. Standish), Table 1 Keplerian
///   elements valid 1800–2050, with one-step light-time correction. US-government work, public domain.
///   Error against a full ephemeris: under 0.02° for Mercury–Mars, Uranus, Neptune; up to ~0.2° for
///   Jupiter and Saturn (no mutual perturbations). Outside 1800–2050 accuracy degrades slowly.
/// - Moon: Astronomical Almanac low-precision formulae (~0.3° and ~0.3 % in distance), precessed to J2000.
///
/// Positions are geometric-astrometric (no aberration or nutation), which is far below what the
/// window renderer can resolve.
public enum Ephemeris {
    public static let kmPerAU = 149_597_870.7
    /// Julian-year light-year in AU (9.4607304725808e12 km / kmPerAU).
    public static let auPerLightYear = 9.460_730_472_580_8e12 / kmPerAU
    static let speedOfLightAUPerDay = 173.144_632_684_669_3
    static let julianDateUnixEpoch = 2_440_587.5
    static let j2000 = 2_451_545.0
    /// TT − UTC (32.184 s + 37 leap seconds since 2017). Good to ~1 s, which is irrelevant here.
    static let ttMinusUTC: TimeInterval = 69.184
    /// Mean obliquity of the ecliptic at J2000.
    static let obliquityJ2000 = 23.439_28 * .pi / 180

    /// Position of `body` as seen from Earth at `date`.
    public static func position(of body: SolarBody, at date: Date) -> EquatorialPosition {
        let jd = julianDateTT(date)
        switch body {
        case .moon: return moon(jdTT: jd)
        default: return planet(Elements.of(body), jdTT: jd)
        }
    }

    /// Julian date in Terrestrial Time.
    public static func julianDateTT(_ date: Date) -> Double {
        (date.timeIntervalSince1970 + ttMinusUTC) / 86_400 + julianDateUnixEpoch
    }

    // MARK: Planets

    static func planet(_ el: Elements, jdTT jd: Double) -> EquatorialPosition {
        let t = (jd - j2000) / 36_525
        let earth = Elements.earthMoonBarycenter.heliocentricEcliptic(centuries: t)
        var delta = SIMD3<Double>.zero
        var lightTimeDays = 0.0
        for _ in 0 ..< 2 {
            delta = el.heliocentricEcliptic(centuries: t - lightTimeDays / 36_525) - earth
            lightTimeDays = length(delta) / speedOfLightAUPerDay
        }
        return equatorial(fromEcliptic: delta)
    }

    // MARK: Moon

    static func moon(jdTT jd: Double) -> EquatorialPosition {
        let t = (jd - j2000) / 36_525
        func s(_ a: Double, _ b: Double) -> Double { sin((a + b * t) * .pi / 180) }
        func c(_ a: Double, _ b: Double) -> Double { cos((a + b * t) * .pi / 180) }
        var lambda = 218.32 + 481_267.881 * t
            + 6.29 * s(135.0, 477_198.87) - 1.27 * s(259.3, -413_335.36)
            + 0.66 * s(235.7, 890_534.22) + 0.21 * s(269.9, 954_397.74)
            - 0.19 * s(357.5, 35_999.05) - 0.11 * s(186.5, 966_404.03)
        let beta = 5.13 * s(93.3, 483_202.02) + 0.28 * s(228.2, 960_400.89)
            - 0.28 * s(318.3, 6_003.15) - 0.17 * s(217.6, -407_332.21)
        let parallax = 0.9508 + 0.0518 * c(135.0, 477_198.87) + 0.0095 * c(259.3, -413_335.36)
            + 0.0078 * c(235.7, 890_534.22) + 0.0028 * c(269.9, 954_397.74)
        // Mean equinox of date → J2000: general precession in longitude (5028.8″ per century).
        lambda -= 1.396_97 * t
        let distanceKm = 6_378.14 / sin(parallax * .pi / 180)
        let l = lambda * .pi / 180, b = beta * .pi / 180
        let unit = SIMD3(cos(b) * cos(l), cos(b) * sin(l), sin(b))
        return equatorial(fromEcliptic: unit * (distanceKm / kmPerAU))
    }

    // MARK: Geometry

    static func equatorial(fromEcliptic v: SIMD3<Double>) -> EquatorialPosition {
        let ce = cos(obliquityJ2000), se = sin(obliquityJ2000)
        let x = v.x, y = v.y * ce - v.z * se, z = v.y * se + v.z * ce
        let d = (x * x + y * y + z * z).squareRoot()
        var ra = atan2(y, x) * 180 / .pi
        if ra < 0 { ra += 360 }
        let dec = asin(z / d) * 180 / .pi
        return EquatorialPosition(ra: ra, dec: dec, distanceAU: d)
    }

    static func length(_ v: SIMD3<Double>) -> Double { (v * v).sum().squareRoot() }
}

/// JPL approximate Keplerian elements (Standish, Table 1: 1800 AD – 2050 AD), J2000 ecliptic and equinox.
struct Elements: Sendable {
    // Value at J2000 and rate per Julian century.
    var a: (Double, Double)      // AU
    var e: (Double, Double)
    var i: (Double, Double)      // deg
    var l: (Double, Double)      // mean longitude, deg
    var peri: (Double, Double)   // longitude of perihelion, deg
    var node: (Double, Double)   // longitude of ascending node, deg

    static let mercury = Elements(a: (0.387_099_27, 0.000_000_37), e: (0.205_635_93, 0.000_019_06),
                                  i: (7.004_979_02, -0.005_947_49), l: (252.250_323_50, 149_472.674_111_75),
                                  peri: (77.457_796_28, 0.160_476_89), node: (48.330_765_93, -0.125_340_81))
    static let venus = Elements(a: (0.723_335_66, 0.000_003_90), e: (0.006_776_72, -0.000_041_07),
                                i: (3.394_676_05, -0.000_788_90), l: (181.979_099_50, 58_517.815_387_29),
                                peri: (131.602_467_18, 0.002_683_29), node: (76.679_842_55, -0.277_694_18))
    static let earthMoonBarycenter = Elements(a: (1.000_002_61, 0.000_005_62), e: (0.016_711_23, -0.000_043_92),
                                              i: (-0.000_015_31, -0.012_946_68), l: (100.464_571_66, 35_999.372_449_81),
                                              peri: (102.937_681_93, 0.323_273_64), node: (0, 0))
    static let mars = Elements(a: (1.523_710_34, 0.000_018_47), e: (0.093_394_10, 0.000_078_82),
                               i: (1.849_691_42, -0.008_131_31), l: (-4.553_432_05, 19_140.302_684_99),
                               peri: (-23.943_629_59, 0.444_410_88), node: (49.559_538_91, -0.292_573_43))
    static let jupiter = Elements(a: (5.202_887_00, -0.000_116_07), e: (0.048_386_24, -0.000_132_53),
                                  i: (1.304_396_95, -0.001_837_14), l: (34.396_440_51, 3_034.746_127_75),
                                  peri: (14.728_479_83, 0.212_526_68), node: (100.473_909_09, 0.204_691_06))
    static let saturn = Elements(a: (9.536_675_94, -0.001_250_60), e: (0.053_861_79, -0.000_509_91),
                                 i: (2.485_991_87, 0.001_936_09), l: (49.954_244_23, 1_222.493_622_01),
                                 peri: (92.598_878_31, -0.418_972_16), node: (113.662_424_48, -0.288_677_94))
    static let uranus = Elements(a: (19.189_164_64, -0.001_961_76), e: (0.047_257_44, -0.000_043_97),
                                 i: (0.772_637_83, -0.002_429_39), l: (313.238_104_51, 428.482_027_85),
                                 peri: (170.954_276_30, 0.408_052_81), node: (74.016_925_03, 0.042_405_89))
    static let neptune = Elements(a: (30.069_922_76, 0.000_262_91), e: (0.008_590_48, 0.000_051_05),
                                  i: (1.770_043_47, 0.000_353_72), l: (-55.120_029_69, 218.459_453_25),
                                  peri: (44.964_762_27, -0.322_414_64), node: (131.784_225_74, -0.005_086_64))
    static let pluto = Elements(a: (39.482_116_75, -0.000_315_96), e: (0.248_827_30, 0.000_051_70),
                                i: (17.140_012_06, 0.000_048_18), l: (238.929_038_33, 145.207_805_15),
                                peri: (224.068_916_29, -0.040_629_42), node: (110.303_936_84, -0.011_834_82))

    static func of(_ body: SolarBody) -> Elements {
        switch body {
        case .mercury: mercury
        case .venus: venus
        case .mars: mars
        case .jupiter: jupiter
        case .saturn: saturn
        case .uranus: uranus
        case .neptune: neptune
        case .pluto: pluto
        case .moon: earthMoonBarycenter // unused: the Moon has its own theory
        }
    }

    /// Heliocentric position in the J2000 ecliptic frame, AU.
    func heliocentricEcliptic(centuries t: Double) -> SIMD3<Double> {
        func at(_ p: (Double, Double)) -> Double { p.0 + p.1 * t }
        let rad = Double.pi / 180
        let a = at(self.a), e = at(self.e), inc = at(i) * rad
        let peri = at(self.peri), node = at(self.node)
        let omega = (peri - node) * rad, bigOmega = node * rad
        var m = (at(l) - peri).truncatingRemainder(dividingBy: 360)
        if m > 180 { m -= 360 } else if m < -180 { m += 360 }
        let mRad = m * rad
        var ecc = mRad + e * sin(mRad)
        for _ in 0 ..< 20 {
            let d = (mRad - (ecc - e * sin(ecc))) / (1 - e * cos(ecc))
            ecc += d
            if abs(d) < 1e-12 { break }
        }
        let xp = a * (cos(ecc) - e), yp = a * (1 - e * e).squareRoot() * sin(ecc)
        let cw = cos(omega), sw = sin(omega), cO = cos(bigOmega), sO = sin(bigOmega)
        let ci = cos(inc), si = sin(inc)
        return SIMD3(
            (cw * cO - sw * sO * ci) * xp + (-sw * cO - cw * sO * ci) * yp,
            (cw * sO + sw * cO * ci) * xp + (-sw * sO + cw * cO * ci) * yp,
            sw * si * xp + cw * si * yp)
    }
}
