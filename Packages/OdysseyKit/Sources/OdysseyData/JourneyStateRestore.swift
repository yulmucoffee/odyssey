import Foundation
import OdysseyCore

/// Rebuilds `JourneyState` / `SlotSet` values from stored fields. OdysseyCore keeps their setters
/// private, so this goes through their `Codable` conformance (same synthesized keys).
public enum JourneyRestore {
    private struct StateMirror: Codable {
        var targetSeconds: Int
        var status: JourneyStatus
        var accumulatedSeconds: Double
        var runningSince: Date?
        var segments: [FocusSegment]
        var arrivedAt: Date?
        var outcome: JourneyOutcome?
        var finalWaypoint: Int?
    }

    private struct SlotSetMirror: Codable {
        var slots: [JourneyState?]
    }

    public static func state(targetSeconds: Int, status: JourneyStatus, accumulatedSeconds: Double,
                             runningSince: Date?, segments: [FocusSegment], arrivedAt: Date?,
                             outcome: JourneyOutcome?, finalWaypoint: Int?) -> JourneyState? {
        let mirror = StateMirror(targetSeconds: targetSeconds, status: status,
                                 accumulatedSeconds: accumulatedSeconds, runningSince: runningSince,
                                 segments: segments, arrivedAt: arrivedAt, outcome: outcome,
                                 finalWaypoint: finalWaypoint)
        guard let data = try? JSONEncoder().encode(mirror) else { return nil }
        return try? JSONDecoder().decode(JourneyState.self, from: data)
    }

    /// Copy of `s` with some time fields replaced.
    public static func replacing(_ s: JourneyState, accumulatedSeconds: Double, runningSince: Date?) -> JourneyState {
        state(targetSeconds: s.targetSeconds, status: s.status, accumulatedSeconds: accumulatedSeconds,
              runningSince: runningSince, segments: s.segments, arrivedAt: s.arrivedAt, outcome: s.outcome,
              finalWaypoint: s.finalWaypoint) ?? s
    }

    public static func slotSet(_ slots: [JourneyState?]) -> SlotSet {
        var padded = Array(slots.prefix(SlotSet.capacity))
        while padded.count < SlotSet.capacity { padded.append(nil) }
        guard let data = try? JSONEncoder().encode(SlotSetMirror(slots: padded)),
              let set = try? JSONDecoder().decode(SlotSet.self, from: data) else { return SlotSet() }
        return set
    }

    /// An arrived journey for re-opening the window at a logged object.
    public static func arrived(targetSeconds: Int, elapsed: Double, at date: Date, ordinal: Int?,
                               outcome: JourneyOutcome) -> JourneyState? {
        state(targetSeconds: targetSeconds, status: .arrived, accumulatedSeconds: elapsed, runningSince: nil,
              segments: [], arrivedAt: date, outcome: outcome, finalWaypoint: ordinal)
    }
}
