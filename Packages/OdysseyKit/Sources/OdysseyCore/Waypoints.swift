import Foundation

/// Bodies of the shared solar grand tour (PLAN §5.2), in visiting order.
public enum SolarBody: Int, CaseIterable, Codable, Sendable {
    case moon, mercury, venus, mars, jupiter, saturn, uranus, neptune, pluto

    /// Planned arrival time on every course, in minutes.
    public var minutes: Int {
        switch self {
        case .moon: 5
        case .mercury: 7
        case .venus: 9
        case .mars: 11
        case .jupiter: 14
        case .saturn: 18
        case .uranus: 22
        case .neptune: 26
        case .pluto: 30
        }
    }

    public var seconds: TimeInterval { TimeInterval(minutes * 60) }

    /// Canonical object key used in the logbook (PLAN §4.3).
    public var objectKey: String {
        switch self {
        case .moon: "SOL-MOON"
        case .mercury: "SOL-MERCURY"
        case .venus: "SOL-VENUS"
        case .mars: "SOL-MARS"
        case .jupiter: "SOL-JUPITER"
        case .saturn: "SOL-SATURN"
        case .uranus: "SOL-URANUS"
        case .neptune: "SOL-NEPTUNE"
        case .pluto: "SOL-PLUTO"
        }
    }
}

/// The course-independent waypoint timetable (PLAN §5.1, §5.2).
///
/// Waypoints are numbered by a global **ordinal**: 0…8 are the solar tour (Moon…Pluto),
/// and ordinal `8 + k` is grid slot `k` at `30 min + 5 min · k`. Pluto is both tour body 8
/// and grid slot 0. The last grid slot, k = 119,994, sits at exactly 10,000 h.
public enum WaypointSchedule {
    public static let gridStartSeconds: TimeInterval = 30 * 60
    public static let gridStepSeconds: TimeInterval = 5 * 60
    /// Index of the last grid slot (reaches 10,000 h).
    public static let lastGridSlot = 119_994
    /// Ordinal of grid slot 0 (Pluto).
    public static let gridOrdinalOffset = SolarBody.pluto.rawValue
    public static let firstOrdinal = 0
    public static let lastOrdinal = gridOrdinalOffset + lastGridSlot
    public static var ordinals: ClosedRange<Int> { firstOrdinal ... lastOrdinal }

    /// Docking before this elapsed time records "Returned to Earth" (D4).
    public static let returnToEarthThreshold: TimeInterval = 150

    /// Planned time of waypoint `ordinal` (seconds after departure).
    public static func time(ofOrdinal ordinal: Int) -> TimeInterval {
        precondition(ordinals.contains(ordinal), "waypoint ordinal \(ordinal) out of range")
        if ordinal < gridOrdinalOffset {
            return SolarBody(rawValue: ordinal)!.seconds
        }
        return gridStartSeconds + gridStepSeconds * TimeInterval(ordinal - gridOrdinalOffset)
    }

    /// Time of grid slot `k`.
    public static func time(ofSlot k: Int) -> TimeInterval {
        time(ofOrdinal: ordinal(ofSlot: k))
    }

    public static func ordinal(ofSlot k: Int) -> Int { gridOrdinalOffset + k }

    /// Grid slot of an ordinal, or nil for tour bodies before Pluto.
    public static func gridSlot(ofOrdinal ordinal: Int) -> Int? {
        ordinal >= gridOrdinalOffset ? ordinal - gridOrdinalOffset : nil
    }

    /// Solar body of an ordinal, or nil past Pluto.
    public static func solarBody(ofOrdinal ordinal: Int) -> SolarBody? {
        SolarBody(rawValue: ordinal)
    }

    /// The last waypoint at or before `seconds`, or nil if `seconds` is before the Moon.
    /// Times past 10,000 h resolve to the last waypoint.
    public static func lastOrdinal(atOrBefore seconds: TimeInterval) -> Int? {
        guard seconds.isFinite else { return seconds > 0 ? lastOrdinal : nil }
        if seconds < SolarBody.moon.seconds { return nil }
        if seconds < gridStartSeconds {
            return SolarBody.allCases.last { $0.seconds <= seconds }!.rawValue
        }
        let k = Int(((seconds - gridStartSeconds) / gridStepSeconds).rounded(.down))
        return ordinal(ofSlot: min(k, lastGridSlot))
    }

    /// Destination for a target `T` (PLAN §5.6): the last waypoint at or before `T`.
    /// Returns nil for targets before the Moon (never valid in any tier).
    public static func destinationIndex(forTarget targetSeconds: Int) -> Int? {
        lastOrdinal(atOrBefore: TimeInterval(targetSeconds))
    }

    /// Nearest waypoint to elapsed `e` by `|t_k − e|`; a tie goes to the one already passed.
    /// Returns nil when `e < 2.5 min` ("Returned to Earth"). When `targetSeconds` is given,
    /// the result never lies beyond that journey's destination.
    public static func dockIndex(elapsed e: TimeInterval, targetSeconds: Int? = nil) -> Int? {
        guard e >= returnToEarthThreshold else { return nil }
        let cap = targetSeconds.flatMap { destinationIndex(forTarget: $0) } ?? lastOrdinal
        guard let passed = lastOrdinal(atOrBefore: e) else {
            // Between the return threshold and the Moon: the Moon is the only candidate.
            return min(firstOrdinal, cap)
        }
        if passed >= cap { return cap }
        let next = passed + 1
        let toPassed = e - time(ofOrdinal: passed)
        let toNext = time(ofOrdinal: next) - e
        return toNext < toPassed ? next : passed
    }
}

/// Result of docking: either back at Earth or at a waypoint.
public enum DockTarget: Hashable, Sendable {
    case returnedToEarth
    case waypoint(ordinal: Int)
}

extension WaypointSchedule {
    public static func dockTarget(elapsed e: TimeInterval, targetSeconds: Int? = nil) -> DockTarget {
        dockIndex(elapsed: e, targetSeconds: targetSeconds).map { .waypoint(ordinal: $0) } ?? .returnedToEarth
    }
}
