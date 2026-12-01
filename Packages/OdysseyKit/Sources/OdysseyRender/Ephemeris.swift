import Foundation
import simd

/// Low-precision solar-system positions (JPL "Approximate Positions of the Planets", Standish,
/// Table 1, valid 1800–2050; Moon from Meeus' short series). Output: J2000 equatorial, AU, Sun at origin.
enum Ephemeris {
    static let auKm = 149_597_870.7
    static let lyAU = 63_241.077
    private static let obliquity = 23.43928 * Double.pi / 180

    private struct Elements {
        let a, e, i, L, peri, node: Double          // J2000 (AU, deg)
        let da, de, di, dL, dperi, dnode: Double    // per Julian century
    }

    private static let table: [String: Elements] = [
        "SOL-MERCURY": .init(a: 0.38709927, e: 0.20563593, i: 7.00497902, L: 252.25032350, peri: 77.45779628, node: 48.33076593,
                             da: 0.00000037, de: 0.00001906, di: -0.00594749, dL: 149472.67411175, dperi: 0.16047689, dnode: -0.12534081),
        "SOL-VENUS": .init(a: 0.72333566, e: 0.00677672, i: 3.39467605, L: 181.97909950, peri: 131.60246718, node: 76.67984255,
                           da: 0.00000390, de: -0.00004107, di: -0.00078890, dL: 58517.81538729, dperi: 0.00268329, dnode: -0.27769418),
        "SOL-EARTH": .init(a: 1.00000261, e: 0.01671123, i: -0.00001531, L: 100.46457166, peri: 102.93768193, node: 0,
                           da: 0.00000562, de: -0.00004392, di: -0.01294668, dL: 35999.37244981, dperi: 0.32327364, dnode: 0),
        "SOL-MARS": .init(a: 1.52371034, e: 0.09339410, i: 1.84969142, L: -4.55343205, peri: -23.94362959, node: 49.55953891,
                          da: 0.00001847, de: 0.00007882, di: -0.00813131, dL: 19140.30268499, dperi: 0.44441088, dnode: -0.29257343),
        "SOL-JUPITER": .init(a: 5.20288700, e: 0.04838624, i: 1.30439695, L: 34.39644051, peri: 14.72847983, node: 100.47390909,
                             da: -0.00011607, de: -0.00013253, di: -0.00183714, dL: 3034.74612775, dperi: 0.21252668, dnode: 0.20469106),
        "SOL-SATURN": .init(a: 9.53667594, e: 0.05386179, i: 2.48599187, L: 49.95424423, peri: 92.59887831, node: 113.66242448,
                            da: -0.00125060, de: -0.00050991, di: 0.00193609, dL: 1222.49362201, dperi: -0.41897216, dnode: -0.28867794),
        "SOL-URANUS": .init(a: 19.18916464, e: 0.04725744, i: 0.77263783, L: 313.23810451, peri: 170.95427630, node: 74.01692503,
                            da: -0.00196176, de: -0.00004397, di: -0.00242939, dL: 428.48202785, dperi: 0.40805281, dnode: 0.04240589),
        "SOL-NEPTUNE": .init(a: 30.06992276, e: 0.00859048, i: 1.77004347, L: -55.12002969, peri: 44.96476227, node: 131.78422574,
                             da: 0.00026291, de: 0.00005105, di: 0.00035372, dL: 218.45945325, dperi: -0.32241464, dnode: -0.00508664),
        "SOL-PLUTO": .init(a: 39.48211675, e: 0.24882730, i: 17.14001206, L: 238.92903833, peri: 224.06891629, node: 110.30393684,
                           da: -0.00031596, de: 0.00005170, di: 0.00004818, dL: 145.20780515, dperi: -0.04062942, dnode: -0.01183482),
    ]

    static func julianCenturies(_ date: Date) -> Double {
        (date.timeIntervalSince1970 / 86400 + 2_440_587.5 - 2_451_545.0) / 36525
    }

    /// Heliocentric J2000 equatorial position in AU.
    static func position(of key: String, at date: Date) -> SIMD3<Double>? {
        if key == "SOL-SUN" { return .zero }
        if key == "SOL-MOON" {
            guard let earth = position(of: "SOL-EARTH", at: date) else { return nil }
            return earth + moonGeocentric(date)
        }
        if key == "SOL-CHARON", let p = position(of: "SOL-PLUTO", at: date) {
            return p + SIMD3(19_591 / auKm, 0, 0)
        }
        guard let el = table[key] else { return nil }
        let T = julianCenturies(date)
        let d2r = Double.pi / 180
        let a = el.a + el.da * T, e = el.e + el.de * T, I = (el.i + el.di * T) * d2r
        let L = el.L + el.dL * T, peri = el.peri + el.dperi * T, node = el.node + el.dnode * T
        let w = (peri - node) * d2r, O = node * d2r
        var M = (L - peri).truncatingRemainder(dividingBy: 360)
        if M > 180 { M -= 360 } else if M < -180 { M += 360 }
        let Mr = M * d2r
        var E = Mr + e * sin(Mr)
        for _ in 0..<8 { E -= (E - e * sin(E) - Mr) / (1 - e * cos(E)) }
        let xp = a * (cos(E) - e), yp = a * sqrt(1 - e * e) * sin(E)
        let x = (cos(w) * cos(O) - sin(w) * sin(O) * cos(I)) * xp + (-sin(w) * cos(O) - cos(w) * sin(O) * cos(I)) * yp
        let y = (cos(w) * sin(O) + sin(w) * cos(O) * cos(I)) * xp + (-sin(w) * sin(O) + cos(w) * cos(O) * cos(I)) * yp
        let z = (sin(w) * sin(I)) * xp + (cos(w) * sin(I)) * yp
        return eclipticToEquatorial(SIMD3(x, y, z))
    }

    static func eclipticToEquatorial(_ v: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(v.x, v.y * cos(obliquity) - v.z * sin(obliquity), v.y * sin(obliquity) + v.z * cos(obliquity))
    }

    /// Ecliptic north in the equatorial frame — the "up" of the solar system.
    static var eclipticNorth: SIMD3<Double> { SIMD3(0, -sin(obliquity), cos(obliquity)) }

    static func moonGeocentric(_ date: Date) -> SIMD3<Double> {
        let d = date.timeIntervalSince1970 / 86400 + 2_440_587.5 - 2_451_545.0
        let r = Double.pi / 180
        let Lp = (218.316 + 13.176396 * d) * r
        let Mp = (134.963 + 13.064993 * d) * r
        let F = (93.272 + 13.229350 * d) * r
        let lon = Lp + 6.289 * r * sin(Mp)
        let lat = 5.128 * r * sin(F)
        let dist = (385_001 - 20_905 * cos(Mp)) / auKm
        let ecl = SIMD3(cos(lat) * cos(lon), cos(lat) * sin(lon), sin(lat)) * dist
        return eclipticToEquatorial(ecl)
    }

    static func unit(raDeg: Double, decDeg: Double) -> SIMD3<Double> {
        let a = raDeg * .pi / 180, d = decDeg * .pi / 180
        return SIMD3(cos(d) * cos(a), cos(d) * sin(a), sin(d))
    }
}
