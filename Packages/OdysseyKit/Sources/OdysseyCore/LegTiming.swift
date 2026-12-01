import Foundation

/// Where the ship is along its route at a given elapsed time (PLAN §5.6).
public struct LegPosition: Hashable, Sendable {
    /// Waypoint just left, or nil when leaving Earth.
    public var fromOrdinal: Int?
    /// Waypoint being approached.
    public var toOrdinal: Int
    /// Progress along this leg, 0…1.
    public var fraction: Double
    /// Whether this is the journey's final (possibly time-stretched) leg.
    public var isFinalLeg: Bool

    public init(fromOrdinal: Int?, toOrdinal: Int, fraction: Double, isFinalLeg: Bool) {
        self.fromOrdinal = fromOrdinal
        self.toOrdinal = toOrdinal
        self.fraction = fraction
        self.isFinalLeg = isFinalLeg
    }
}

/// Leg timing for one journey. Every leg runs on its planned schedule except the final one,
/// which leaves the previous waypoint on schedule and arrives at the destination exactly at `T`.
public struct LegTiming: Hashable, Sendable {
    public let targetSeconds: Int
    public let destinationOrdinal: Int

    /// Fails (returns nil) for targets before the Moon.
    public init?(targetSeconds: Int) {
        guard let destination = WaypointSchedule.destinationIndex(forTarget: targetSeconds) else { return nil }
        self.targetSeconds = targetSeconds
        self.destinationOrdinal = destination
    }

    /// Departure time of the final leg (planned time of the waypoint before the destination, or 0 for Earth).
    public var finalLegStart: TimeInterval {
        destinationOrdinal == 0 ? 0 : WaypointSchedule.time(ofOrdinal: destinationOrdinal - 1)
    }

    /// Arrival time of the final leg: exactly `T`.
    public var finalLegEnd: TimeInterval { TimeInterval(targetSeconds) }

    /// How much later than planned the destination is reached (0 when `T` sits on a waypoint).
    public var stretchSeconds: TimeInterval {
        finalLegEnd - WaypointSchedule.time(ofOrdinal: destinationOrdinal)
    }

    /// Ratio of the final leg's actual duration to its planned duration (1 when unstretched).
    public var stretchFactor: Double {
        let planned = WaypointSchedule.time(ofOrdinal: destinationOrdinal) - finalLegStart
        return (finalLegEnd - finalLegStart) / planned
    }

    /// Position for elapsed `e`, clamped to 0…T.
    public func position(elapsed e: TimeInterval) -> LegPosition {
        let e = min(max(e.isNaN ? 0 : e, 0), finalLegEnd)
        if e >= finalLegStart {
            let fraction = clampUnit((e - finalLegStart) / (finalLegEnd - finalLegStart))
            return LegPosition(
                fromOrdinal: destinationOrdinal == 0 ? nil : destinationOrdinal - 1,
                toOrdinal: destinationOrdinal, fraction: fraction, isFinalLeg: true)
        }
        // A normal, unstretched leg strictly before the final one.
        guard let passed = WaypointSchedule.lastOrdinal(atOrBefore: e) else {
            let fraction = clampUnit(e / WaypointSchedule.time(ofOrdinal: 0))
            return LegPosition(fromOrdinal: nil, toOrdinal: 0, fraction: fraction, isFinalLeg: false)
        }
        let start = WaypointSchedule.time(ofOrdinal: passed)
        let end = WaypointSchedule.time(ofOrdinal: passed + 1)
        return LegPosition(fromOrdinal: passed, toOrdinal: passed + 1,
                           fraction: clampUnit((e - start) / (end - start)), isFinalLeg: false)
    }

    private func clampUnit(_ x: Double) -> Double { min(max(x, 0), 1) }
}
