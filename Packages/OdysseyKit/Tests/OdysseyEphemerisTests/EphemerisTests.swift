import Foundation
import OdysseyCore
import Testing
@testable import OdysseyEphemeris

/// Reference positions from ERFA (astropy 8 `get_body`, "builtin" ephemeris: Simon et al. 1994 planets,
/// ELP-2000/82 Moon), GCRS RA/Dec in degrees and geocentric distance in AU.
struct Ref: Sendable {
    var iso: String
    var body: SolarBody
    var ra: Double
    var dec: Double
    var au: Double
    init(_ iso: String, _ body: SolarBody, _ ra: Double, _ dec: Double, _ au: Double) {
        self.iso = iso; self.body = body; self.ra = ra; self.dec = dec; self.au = au
    }
    var date: Date { ISO8601DateFormatter().date(from: iso)! }
}

let refs: [Ref] = [
        Ref("2000-01-01T12:00:00Z", .moon, 222.4558, -10.9025, 0.002690),
        Ref("2000-01-01T12:00:00Z", .mercury, 272.0790, -24.4204, 1.415469),
        Ref("2000-01-01T12:00:00Z", .venus, 239.8966, -18.4510, 1.137581),
        Ref("2000-01-01T12:00:00Z", .mars, 330.5217, -13.1814, 1.849656),
        Ref("2000-01-01T12:00:00Z", .jupiter, 23.8639, 8.5951, 4.621320),
        Ref("2000-01-01T12:00:00Z", .saturn, 38.7798, 12.6164, 8.651724),
        Ref("2000-01-01T12:00:00Z", .uranus, 317.4780, -17.0210, 20.727878),
        Ref("2000-01-01T12:00:00Z", .neptune, 305.4372, -19.2137, 31.024415),
        Ref("2024-04-08T18:18:00Z", .moon, 17.4302, 7.7728, 0.002405),
        Ref("2024-04-08T18:18:00Z", .mercury, 21.5914, 12.1139, 0.606688),
        Ref("2024-04-08T18:18:00Z", .venus, 4.3617, 0.2577, 1.646805),
        Ref("2024-04-08T18:18:00Z", .mars, 344.5424, -7.9384, 2.060735),
        Ref("2024-04-08T18:18:00Z", .jupiter, 46.4847, 16.6181, 5.851569),
        Ref("2024-04-08T18:18:00Z", .saturn, 346.0164, -7.8078, 10.513291),
        Ref("2024-04-08T18:18:00Z", .uranus, 48.4736, 17.6990, 20.440471),
        Ref("2024-04-08T18:18:00Z", .neptune, 358.5161, -1.9751, 30.833087),
        Ref("2026-12-01T00:00:00Z", .moon, 156.6456, 8.6449, 0.002516),
        Ref("2026-12-01T00:00:00Z", .mercury, 229.6646, -16.6849, 1.218160),
        Ref("2026-12-01T00:00:00Z", .venus, 206.1715, -9.2709, 0.426485),
        Ref("2026-12-01T00:00:00Z", .mars, 154.4172, 13.0803, 1.177482),
        Ref("2026-12-01T00:00:00Z", .jupiter, 148.9180, 13.4678, 5.032867),
        Ref("2026-12-01T00:00:00Z", .saturn, 8.0454, 0.6551, 8.895448),
        Ref("2026-12-01T00:00:00Z", .uranus, 61.0730, 20.6263, 18.447465),
        Ref("2026-12-01T00:00:00Z", .neptune, 1.7275, -0.7758, 29.480363),
        Ref("2040-07-04T00:00:00Z", .moon, 40.6837, 13.8993, 0.002638),
        Ref("2040-07-04T00:00:00Z", .mercury, 90.3644, 18.7235, 0.614221),
        Ref("2040-07-04T00:00:00Z", .venus, 113.2541, 22.7936, 1.702615),
        Ref("2040-07-04T00:00:00Z", .mars, 156.3093, 11.0228, 2.066853),
        Ref("2040-07-04T00:00:00Z", .jupiter, 175.3489, 3.3686, 5.670533),
        Ref("2040-07-04T00:00:00Z", .saturn, 185.8116, 0.1175, 9.666656),
        Ref("2040-07-04T00:00:00Z", .uranus, 124.1761, 20.2993, 19.521118),
        Ref("2040-07-04T00:00:00Z", .neptune, 33.2835, 11.5509, 30.190829),
]

/// Allowed angular error (degrees) and relative distance error per body.
private func tolerance(_ body: SolarBody) -> (deg: Double, rel: Double) {
    switch body {
    case .moon: (0.35, 0.005)
    case .jupiter, .saturn: (0.25, 0.002)
    default: (0.05, 0.001)
    }
}

private func separation(ra1: Double, dec1: Double, ra2: Double, dec2: Double) -> Double {
    let r = Double.pi / 180
    let c = sin(dec1 * r) * sin(dec2 * r) + cos(dec1 * r) * cos(dec2 * r) * cos((ra1 - ra2) * r)
    return acos(min(1, max(-1, c))) / r
}

@Suite struct EphemerisTests {
    @Test(arguments: refs)
    func matchesReference(_ ref: Ref) {
        let p = Ephemeris.position(of: ref.body, at: ref.date)
        let tol = tolerance(ref.body)
        let sep = separation(ra1: p.ra, dec1: p.dec, ra2: ref.ra, dec2: ref.dec)
        #expect(sep < tol.deg, "\(ref.body) \(ref.iso): off by \(sep)°")
        #expect(abs(p.distanceAU / ref.au - 1) < tol.rel, "\(ref.body) \(ref.iso): \(p.distanceAU) AU vs \(ref.au)")
    }

    @Test func totalSolarEclipse2024PutsMoonOnSun() {
        // 2024-04-08 18:18 UTC, greatest eclipse: the Sun was at RA 17.6°, Dec +7.6° (J2000).
        let date = ISO8601DateFormatter().date(from: "2024-04-08T18:18:00Z")!
        let moon = Ephemeris.position(of: .moon, at: date)
        #expect(separation(ra1: moon.ra, dec1: moon.dec, ra2: 17.6, dec2: 7.6) < 1.5)
    }

    @Test func plutoIn2026() {
        // Pluto sits in Capricornus around RA 20h26m, Dec −23.6°, ~36 AU (JPL Horizons, 2026-12).
        let p = Ephemeris.position(of: .pluto, at: ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z")!)
        #expect(abs(p.ra - 306.5) < 1)
        #expect(abs(p.dec + 23.6) < 1)
        #expect(abs(p.distanceAU - 36.2) < 0.5)
    }

    @Test func outputsAreWellFormed() {
        let start = ISO8601DateFormatter().date(from: "2026-01-01T00:00:00Z")!
        for day in stride(from: 0, through: 3_650, by: 37) {
            let date = start.addingTimeInterval(Double(day) * 86_400)
            for body in SolarBody.allCases {
                let p = Ephemeris.position(of: body, at: date)
                #expect((0 ..< 360).contains(p.ra))
                #expect((-90 ... 90).contains(p.dec))
                #expect(p.distanceAU > 0.002 && p.distanceAU < 55)
                #expect(p.distanceLy > 0)
            }
        }
    }

    @Test func julianDate() {
        // J2000.0 = 2000-01-01 12:00 TT = 11:58:55.816 UTC.
        let j2000 = Date(timeIntervalSince1970: 946_728_000 - 64.184)
        #expect(abs(Ephemeris.julianDateTT(j2000) - 2_451_545.0) < 1e-6 + 5.0 / 86_400)
    }

    @Test func moonDistanceInRange() {
        // Perigee ~356,000 km, apogee ~407,000 km.
        let start = ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z")!
        for h in stride(from: 0, to: 24 * 60, by: 6) {
            let d = Ephemeris.position(of: .moon, at: start.addingTimeInterval(Double(h) * 3_600)).distanceKm
            #expect(d > 350_000 && d < 410_000)
        }
    }
}
