#if canImport(ActivityKit)
import ActivityKit
import Foundation

/// Live Activity payload (PLAN §11.2). Everything the widget shows arrives here; it never opens a DB.
public struct VoyageAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public enum Phase: String, Codable, Hashable, Sendable { case running, paused, arrived, docked }
        public var phase: Phase
        public var timerStart: Date      // runningSince − accumulated (virtual launch time)
        public var timerEnd: Date        // timerStart + target
        public var pausedAt: Date?
        public var region: String
        public var destination: String
        public var destinationETA: Date

        public init(phase: Phase, timerStart: Date, timerEnd: Date, pausedAt: Date?, region: String,
                    destination: String, destinationETA: Date) {
            self.phase = phase; self.timerStart = timerStart; self.timerEnd = timerEnd; self.pausedAt = pausedAt
            self.region = region; self.destination = destination; self.destinationETA = destinationETA
        }
    }

    public var journeyID: UUID
    public var slot: Int
    public var tier: String
    public var course: String

    public init(journeyID: UUID, slot: Int, tier: String, course: String) {
        self.journeyID = journeyID; self.slot = slot; self.tier = tier; self.course = course
    }
}
#endif
