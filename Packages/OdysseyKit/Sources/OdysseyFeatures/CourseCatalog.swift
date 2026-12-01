import Foundation
import OdysseyCore

/// Read-only view of the courses (PLAN §5.4, §5.6). The app uses `StoreCatalog` (celestial.sqlite via
/// OdysseyCelestial); `FixtureCatalog` is a hand-curated stand-in for previews and fallbacks.
public protocol CourseCatalog: Sendable {
    /// Launch courses in display order.
    var courses: [(key: String, name: String)] { get }

    /// Waypoint `ordinal` on `course` (always resolves; slots without an object fall back).
    func waypoint(course: String, ordinal: Int) -> WaypointInfo

    /// Waypoints from launch up to and including the destination of `upToTargetSeconds`, in order.
    /// Consecutive slots resolving to the same object appear once (at their latest ordinal).
    func route(course: String, upToTargetSeconds: Int) -> [WaypointInfo]

    /// The last waypoint at or before the target (PLAN §5.6).
    func destination(course: String, targetSeconds: Int) -> WaypointInfo

    /// Abort & Dock: nearest waypoint to `elapsed` (never past the destination of `targetSeconds`),
    /// nil for "Returned to Earth" (D4).
    func dock(course: String, elapsed: TimeInterval, targetSeconds: Int?) -> WaypointInfo?

    /// Region label (Live Activity), e.g. "SOLAR SYSTEM".
    func region(course: String, ordinal: Int) -> String
}

public extension CourseCatalog {
    func destination(course: String, targetSeconds: Int) -> WaypointInfo {
        waypoint(course: course,
                 ordinal: WaypointSchedule.destinationIndex(forTarget: targetSeconds) ?? WaypointSchedule.firstOrdinal)
    }

    func dock(course: String, elapsed: TimeInterval, targetSeconds: Int?) -> WaypointInfo? {
        WaypointSchedule.dockIndex(elapsed: elapsed, targetSeconds: targetSeconds)
            .map { waypoint(course: course, ordinal: $0) }
    }

    func region(course: String, ordinal: Int) -> String {
        ordinal <= WaypointSchedule.gridOrdinalOffset ? "SOLAR SYSTEM" : "DEEP SPACE"
    }

    func courseName(_ key: String) -> String {
        courses.first { $0.key == key }?.name ?? key.uppercased()
    }

    /// The waypoint a journey ended at (destination or dock), nil for "Returned to Earth".
    func finalWaypoint(course: String, journey: JourneyState) -> WaypointInfo? {
        guard journey.outcome != .returned else { return nil }
        let ordinal = journey.finalWaypoint ?? journey.destinationIndex ?? WaypointSchedule.firstOrdinal
        return waypoint(course: course, ordinal: ordinal)
    }
}

// MARK: - Fixture catalogue

/// Hand-curated real objects pinned to the 5-minute grid (PLAN §5.4). Values: J2000 RA/Dec in degrees,
/// distance from Earth in light years, V magnitude and B−V where meaningful.
public struct FixtureCatalog: CourseCatalog {
    public init() {}

    public let courses: [(key: String, name: String)] = [
        ("centaurus", "CENTAURUS"), ("orion", "ORION"), ("sagittarius", "SAGITTARIUS"), ("andromeda", "ANDROMEDA"),
    ]

    public func waypoint(course: String, ordinal: Int) -> WaypointInfo {
        let ordinal = min(max(ordinal, WaypointSchedule.firstOrdinal), WaypointSchedule.lastOrdinal)
        let time = WaypointSchedule.time(ofOrdinal: ordinal)
        if ordinal <= WaypointSchedule.gridOrdinalOffset { return Self.tour[ordinal] }
        let fixtures = Self.fixtures[course] ?? Self.fixtures["centaurus"]!
        guard let hit = fixtures.last(where: { $0.ordinal <= ordinal }) else {
            var pluto = Self.tour[WaypointSchedule.gridOrdinalOffset]
            pluto.ordinal = ordinal; pluto.time = time
            return pluto
        }
        var info = hit.info
        info.ordinal = ordinal
        info.time = time
        return info
    }

    public func route(course: String, upToTargetSeconds target: Int) -> [WaypointInfo] {
        guard let last = WaypointSchedule.destinationIndex(forTarget: target) else { return [] }
        var route = Self.tour.filter { $0.ordinal <= last }
        if last > WaypointSchedule.gridOrdinalOffset {
            let fixtures = (Self.fixtures[course] ?? []).filter { $0.ordinal < last }
            route += fixtures.map(\.info)
            let destination = waypoint(course: course, ordinal: last)
            route.removeAll { $0.objectKey == destination.objectKey }
            route.append(destination)
        }
        return route
    }

    // MARK: Data

    private struct Fixture {
        let ordinal: Int
        let info: WaypointInfo
    }

    private static let auLy = 1.581_25e-5

    /// Shared solar grand tour (PLAN §5.2). RA/Dec are 0: the renderer places bodies by ephemeris.
    /// Distances are mean heliocentric (the Moon: from Earth).
    static let tour: [WaypointInfo] = {
        let rows: [(SolarBody, String, ObjectKind, Double, Double, Double)] = [
            (.moon, "Moon", .moon, 384_400 / 9.460_730_472_580_8e12, -12.7, 0.92),
            (.mercury, "Mercury", .planet, 0.387 * auLy, -0.4, 0.93),
            (.venus, "Venus", .planet, 0.723 * auLy, -4.4, 0.82),
            (.mars, "Mars", .planet, 1.524 * auLy, 0.7, 1.36),
            (.jupiter, "Jupiter", .planet, 5.203 * auLy, -2.5, 0.83),
            (.saturn, "Saturn", .planet, 9.537 * auLy, 0.5, 1.04),
            (.uranus, "Uranus", .planet, 19.19 * auLy, 5.7, 0.56),
            (.neptune, "Neptune", .planet, 30.07 * auLy, 7.8, 0.41),
            (.pluto, "Pluto", .dwarf, 39.48 * auLy, 14.4, 0.80),
        ]
        return rows.map { body, name, kind, ly, v, bv in
            WaypointInfo(ordinal: body.rawValue, time: body.seconds, objectKey: body.objectKey, name: name,
                         kind: kind, ra: 0, dec: 0, distanceLy: ly, vmag: v, bv: bv)
        }
    }()

    /// (hours, minutes) → ordinal on the 5-minute grid.
    private static func ordinal(_ h: Int, _ m: Int) -> Int {
        let minutes = h * 60 + m
        precondition(minutes >= 30 && minutes % 5 == 0, "fixture off the grid")
        return WaypointSchedule.gridOrdinalOffset + (minutes - 30) / 5
    }

    private static func f(_ h: Int, _ m: Int, _ key: String, _ name: String?, _ kind: ObjectKind,
                          _ ra: Double, _ dec: Double, _ ly: Double, _ v: Double? = nil, _ bv: Double? = nil) -> Fixture {
        let o = ordinal(h, m)
        return Fixture(ordinal: o, info: WaypointInfo(ordinal: o, time: WaypointSchedule.time(ofOrdinal: o),
                                                      objectKey: key, name: name, kind: kind, ra: ra, dec: dec,
                                                      distanceLy: ly, vmag: v, bv: bv))
    }

    private static let fixtures: [String: [Fixture]] = [
        "centaurus": [
            f(0, 35, "VOYAGER 2", "Voyager 2", .spacecraft, 301.0, -58.0, 141 * auLy),
            f(0, 50, "HIP 70890", "Proxima Cen", .star, 217.429, -62.680, 4.2465, 11.13, 1.82),
            f(0, 55, "HIP 71683", "Rigil Kentaurus", .star, 219.902, -60.834, 4.37, 0.01, 0.71),
            f(1, 0, "HIP 71681", "Toliman", .star, 219.896, -60.838, 4.37, 1.33, 0.88),
            f(1, 30, "WISE J1049-5319", nil, .star, 162.33, -53.32, 6.5),
            f(2, 40, "HIP 65109", nil, .star, 200.149, -36.712, 58.0, 2.75, 0.04),
            f(3, 0, "HIP 68933", "Menkent", .star, 211.671, -36.370, 58.8, 2.06, 1.01),
            f(4, 0, "HIP 61084", "Gacrux", .star, 187.791, -57.113, 88.6, 1.64, 1.60),
            f(5, 0, "HIP 61932", "Muhlifain", .star, 190.379, -48.960, 130, 2.17, -0.01),
            f(7, 0, "HIP 71352", nil, .star, 218.877, -42.158, 308, 2.33, -0.19),
            f(8, 0, "HIP 68002", nil, .star, 208.885, -47.288, 382, 2.55, -0.22),
            f(9, 0, "HIP 62434", "Mimosa", .star, 191.930, -59.689, 280, 1.25, -0.23),
            f(10, 0, "HIP 60718", "Acrux", .star, 186.650, -63.099, 321, 0.76, -0.24),
            f(11, 0, "HIP 68702", "Hadar", .star, 210.956, -60.373, 390, 0.61, -0.23),
            f(12, 0, "HIP 59196", nil, .star, 182.090, -50.722, 415, 2.52, -0.13),
            f(13, 0, "HIP 66657", nil, .star, 204.972, -53.466, 430, 2.30, -0.22),
            f(16, 0, "C 99", "Coalsack", .darkNebula, 192.5, -62.5, 600),
            f(30, 0, "NGC 5460", nil, .openCluster, 211.87, -48.32, 2_350, 5.6),
            f(40, 0, "NGC 3918", "Blue Planetary", .planetaryNebula, 177.574, -57.18, 4_900, 8.1),
            f(46, 0, "NGC 3766", "Pearl Cluster", .openCluster, 174.06, -61.62, 5_800, 5.3),
            f(50, 0, "IC 2944", "Running Chicken", .emissionNebula, 174.5, -63.38, 6_000, 4.5),
            f(60, 0, "NGC 4755", "Jewel Box", .openCluster, 193.40, -60.33, 6_440, 4.2),
            f(80, 0, "HIP 52834", "Eta Carinae", .star, 161.265, -59.685, 7_500, 4.3, 0.61),
            f(300, 0, "NGC 5139", "Omega Centauri", .globularCluster, 201.697, -47.480, 17_090, 3.9),
            f(3_500, 0, "NGC 5128", "Centaurus A", .galaxy, 201.365, -43.019, 12.0e6, 6.84),
            f(7_000, 0, "ACO 3558", "Shapley Supercluster", .galaxy, 201.99, -31.50, 650e6, 14.0),
        ],
        "orion": [
            f(0, 40, "PIONEER 10", "Pioneer 10", .spacecraft, 78.0, 26.0, 139 * auLy),
            f(1, 30, "HIP 32349", "Sirius", .star, 101.287, -16.716, 8.60, -1.46, 0.00),
            f(1, 45, "HIP 16537", "Epsilon Eridani", .star, 53.233, -9.458, 10.5, 3.73, 0.88),
            f(2, 0, "HIP 37279", "Procyon", .star, 114.826, 5.225, 11.46, 0.34, 0.42),
            f(2, 30, "HIP 22449", "Tabit", .star, 72.460, 6.961, 26.3, 3.19, 0.45),
            f(4, 0, "HIP 21421", "Aldebaran", .star, 68.980, 16.509, 65.3, 0.86, 1.54),
            f(5, 0, "MEL 25", "Hyades", .openCluster, 66.75, 15.87, 153, 0.5),
            f(6, 0, "HIP 25336", "Bellatrix", .star, 81.283, 6.350, 250, 1.64, -0.22),
            f(7, 0, "M 45", "Pleiades", .openCluster, 56.75, 24.117, 444, 1.6),
            f(8, 0, "HIP 27989", "Betelgeuse", .star, 88.793, 7.407, 548, 0.42, 1.85),
            f(9, 0, "HIP 27366", "Saiph", .star, 86.939, -9.670, 650, 2.09, -0.18),
            f(10, 0, "HIP 24436", "Rigel", .star, 78.634, -8.202, 860, 0.13, -0.03),
            f(11, 0, "HIP 26207", "Meissa", .star, 83.784, 9.934, 1_100, 3.54, -0.18),
            f(12, 0, "HIP 25930", "Mintaka", .star, 83.002, -0.299, 1_200, 2.23, -0.22),
            f(13, 0, "HIP 26727", "Alnitak", .star, 85.190, -1.943, 1_260, 1.77, -0.21),
            f(14, 0, "HIP 26311", "Alnilam", .star, 84.053, -1.202, 1_340, 1.69, -0.18),
            f(18, 0, "NGC 2068", "M78", .reflectionNebula, 86.69, 0.08, 1_350, 8.3),
            f(24, 0, "NGC 1976", "Orion Nebula", .emissionNebula, 83.822, -5.391, 1_344, 4.0),
            f(26, 0, "B 33", "Horsehead Nebula", .darkNebula, 85.245, -2.458, 1_375),
            f(27, 0, "NGC 2024", "Flame Nebula", .emissionNebula, 85.42, -1.85, 1_350),
            f(28, 0, "NGC 2264", "Cone Nebula", .emissionNebula, 100.24, 9.89, 2_500, 3.9),
            f(30, 0, "NGC 2168", "M35", .openCluster, 92.25, 24.33, 2_800, 5.3),
            f(40, 0, "NGC 2237", "Rosette Nebula", .emissionNebula, 97.98, 5.03, 5_200, 9.0),
            f(50, 0, "NGC 1952", "Crab Nebula", .snr, 83.633, 22.015, 6_500, 8.4),
            f(55, 0, "NGC 2174", nil, .emissionNebula, 92.43, 20.5, 6_400, 6.8),
            f(400, 0, "NGC 1904", "M79", .globularCluster, 81.04, -24.52, 41_000, 8.6),
            f(5_000, 0, "NGC 1399", "Fornax Cluster", .galaxy, 54.62, -35.45, 62e6, 9.6),
        ],
        "sagittarius": [
            f(0, 35, "NEW HORIZONS", "New Horizons", .spacecraft, 289.0, -20.5, 63 * auLy),
            f(0, 45, "VOYAGER 1", "Voyager 1", .spacecraft, 258.3, 12.0, 170 * auLy),
            f(1, 20, "HIP 87937", "Barnard's Star", .star, 269.452, 4.693, 5.96, 9.51, 1.74),
            f(2, 0, "HIP 88601", "70 Ophiuchi", .star, 271.364, 2.500, 16.6, 4.03, 0.86),
            f(3, 30, "HIP 86032", "Rasalhague", .star, 263.734, 12.560, 48.6, 2.07, 0.15),
            f(4, 30, "HIP 90496", "Kaus Borealis", .star, 276.993, -25.421, 78, 2.81, 1.04),
            f(5, 0, "HIP 93506", "Ascella", .star, 285.653, -29.880, 88, 2.60, 0.08),
            f(5, 30, "HIP 88635", "Alnasl", .star, 271.452, -30.424, 97, 2.98, 1.00),
            f(6, 30, "HIP 90185", "Kaus Australis", .star, 276.043, -34.385, 143, 1.85, -0.03),
            f(8, 0, "HIP 92855", "Nunki", .star, 283.816, -26.297, 228, 2.05, -0.13),
            f(10, 0, "HIP 89931", "Kaus Media", .star, 275.249, -29.828, 348, 2.70, 1.38),
            f(12, 0, "HIP 80763", "Antares", .star, 247.352, -26.432, 550, 1.06, 1.83),
            f(13, 0, "HIP 85927", "Shaula", .star, 263.402, -37.104, 570, 1.62, -0.22),
            f(16, 0, "NGC 6475", "M7", .openCluster, 268.47, -34.79, 980, 3.3),
            f(22, 0, "NGC 6405", "Butterfly Cluster", .openCluster, 265.08, -32.25, 1_600, 4.2),
            f(30, 0, "NGC 6302", "Bug Nebula", .planetaryNebula, 258.43, -37.10, 3_400, 9.6),
            f(36, 0, "NGC 6523", "Lagoon Nebula", .emissionNebula, 270.92, -24.38, 4_100, 6.0),
            f(40, 0, "NGC 6514", "Trifid Nebula", .emissionNebula, 270.60, -23.03, 5_200, 6.3),
            f(44, 0, "NGC 6618", "Omega Nebula", .emissionNebula, 275.20, -16.18, 5_500, 6.0),
            f(48, 0, "NGC 6611", "Eagle Nebula", .emissionNebula, 274.70, -13.81, 5_700, 6.0),
            f(60, 0, "NGC 6121", "M4", .globularCluster, 245.90, -26.53, 7_200, 5.6),
            f(80, 0, "NGC 6656", "M22", .globularCluster, 279.10, -23.90, 10_600, 5.1),
            f(95, 0, "NGC 6626", "M28", .globularCluster, 276.14, -24.87, 17_900, 6.8),
            f(600, 0, "SGR A*", "Sagittarius A*", .blackHole, 266.417, -29.008, 26_670),
            f(1_200, 0, "NGC 6715", "M54", .globularCluster, 283.76, -30.48, 87_400, 7.6),
        ],
        "andromeda": [
            f(0, 40, "SOL-ERIS", "Eris", .dwarf, 25.0, -1.6, 96 * auLy, 18.7),
            f(1, 30, "HIP 117473", nil, .star, 355.48, 44.18, 10.3, 12.29, 1.91),
            f(1, 45, "HIP 1475", nil, .star, 4.595, 44.022, 11.6, 8.08, 1.56),
            f(3, 0, "HIP 7513", "Titawin", .star, 24.199, 41.406, 44.0, 4.09, 0.54),
            f(3, 30, "HIP 746", "Caph", .star, 2.295, 59.150, 54.7, 2.27, 0.34),
            f(4, 30, "HIP 14576", "Algol", .star, 47.042, 40.956, 90, 2.12, -0.05),
            f(5, 0, "HIP 677", "Alpheratz", .star, 2.097, 29.090, 97, 2.06, -0.11),
            f(5, 30, "HIP 3092", nil, .star, 9.832, 30.861, 105, 3.27, 1.28),
            f(6, 0, "HIP 4436", nil, .star, 14.188, 38.499, 120, 3.87, 0.13),
            f(8, 0, "HIP 7607", "Nembus", .star, 24.498, 48.628, 177, 3.57, 1.28),
            f(9, 0, "HIP 5447", "Mirach", .star, 17.433, 35.621, 197, 2.05, 1.58),
            f(10, 0, "HIP 3179", "Schedar", .star, 10.127, 56.537, 228, 2.24, 1.17),
            f(13, 0, "HIP 9640", "Almach", .star, 30.975, 42.330, 350, 2.10, 1.37),
            f(20, 0, "NGC 752", nil, .openCluster, 29.42, 37.79, 1_470, 5.7),
            f(22, 0, "NGC 1039", "M34", .openCluster, 40.53, 42.76, 1_500, 5.5),
            f(24, 0, "NGC 7662", "Blue Snowball", .planetaryNebula, 351.47, 42.54, 1_800, 8.6),
            f(30, 0, "NGC 650", "Little Dumbbell", .planetaryNebula, 25.58, 51.58, 2_500, 10.1),
            f(34, 0, "NGC 7686", nil, .openCluster, 352.75, 49.13, 3_000, 5.6),
            f(60, 0, "NGC 869", "Double Cluster", .openCluster, 34.75, 57.13, 7_500, 3.7),
            f(2_000, 0, "NGC 224", "Andromeda Galaxy", .galaxy, 10.685, 41.269, 2.54e6, 3.44),
            f(2_100, 0, "NGC 221", "M32", .galaxy, 10.674, 40.866, 2.49e6, 8.08),
            f(2_200, 0, "NGC 205", "M110", .galaxy, 10.092, 41.685, 2.69e6, 8.5),
            f(2_400, 0, "NGC 598", "Triangulum Galaxy", .galaxy, 23.462, 30.660, 2.73e6, 5.7),
            f(4_000, 0, "NGC 891", nil, .galaxy, 35.64, 42.35, 30e6, 10.8),
            f(6_000, 0, "NGC 1275", "Perseus Cluster", .galaxy, 49.95, 41.51, 237e6, 11.9),
        ],
    ]
}
