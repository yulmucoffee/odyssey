import Foundation
import GRDB
import OdysseyCore
import Testing
@testable import OdysseyCelestial
import OdysseyEphemeris

private let minute = 60
private let hour = 3_600

/// Builds a small DB with the pipeline's exact schema (tools/celestial-pipeline/src/celestial/build.py).
/// Course "ORION" covers grid slots 0…30 (3 h 0 min); "CENTAURUS" covers slots 0…3.
enum Fixture {
    static let tourKeys = ["SOL-MOON", "SOL-MERCURY", "SOL-VENUS", "SOL-MARS", "SOL-JUPITER",
                           "SOL-SATURN", "SOL-URANUS", "SOL-NEPTUNE", "SOL-PLUTO"]
    static let orionMaxSlot = 30

    static func make(schemaVersion: String = "1") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("celestial-\(UUID().uuidString).sqlite")
        let db = try DatabaseQueue(path: url.path)
        try db.write { db in
            try db.execute(sql: """
                CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT);
                CREATE TABLE object (
                  id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, kind INTEGER NOT NULL, name_key TEXT,
                  ra REAL, dec REAL, dist_ly REAL, dist_src INTEGER, dist_err REAL,
                  vmag REAL, bv REAL, teff REAL, radius_rsun REAL,
                  maj_arcmin REAL, min_arcmin REAL, pa_deg REAL, hubble TEXT,
                  famous INTEGER DEFAULT 0, asset TEXT);
                CREATE TABLE course (id INTEGER PRIMARY KEY, key TEXT UNIQUE, max_slot INTEGER, sort INTEGER);
                CREATE TABLE waypoint (course_id INTEGER, slot INTEGER, object_id INTEGER,
                  s_ly REAL, off_x REAL, off_y REAL, PRIMARY KEY (course_id, slot)) WITHOUT ROWID;
                CREATE TABLE tour (seq INTEGER PRIMARY KEY, t_sec INTEGER, object_id INTEGER);
                CREATE TABLE region (course_id INTEGER, start_slot INTEGER, region_key TEXT,
                  PRIMARY KEY (course_id, start_slot));
                CREATE TABLE name_i18n (name_key TEXT, lang TEXT, name TEXT, PRIMARY KEY (name_key, lang));
                CREATE TABLE description_i18n (object_id INTEGER, lang TEXT, text TEXT, PRIMARY KEY (object_id, lang));
                """)
            try db.execute(sql: "INSERT INTO meta VALUES ('schema_version', ?), ('build_hash', 'abc')",
                           arguments: [schemaVersion])
            try db.execute(sql: "INSERT INTO meta VALUES ('spline.ORION', '[[1800,0.0006],[9000,8.6]]')")
            var id: Int64 = 0
            func object(_ key: String, kind: Int, dist: Double, nameKey: String? = nil, famous: Int = 0) throws -> Int64 {
                id += 1
                try db.execute(sql: """
                    INSERT INTO object (id, key, kind, name_key, ra, dec, dist_ly, dist_src, famous)
                    VALUES (?, ?, ?, ?, 10, -20, ?, 1, ?)
                    """, arguments: [id, key, kind, nameKey, dist, famous])
                return id
            }
            for (seq, key) in tourKeys.enumerated() {
                let oid = try object(key, kind: key == "SOL-MOON" ? 1 : (key == "SOL-PLUTO" ? 2 : 0),
                                     dist: 1e-5 * Double(seq + 1), nameKey: key, famous: 3)
                try db.execute(sql: "INSERT INTO tour VALUES (?, ?, ?)",
                               arguments: [seq, Int(SolarBody(rawValue: seq)!.seconds), oid])
            }
            let pluto: Int64 = 9
            try db.execute(sql: "INSERT INTO course VALUES (1, 'ORION', ?, 2), (2, 'CENTAURUS', 3, 1)",
                           arguments: [orionMaxSlot])
            for (course, maxSlot, prefix) in [(Int64(1), orionMaxSlot, "ORI"), (Int64(2), 3, "CEN")] {
                try db.execute(sql: "INSERT INTO waypoint VALUES (?, 0, ?, 0.0006, 0, 0)", arguments: [course, pluto])
                for k in 1 ... maxSlot {
                    let oid = try object("\(prefix) \(k)", kind: 4, dist: Double(k))
                    try db.execute(sql: "INSERT INTO waypoint VALUES (?, ?, ?, ?, ?, ?)",
                                   arguments: [course, k, oid, Double(k) * 1.1, 0.25, -0.5])
                }
                try db.execute(sql: "INSERT INTO region VALUES (?, 0, 'OUTER SOLAR SYSTEM'), (?, 4, 'LOCAL BUBBLE')",
                               arguments: [course, course])
            }
            try db.execute(sql: "UPDATE object SET name_key = 'ORI 1' WHERE key = 'ORI 1'")
            try db.execute(sql: """
                INSERT INTO name_i18n VALUES
                  ('SOL-MOON', 'en', 'Moon'), ('SOL-MOON', 'ko', '달'),
                  ('ORI 1', 'en', 'Sirius'),
                  ('course:ORION', 'en', 'Orion'), ('course:ORION', 'ko', '오리온');
                INSERT INTO description_i18n VALUES (1, 'en', 'Our Moon.'), (1, 'ko', '우리의 달.');
                """)
        }
        try db.close()
        return url
    }
}

@Suite("CelestialStore")
struct CelestialStoreTests {
    let store: CelestialStore
    var orion: Course { store.course(key: "ORION")! }

    init() throws { store = try CelestialStore(url: Fixture.make()) }

    @Test func coursesSortedWithCoverage() {
        #expect(store.allCourses.map(\.key) == ["CENTAURUS", "ORION"])
        #expect(store.buildHash == "abc")
        #expect(orion.maxOrdinal == 8 + Fixture.orionMaxSlot)
        #expect(orion.coverageSeconds == TimeInterval(3 * hour))
        #expect(store.course(key: "NOPE") == nil)
    }

    @Test func rejectsUnknownSchema() throws {
        let url = try Fixture.make(schemaVersion: "99")
        #expect(throws: CelestialStoreError.unsupportedSchema(found: "99", supported: 1)) {
            try CelestialStore(url: url)
        }
    }

    @Test func storeIsReadOnly() throws {
        // Opening read-only must not create a file that does not exist.
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID()).sqlite")
        #expect(throws: (any Error).self) { try CelestialStore(url: missing) }
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    @Test func tourOrdinalsResolveToSolarBodies() throws {
        for body in SolarBody.allCases {
            let wp = try #require(try store.waypoint(course: orion, ordinal: body.rawValue))
            #expect(wp.object.key == body.objectKey)
            #expect(wp.solarBody == body)
            #expect(wp.time == body.seconds)
        }
        let moon = try #require(try store.waypoint(course: orion, ordinal: 0))
        #expect(moon.object.kind == .moon)
        #expect(moon.odometerLy == nil)
        // Pluto (ordinal 8) is grid slot 0 and carries the odometer.
        let pluto = try #require(try store.waypoint(course: orion, ordinal: 8))
        #expect(pluto.gridSlot == 0)
        #expect(pluto.odometerLy == 0.0006)
    }

    @Test func gridOrdinals() throws {
        let wp = try #require(try store.waypoint(course: orion, ordinal: 8 + 5))
        #expect(wp.object.key == "ORI 5")
        #expect(wp.object.kind == .star)
        #expect(wp.object.distanceSource == .hipparcos)
        #expect(wp.gridSlot == 5)
        #expect(wp.time == TimeInterval(30 * minute + 25 * minute))
        #expect(wp.odometerLy == 5.5)
        #expect(wp.offsetX == 0.25 && wp.offsetY == -0.5)
        #expect(try store.waypoint(course: orion, ordinal: orion.maxOrdinal + 1) == nil)
        #expect(try store.waypoint(course: orion, ordinal: -1) == nil)
    }

    @Test func rangeSpansTourAndGrid() throws {
        let wps = try store.waypoints(course: orion, ordinals: 6 ... 11)
        #expect(wps.map(\.ordinal) == [6, 7, 8, 9, 10, 11])
        #expect(wps.map(\.object.key) == ["SOL-URANUS", "SOL-NEPTUNE", "SOL-PLUTO", "ORI 1", "ORI 2", "ORI 3"])
        let clamped = try store.waypoints(course: orion, ordinals: 30 ... 10_000)
        #expect(clamped.last?.ordinal == orion.maxOrdinal)
        #expect(try store.waypoints(course: orion, ordinals: 500 ... 600).isEmpty)
    }

    static let destinationCases: [(Int, String)] = [
        (300, "SOL-MOON"), (780, "SOL-MARS"), (840, "SOL-JUPITER"),
        (1_800, "SOL-PLUTO"), (2_040, "SOL-PLUTO"), (2_100, "ORI 1"),
        (5_580, "ORI 12"), (10_800, "ORI 30"),
    ]

    @Test(arguments: destinationCases)
    func destination(target: Int, key: String) throws {
        #expect(try store.destination(course: orion, targetSeconds: target)?.object.key == key)
    }

    @Test func destinationOutsideCoverage() throws {
        #expect(try store.destination(course: orion, targetSeconds: 4 * minute) == nil)
        #expect(try store.destination(course: orion, targetSeconds: 3 * hour + 5 * minute) == nil)
        #expect(try store.destination(course: orion, targetSeconds: 100 * hour) == nil)
    }

    // MARK: Abort & Dock — nearest object lookup

    private func dockKey(_ e: TimeInterval, target: Int? = nil, course: Course? = nil) throws -> String? {
        switch try store.dock(course: course ?? orion, elapsed: e, targetSeconds: target) {
        case .returnedToEarth: nil
        case .waypoint(let wp): wp.object.key
        }
    }

    @Test func dockReturnsToEarthUnderThreshold() throws {
        #expect(try store.dock(course: orion, elapsed: 0) == .returnedToEarth)
        #expect(try store.dock(course: orion, elapsed: 149.9) == .returnedToEarth)
        #expect(try dockKey(150) == "SOL-MOON")
    }

    /// (elapsed seconds, expected object). Ties go to the waypoint already passed.
    static let dockCases: [(TimeInterval, String)] = [
        (360, "SOL-MOON"),      // Moon 5 / Mercury 7 tie
        (361, "SOL-MERCURY"),
        (750, "SOL-MARS"),      // Mars 11 / Jupiter 14 tie
        (756, "SOL-JUPITER"),
        (1_680, "SOL-NEPTUNE"), // Neptune 26 / Pluto 30 tie
        (1_740, "SOL-PLUTO"),
        (1_950, "SOL-PLUTO"),   // Pluto 30 / slot 1 (35) tie
        (1_980, "ORI 1"),
        (3_420, "ORI 5"),       // slot 5 = 55 min
        (3_480, "ORI 6"),
    ]

    @Test(arguments: dockCases)
    func dockNearest(elapsed: TimeInterval, key: String) throws {
        #expect(try dockKey(elapsed) == key)
    }

    @Test func dockNeverPassesDestinationOrCoverage() throws {
        // Target 45 min → destination slot 3; elapsed beyond it still docks there.
        #expect(try dockKey(44 * 60, target: 45 * minute) == "ORI 3")
        // Past the course's coverage, dock clamps to its last built waypoint.
        #expect(try dockKey(50 * 3_600) == "ORI 30")
        let centaurus = try #require(store.course(key: "CENTAURUS"))
        #expect(try dockKey(10 * 3_600, course: centaurus) == "CEN 3")
    }

    @Test func dockMatchesScheduleEverywhereInCoverage() throws {
        // Every 20 s up to coverage: the store's object is the schedule's ordinal on this course.
        for e in stride(from: 150.0, through: orion.coverageSeconds, by: 20) {
            guard case .waypoint(let ordinal) = WaypointSchedule.dockTarget(elapsed: e),
                  case .waypoint(let wp) = try store.dock(course: orion, elapsed: e)
            else { Issue.record("no dock at \(e)"); continue }
            #expect(wp.ordinal == ordinal)
            #expect(abs(wp.time - e) <= 150)
        }
    }

    // MARK: Names, regions, renderer data

    @Test func localisedNames() throws {
        let moon = try #require(try store.object(key: "SOL-MOON"))
        #expect(try store.displayName(of: moon, language: "ko-KR") == "달")
        #expect(try store.displayName(of: moon, language: "fr") == "Moon")
        #expect(try store.objectDescription(of: moon, language: "ko") == "우리의 달.")
        #expect(try store.objectDescription(of: moon, language: "de") == "Our Moon.")
        let sirius = try #require(try store.object(key: "ORI 1"))
        #expect(try store.displayName(of: sirius, language: "ko") == "Sirius")
        let anon = try #require(try store.object(key: "ORI 2"))
        #expect(try store.displayName(of: anon, language: "ko") == "ORI 2")
        #expect(try store.objectDescription(of: anon, language: "ko") == nil)
        #expect(try store.displayName(of: orion, language: "ko") == "오리온")
        #expect(try store.object(id: moon.id)?.key == "SOL-MOON")
        #expect(try store.object(key: "NOPE") == nil)
    }

    @Test func regions() throws {
        #expect(try store.regionKey(course: orion, ordinal: 3) == "SOLAR SYSTEM")
        #expect(try store.regionKey(course: orion, ordinal: 8) == "OUTER SOLAR SYSTEM")
        #expect(try store.regionKey(course: orion, ordinal: 8 + 3) == "OUTER SOLAR SYSTEM")
        #expect(try store.regionKey(course: orion, ordinal: 8 + 4) == "LOCAL BUBBLE")
        #expect(try store.regionKey(course: orion, ordinal: 8 + 30) == "LOCAL BUBBLE")
    }

    @Test func odometerKnots() throws {
        #expect(try store.odometerKnots(course: orion) == [
            OdometerKnot(seconds: 1_800, odometerLy: 0.0006), OdometerKnot(seconds: 9_000, odometerLy: 8.6),
        ])
        #expect(try store.odometerKnots(course: store.course(key: "CENTAURUS")!).isEmpty)
        #expect(try store.meta("build_hash") == "abc")
    }

    @Test func concurrentReads() async throws {
        let store = self.store, course = orion
        try await withThrowingTaskGroup(of: String?.self) { group in
            for k in 1 ... 30 {
                group.addTask { try store.waypoint(course: course, ordinal: 8 + k)?.object.key }
            }
            var keys = Set<String>()
            for try await key in group { if let key { keys.insert(key) } }
            #expect(keys.count == 30)
        }
    }
}

/// Runs against the bundled pipeline build, or `ODYSSEY_CELESTIAL_DB` when set.
@Suite("Bundled DB")
struct BundledDBTests {
    @Test func fourLaunchCoursesFullyResolve() throws {
        let store = try ProcessInfo.processInfo.environment["ODYSSEY_CELESTIAL_DB"]
            .map { try CelestialStore(url: URL(fileURLWithPath: $0)) } ?? CelestialStore.bundled()
        #expect(Set(store.allCourses.map(\.key)).isSuperset(of: ["centaurus", "orion", "sagittarius", "andromeda"]))
        for course in store.allCourses {
            let wps = try store.waypoints(course: course, ordinals: 0 ... course.maxOrdinal)
            #expect(wps.map(\.ordinal) == Array(0 ... course.maxOrdinal))
            #expect(Set(wps.dropFirst(9).map(\.object.key)).count == wps.count - 9, "duplicate in \(course.key)")
            #expect(try store.destination(course: course, targetSeconds: 24 * hour) != nil)
            #expect(try store.odometerKnots(course: course).count > 2)
        }
    }

    @Test func bundledLookups() throws {
        let store = try CelestialStore.bundled()
        let orion = try #require(store.course(key: "ORION"))
        #expect(try store.displayName(of: orion, language: "ko") == "오리온")
        #expect(try store.destination(course: orion, targetSeconds: 14 * minute)?.object.key == "SOL-JUPITER")
        #expect(try store.regionKey(course: orion, ordinal: 8 + 4) == "LOCAL BUBBLE")
        guard case .waypoint(let wp) = try store.dock(course: orion, elapsed: 3 * 3_600 + 2 * 60 + 31) else {
            Issue.record("expected a waypoint"); return
        }
        #expect(wp.ordinal == 8 + 31) // 3 h 05 min is nearer than 3 h 00 min
        #expect((wp.object.distanceLy ?? 0) > 0)
    }
}

/// The app-facing contract returning `OdysseyCore.WaypointInfo`.
@Suite("Voyage contract")
struct VoyageContractTests {
    let store: CelestialStore
    init() throws { store = try CelestialStore(url: Fixture.make(), language: "ko-KR") }

    @Test func coursesWithDisplayNames() {
        #expect(store.courses.map(\.key) == ["CENTAURUS", "ORION"])
        #expect(store.courses.map(\.displayName) == ["CENTAURUS", "오리온"])
    }

    @Test func routeRunsFromMoonToDestination() {
        let route = store.route(course: "orion", upToTargetSeconds: 37 * minute)
        #expect(route.map(\.ordinal) == Array(0 ... 9))
        #expect(route.first?.objectKey == "SOL-MOON")
        #expect(route.first?.name == "달")
        #expect(route.first?.kind == .moon)
        #expect(route.last?.objectKey == "ORI 1")
        #expect(route.last?.displayName == "Sirius")
        #expect(route.last?.time == TimeInterval(35 * minute))
        #expect(zip(route, route.dropFirst()).allSatisfy { $0.time < $1.time })
        #expect(store.route(course: "orion", upToTargetSeconds: 4 * minute).isEmpty)
        // Past coverage, the route stops at the last built waypoint.
        #expect(store.route(course: "orion", upToTargetSeconds: 100 * hour).last?.objectKey == "ORI 30")
    }

    @Test func destinationClamps() {
        #expect(store.destination(course: "ORION", targetSeconds: 14 * minute).objectKey == "SOL-JUPITER")
        #expect(store.destination(course: "orion", targetSeconds: 60).objectKey == "SOL-MOON")
        #expect(store.destination(course: "orion", targetSeconds: 100 * hour).objectKey == "ORI 30")
        // Unknown course falls back to the first course.
        #expect(store.destination(course: "nope", targetSeconds: 40 * minute).objectKey == "CEN 2")
    }

    @Test func dockNearestObject() {
        #expect(store.dock(course: "orion", elapsed: 100) == nil)
        #expect(store.dock(course: "orion", elapsed: 6 * 60)?.objectKey == "SOL-MOON")
        #expect(store.dock(course: "orion", elapsed: 58 * 60)?.objectKey == "ORI 6")
        #expect(store.dock(course: "orion", elapsed: 58 * 60, targetSeconds: 45 * minute)?.objectKey == "ORI 3")
        #expect(store.dock(course: "orion", elapsed: 58 * 60)?.ordinal == 8 + 6)
    }

    @Test func tourBodiesSitWhereTheyReallyAre() {
        let date = ISO8601DateFormatter().date(from: "2026-12-01T00:00:00Z")!
        let route = store.route(course: "orion", upToTargetSeconds: 37 * minute, at: date)
        for (wp, body) in zip(route.prefix(9), SolarBody.allCases) {
            let p = Ephemeris.position(of: body, at: date)
            #expect(wp.ra == p.ra && wp.dec == p.dec && wp.distanceLy == p.distanceLy, "\(body)")
        }
        // Saturn on 2026-12-01: RA ≈ 8.0°, Dec ≈ +0.7°, 8.9 AU.
        let saturn = route[SolarBody.saturn.rawValue]
        #expect(abs(saturn.ra - 8.05) < 0.3 && abs(saturn.dec - 0.66) < 0.3)
        #expect(abs(saturn.distanceLy * Ephemeris.auPerLightYear - 8.895) < 0.02)
        // Grid waypoints keep their catalogue position.
        #expect(route.last == store.route(course: "orion", upToTargetSeconds: 37 * minute).last)
        // The sky moves with the date.
        let later = store.destination(course: "orion", targetSeconds: 5 * minute, at: date.addingTimeInterval(86_400))
        #expect(abs(later.ra - route[0].ra) > 5)
        #expect(store.dock(course: "orion", elapsed: 6 * 60, at: date)?.ra == route[0].ra)
    }

    @Test func regionLabels() {
        #expect(store.region(course: "orion", ordinal: 2) == "SOLAR SYSTEM")
        #expect(store.region(course: "orion", ordinal: 8 + 10) == "LOCAL BUBBLE")
    }

    @Test func bundledRouteTo24Hours() throws {
        let store = try CelestialStore.bundled(language: "en")
        for (key, _) in store.courses {
            let route = store.route(course: key, upToTargetSeconds: 24 * hour)
            #expect(route.count == 9 + (24 * hour - 30 * minute) / (5 * minute))
            #expect(route.allSatisfy { $0.distanceLy > 0 })
            #expect(Set(route.map(\.objectKey)).count == route.count, "duplicate on \(key)")
        }
    }
}
