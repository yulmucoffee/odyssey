import Foundation
import SwiftData
import OdysseyCore

// SwiftData models (PLAN §4.3). CloudKit-safe: every stored property has a default,
// relationships are optional, and nothing is `.unique` (uniqueness is enforced in code).

/// One journey in one slot. Mirrors `JourneyState` field by field, plus slot/course metadata.
@Model
public final class Journey {
    public var id: UUID = UUID()
    public var slotIndex: Int = 0
    public var tierRaw: String = Tier.sprint.rawValue
    public var courseKey: String = "centaurus"
    /// Multiple of 60.
    public var targetSeconds: Int = 300
    /// Destination waypoint ordinal (WaypointSchedule).
    public var targetSlot: Int = 0
    public var statusRaw: String = JourneyStatus.ready.rawValue
    public var accumulatedSeconds: Double = 0
    public var runningSince: Date?
    public var createdAt: Date = Date()
    public var endedAt: Date?
    public var arrivedAt: Date?
    public var outcomeRaw: String?
    public var finalWaypoint: Int?
    /// Demo accelerator (1 = real time). `accumulatedSeconds`/`runningSince` are in real seconds;
    /// shown elapsed = real elapsed × timeScale. Rebased on every change so elapsed stays continuous.
    public var timeScale: Double = 1
    /// Display name of the destination, for the arrival notification.
    public var destinationName: String = ""
    @Relationship(deleteRule: .cascade, inverse: \FocusSegmentRecord.journey)
    public var segments: [FocusSegmentRecord]? = []

    public init(slotIndex: Int, courseKey: String, targetSeconds: Int) {
        self.slotIndex = slotIndex
        self.courseKey = courseKey
        self.targetSeconds = targetSeconds
    }

    public var status: JourneyStatus { JourneyStatus(rawValue: statusRaw) ?? .ready }
}

@Model
public final class FocusSegmentRecord {
    public var start: Date = Date()
    public var end: Date?
    public var journey: Journey?

    public init(start: Date, end: Date?) {
        self.start = start
        self.end = end
    }
}

/// One line of the logbook, with a snapshot of the object so it survives catalogue rebuilds.
@Model
public final class LogEntry {
    public var id: UUID = UUID()
    public var journeyID: UUID = UUID()
    /// completed, docked or returned (`JourneyOutcome`).
    public var outcomeRaw: String = JourneyOutcome.completed.rawValue
    public var objectKey: String = ""
    // Snapshot
    public var displayName: String = ""
    public var designation: String = ""
    /// True when the object has a real (famous) name; false → it carries a user nickname.
    public var isFamous: Bool = false
    public var kindRaw: Int = ObjectKind.star.rawValue
    public var distanceLy: Double = 0
    public var ra: Double = 0
    public var dec: Double = 0
    public var vmag: Double?
    public var bv: Double?
    // Journey
    public var courseKey: String = "centaurus"
    /// Waypoint ordinal reached, nil for "Returned to Earth".
    public var slot: Int?
    public var elapsedSeconds: Double = 0
    public var targetSeconds: Int = 0
    public var arrivedAt: Date = Date()
    public var logTitle: String?
    public var tierRaw: String = Tier.sprint.rawValue

    public init() {}

    public var outcome: JourneyOutcome { JourneyOutcome(rawValue: outcomeRaw) ?? .completed }
    public var kind: ObjectKind { ObjectKind(rawValue: kindRaw) ?? .star }

    /// The waypoint this entry reached, rebuilt from the snapshot.
    public var waypoint: WaypointInfo? {
        guard let slot else { return nil }
        return WaypointInfo(ordinal: slot, time: WaypointSchedule.time(ofOrdinal: slot), objectKey: objectKey,
                            name: isFamous ? displayName : nil, kind: kind, ra: ra, dec: dec,
                            distanceLy: distanceLy, vmag: vmag, bv: bv)
    }
}

/// A user's permanent name for an unnamed object. One per `objectKey`, enforced in code.
@Model
public final class Nickname {
    public var objectKey: String = ""
    public var name: String = ""
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(objectKey: String, name: String, now: Date = Date()) {
        self.objectKey = objectKey
        self.name = name
        self.createdAt = now
        self.updatedAt = now
    }
}

public enum OdysseySchema {
    public static let models: [any PersistentModel.Type] = [
        Journey.self, FocusSegmentRecord.self, LogEntry.self, Nickname.self,
    ]

    /// The app's container (default store for now; App Group later).
    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none)
        return try ModelContainer(for: Schema(models), configurations: config)
    }
}
