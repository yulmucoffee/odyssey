import Foundation
import GRDB
import OdysseyCore

/// Read-only access to `celestial.sqlite` (PLAN §6.3), built by tools/celestial-pipeline.
///
/// Every lookup is one or two primary-key reads, cheap enough to call while the user scrolls the
/// duration picker (PLAN §5.6). The store is `Sendable` and safe to share across actors.
public final class CelestialStore: Sendable {
    /// `meta.schema_version` this reader understands.
    public static let supportedSchemaVersion = 1
    /// Region shown for the shared solar tour (the DB's `region` table covers grid slots only).
    public static let solarRegionKey = "SOLAR SYSTEM"

    private let dbQueue: DatabaseQueue
    /// Courses sorted by `sort`, loaded once.
    public let allCourses: [Course]
    /// Display language for names ("ko", "en"); defaults to the device's preferred language.
    public let language: String
    public let buildHash: String?

    /// Opens the DB read-only. Throws if the file is missing or its schema is unsupported.
    public init(url: URL, language: String = Locale.preferredLanguages.first ?? "en") throws {
        var config = Configuration()
        config.readonly = true
        config.label = "OdysseyCelestial"
        dbQueue = try DatabaseQueue(path: url.path, configuration: config)
        let (version, hash, courses) = try dbQueue.read { db -> (String?, String?, [Course]) in
            let version = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'schema_version'")
            let hash = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'build_hash'")
            let courses = try Row.fetchAll(db, sql: "SELECT id, key, max_slot, sort FROM course ORDER BY sort, id")
                .map { Course(id: $0["id"], key: $0["key"], maxSlot: $0["max_slot"], sort: $0["sort"]) }
            return (version, hash, courses)
        }
        guard version == String(Self.supportedSchemaVersion) else {
            throw CelestialStoreError.unsupportedSchema(found: version, supported: Self.supportedSchemaVersion)
        }
        self.buildHash = hash
        self.allCourses = courses
        self.language = Self.baseLanguage(language)
    }

    /// Opens the `celestial.sqlite` shipped inside this package (built by tools/celestial-pipeline).
    public static func bundled(language: String = Locale.preferredLanguages.first ?? "en") throws -> CelestialStore {
        try CelestialStore(bundle: .module, language: language)
    }

    /// Opens `celestial.sqlite` from a bundle.
    public convenience init(bundle: Bundle, resource: String = "celestial",
                            language: String = Locale.preferredLanguages.first ?? "en") throws {
        guard let url = bundle.url(forResource: resource, withExtension: "sqlite") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "\(resource).sqlite"])
        }
        try self.init(url: url, language: language)
    }

    // MARK: Courses

    /// Course by key, case-insensitive (the DB stores lowercase keys such as "orion").
    public func course(key: String) -> Course? {
        allCourses.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }
    }

    // MARK: Objects

    public func object(key: String) throws -> CelestialObject? {
        try dbQueue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM object WHERE key = ?", arguments: [key]).map(Self.object(from:))
        }
    }

    public func object(id: Int64) throws -> CelestialObject? {
        try dbQueue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM object WHERE id = ?", arguments: [id]).map(Self.object(from:))
        }
    }

    /// Localised name for a famous object, falling back to English, else nil (show the designation).
    public func name(of object: CelestialObject, language: String) throws -> String? {
        guard let nameKey = object.nameKey else { return nil }
        return try name(forKey: nameKey, language: language)
    }

    /// Display name: localised name if any, else the canonical designation.
    public func displayName(of object: CelestialObject, language: String) throws -> String {
        try name(of: object, language: language) ?? object.key
    }

    /// Localised course name (`name_i18n` key `course:<KEY>`), falling back to the course key.
    public func displayName(of course: Course, language: String) throws -> String {
        try name(forKey: "course:\(course.key)", language: language) ?? course.key
    }

    /// One- or two-line description, falling back to English.
    public func objectDescription(of object: CelestialObject, language: String) throws -> String? {
        try dbQueue.read { db in
            try String.fetchOne(db, sql: """
                SELECT text FROM description_i18n WHERE object_id = ? AND lang IN (?, 'en')
                ORDER BY lang = ? DESC LIMIT 1
                """, arguments: [object.id, Self.baseLanguage(language), Self.baseLanguage(language)])
        }
    }

    private func name(forKey key: String, language: String) throws -> String? {
        try dbQueue.read { db in
            try String.fetchOne(db, sql: """
                SELECT name FROM name_i18n WHERE name_key = ? AND lang IN (?, 'en')
                ORDER BY lang = ? DESC LIMIT 1
                """, arguments: [key, Self.baseLanguage(language), Self.baseLanguage(language)])
        }
    }

    // MARK: Waypoints

    /// The waypoint at `ordinal` on `course`, or nil past the course's coverage.
    public func waypoint(course: Course, ordinal: Int) throws -> Waypoint? {
        guard course.contains(ordinal: ordinal) else { return nil }
        return try waypoints(course: course, ordinals: ordinal ... ordinal).first
    }

    /// Waypoints in `ordinals` (clamped to the course), in order. Used for upcoming flybys.
    public func waypoints(course: Course, ordinals: ClosedRange<Int>) throws -> [Waypoint] {
        let lo = max(ordinals.lowerBound, WaypointSchedule.firstOrdinal)
        let hi = min(ordinals.upperBound, course.maxOrdinal)
        guard lo <= hi else { return [] }
        let gridOffset = WaypointSchedule.gridOrdinalOffset
        return try dbQueue.read { db in
            var result: [Waypoint] = []
            if lo < gridOffset {
                let rows = try Row.fetchAll(db, sql: """
                    SELECT t.seq AS wp_seq, o.* FROM tour t JOIN object o ON o.id = t.object_id
                    WHERE t.seq BETWEEN ? AND ? ORDER BY t.seq
                    """, arguments: [lo, min(hi, gridOffset - 1)])
                result += rows.map { row in
                    Waypoint(courseKey: course.key, ordinal: row["wp_seq"], object: Self.object(from: row),
                             odometerLy: nil, offsetX: 0, offsetY: 0)
                }
            }
            if hi >= gridOffset {
                let rows = try Row.fetchAll(db, sql: """
                    SELECT w.slot AS wp_slot, w.s_ly AS wp_s, w.off_x AS wp_x, w.off_y AS wp_y, o.*
                    FROM waypoint w JOIN object o ON o.id = w.object_id
                    WHERE w.course_id = ? AND w.slot BETWEEN ? AND ? ORDER BY w.slot
                    """, arguments: [course.id, max(lo, gridOffset) - gridOffset, hi - gridOffset])
                result += rows.map { row in
                    let slot: Int = row["wp_slot"]
                    return Waypoint(courseKey: course.key, ordinal: WaypointSchedule.ordinal(ofSlot: slot),
                                    object: Self.object(from: row), odometerLy: row["wp_s"],
                                    offsetX: (row["wp_x"] as Double?) ?? 0, offsetY: (row["wp_y"] as Double?) ?? 0)
                }
            }
            return result
        }
    }

    /// Destination for target `T` seconds (PLAN §5.6): the last waypoint at or before `T`.
    /// Nil before the Moon, or when `T` is beyond what this course's DB covers.
    public func destination(course: Course, targetSeconds: Int) throws -> Waypoint? {
        guard let ordinal = WaypointSchedule.destinationIndex(forTarget: targetSeconds) else { return nil }
        return try waypoint(course: course, ordinal: ordinal)
    }

    /// Abort & Dock at elapsed `e` (PLAN §5.6): nearest waypoint by `|t_k − e|`, ties to the one
    /// already passed, never beyond the journey's destination or the course's coverage.
    /// Under 2.5 min the journey returns to Earth.
    public func dock(course: Course, elapsed: TimeInterval, targetSeconds: Int? = nil) throws -> DockResult {
        switch WaypointSchedule.dockTarget(elapsed: elapsed, targetSeconds: targetSeconds) {
        case .returnedToEarth:
            return .returnedToEarth
        case .waypoint(let ordinal):
            guard let wp = try waypoint(course: course, ordinal: min(ordinal, course.maxOrdinal)) else {
                return .returnedToEarth
            }
            return .waypoint(wp)
        }
    }

    // MARK: Regions and renderer data

    /// Region label for the Live Activity (e.g. "SOLAR SYSTEM", "ORION ARM").
    public func regionKey(course: Course, ordinal: Int) throws -> String {
        guard let slot = WaypointSchedule.gridSlot(ofOrdinal: ordinal) else { return Self.solarRegionKey }
        return try dbQueue.read { db in
            try String.fetchOne(db, sql: """
                SELECT region_key FROM region WHERE course_id = ? AND start_slot <= ?
                ORDER BY start_slot DESC LIMIT 1
                """, arguments: [course.id, slot])
        } ?? Self.solarRegionKey
    }

    /// Knots of the smoothed odometer `s(t)` for the renderer (`meta["spline.<course>"]`).
    public func odometerKnots(course: Course) throws -> [OdometerKnot] {
        let json = try dbQueue.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: ["spline.\(course.key)"])
        }
        guard let data = json?.data(using: .utf8) else { return [] }
        return try JSONDecoder().decode([[Double]].self, from: data).compactMap { pair in
            pair.count == 2 ? OdometerKnot(seconds: pair[0], odometerLy: pair[1]) : nil
        }
    }

    /// Raw `meta` value (sources, versions, build info).
    public func meta(_ key: String) throws -> String? {
        try dbQueue.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [key])
        }
    }

    // MARK: Row mapping

    private static func object(from row: Row) -> CelestialObject {
        let kind: Int = row["kind"]
        let distSrc: Int? = row["dist_src"]
        return CelestialObject(
            id: row["id"], key: row["key"], kind: ObjectKind(rawValue: kind), kindRaw: kind,
            nameKey: row["name_key"], ra: row["ra"], dec: row["dec"],
            distanceLy: row["dist_ly"], distanceSource: distSrc.flatMap(DistanceSource.init(rawValue:)),
            distanceErrorLy: row["dist_err"], vmag: row["vmag"], bv: row["bv"], teff: row["teff"],
            radiusSun: row["radius_rsun"], majorArcmin: row["maj_arcmin"], minorArcmin: row["min_arcmin"],
            positionAngleDeg: row["pa_deg"], hubbleType: row["hubble"], famous: (row["famous"] as Int?) ?? 0,
            asset: row["asset"])
    }

    /// "ko-KR" → "ko".
    static func baseLanguage(_ language: String) -> String {
        String(language.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "en").lowercased()
    }
}
