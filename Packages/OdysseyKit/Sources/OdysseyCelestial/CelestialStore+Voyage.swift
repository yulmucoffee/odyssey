import Foundation
import OdysseyCore

/// The app-facing contract (UI ⇄ renderer ⇄ catalog), returning `OdysseyCore.WaypointInfo`.
///
/// Course keys are matched case-insensitively; an unknown key falls back to the first course.
/// These calls never throw: the bundled DB is immutable, so a failed read is logged and yields
/// an empty route (or the Moon as a last-resort destination).
extension CelestialStore {
    /// Shipped courses in display order, with names in the store's language.
    public var courses: [(key: String, displayName: String)] {
        allCourses.map { ($0.key, (try? displayName(of: $0, language: language)) ?? $0.key) }
    }

    /// Waypoints from the Moon up to and including the destination for `upToTargetSeconds`
    /// (tour ordinals 0…8, then grid ordinals 8 + k), in order.
    public func route(course: String, upToTargetSeconds target: Int) -> [WaypointInfo] {
        guard let c = resolve(course),
              let dest = WaypointSchedule.destinationIndex(forTarget: target) else { return [] }
        return info(try waypoints(course: c, ordinals: WaypointSchedule.firstOrdinal ... dest)) ?? []
    }

    /// Destination for target `T` seconds: the last waypoint at or before `T` (PLAN §5.6).
    /// Targets before the Moon give the Moon; targets past the DB's coverage give its last waypoint.
    public func destination(course: String, targetSeconds: Int) -> WaypointInfo {
        let c = resolve(course)
        let ordinal = min(WaypointSchedule.destinationIndex(forTarget: targetSeconds) ?? WaypointSchedule.firstOrdinal,
                          c?.maxOrdinal ?? WaypointSchedule.firstOrdinal)
        if let c, let wp = info(try waypoint(course: c, ordinal: ordinal).map { [$0] })?.first { return wp }
        return Self.moonFallback
    }

    /// Abort & Dock at `elapsed` (PLAN §5.6): the nearest waypoint, or nil for "Returned to Earth"
    /// (elapsed under 2.5 min). Pass the journey's target so docking never goes past its destination.
    public func dock(course: String, elapsed: TimeInterval, targetSeconds: Int? = nil) -> WaypointInfo? {
        guard let c = resolve(course),
              case .waypoint(let wp)? = try? dock(course: c, elapsed: elapsed, targetSeconds: targetSeconds)
        else { return nil }
        return info([wp])?.first
    }

    /// Region label for the Live Activity at `ordinal`.
    public func region(course: String, ordinal: Int) -> String {
        guard let c = resolve(course) else { return Self.solarRegionKey }
        return (try? regionKey(course: c, ordinal: ordinal)) ?? Self.solarRegionKey
    }

    // MARK: Mapping

    private func resolve(_ key: String) -> Course? { course(key: key) ?? allCourses.first }

    private func info(_ load: @autoclosure () throws -> [Waypoint]?) -> [WaypointInfo]? {
        do {
            return try load()?.map(info(from:))
        } catch {
            assertionFailure("celestial.sqlite read failed: \(error)")
            return nil
        }
    }

    /// Converts a DB waypoint to the shared value type.
    public func info(from wp: Waypoint) -> WaypointInfo {
        let o = wp.object
        return WaypointInfo(
            ordinal: wp.ordinal, time: wp.time, objectKey: o.key,
            name: try? name(of: o, language: language),
            kind: o.kind ?? .star, ra: o.ra ?? 0, dec: o.dec ?? 0, distanceLy: o.distanceLy ?? 0,
            vmag: o.vmag, bv: o.bv, radiusRsun: o.radiusSun)
    }

    static let moonFallback = WaypointInfo(
        ordinal: 0, time: SolarBody.moon.seconds, objectKey: SolarBody.moon.objectKey, name: nil,
        kind: .moon, ra: 0, dec: 0, distanceLy: 384_400 / 9.460_730_472_580_8e12)
}
