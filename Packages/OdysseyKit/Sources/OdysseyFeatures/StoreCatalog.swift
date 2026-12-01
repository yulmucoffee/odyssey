import Foundation
import OdysseyCore
import OdysseyCelestial

/// The real catalogue: celestial.sqlite through `CelestialStore` (one primary-key read per lookup).
public struct StoreCatalog: CourseCatalog {
    public let store: CelestialStore

    public init(store: CelestialStore) { self.store = store }

    /// The bundled DB, or nil if it cannot be opened.
    public static func bundled() -> StoreCatalog? {
        (try? CelestialStore.bundled()).map(StoreCatalog.init(store:))
    }

    public var courses: [(key: String, name: String)] {
        store.courses.map { ($0.key, $0.displayName.uppercased()) }
    }

    public func waypoint(course: String, ordinal: Int) -> WaypointInfo {
        guard let c = store.course(key: course) ?? store.allCourses.first else {
            return store.destination(course: course, targetSeconds: Int(WaypointSchedule.time(ofOrdinal: ordinal)))
        }
        let o = min(max(ordinal, WaypointSchedule.firstOrdinal), c.maxOrdinal)
        if let wp = try? store.waypoint(course: c, ordinal: o) { return store.info(from: wp) }
        return store.destination(course: course, targetSeconds: Int(WaypointSchedule.time(ofOrdinal: o)))
    }

    public func route(course: String, upToTargetSeconds target: Int) -> [WaypointInfo] {
        store.route(course: course, upToTargetSeconds: target)
    }

    public func destination(course: String, targetSeconds: Int) -> WaypointInfo {
        store.destination(course: course, targetSeconds: targetSeconds)
    }

    public func dock(course: String, elapsed: TimeInterval, targetSeconds: Int?) -> WaypointInfo? {
        store.dock(course: course, elapsed: elapsed, targetSeconds: targetSeconds)
    }

    public func region(course: String, ordinal: Int) -> String {
        store.region(course: course, ordinal: ordinal)
    }
}
