import Foundation

/// One-line note shown when starting/resuming a journey auto-pauses another (PLAN §4.1).
public struct AutoPauseNote: Hashable, Sendable {
    /// Index (0…2) of the slot that was paused.
    public let pausedSlot: Int
    public init(pausedSlot: Int) { self.pausedSlot = pausedSlot }

    /// e.g. "I · PAUSED".
    public var text: String { "\(SlotSet.romanNumeral(pausedSlot)) · PAUSED" }
}

public enum SlotError: Error, Hashable, Sendable {
    case slotOutOfRange(Int)
    case slotOccupied(Int)
    case slotEmpty(Int)
    /// Only logged (or empty) slots can be freed.
    case slotNotFreeable(Int)
    case journey(JourneyError)
}

/// Up to three independent journey slots, with at most one running journey (PLAN F1).
public struct SlotSet: Hashable, Codable, Sendable {
    public static let capacity = 3

    public private(set) var slots: [JourneyState?]

    public init() { slots = Array(repeating: nil, count: Self.capacity) }

    public subscript(slot: Int) -> JourneyState? { slots.indices.contains(slot) ? slots[slot] : nil }

    /// Index of the running journey, if any.
    public var runningSlot: Int? { slots.firstIndex { $0?.status == .running } }

    public var runningCount: Int { slots.count { $0?.status == .running } }

    /// Slot holding an arrival whose log is still pending (shown first on the next open).
    public var pendingLogSlots: [Int] { slots.indices.filter { slots[$0]?.status == .arrived } }

    public var firstEmptySlot: Int? { slots.firstIndex { $0 == nil } }

    /// Creates a journey in an empty slot and starts it, auto-pausing any other running journey.
    @discardableResult
    public mutating func start(slot: Int, targetSeconds: Int, now: Date) throws(SlotError) -> AutoPauseNote? {
        try check(slot)
        guard slots[slot] == nil else { throw .slotOccupied(slot) }
        var journey: JourneyState
        do { journey = try JourneyState(targetSeconds: targetSeconds) } catch { throw .journey(error) }
        let note = pauseOthers(except: slot, now: now)
        do { try journey.start(now: now) } catch { throw .journey(error) }
        slots[slot] = journey
        return note
    }

    /// Resumes a paused journey, auto-pausing any other running journey.
    @discardableResult
    public mutating func resume(slot: Int, now: Date) throws(SlotError) -> AutoPauseNote? {
        try check(slot)
        guard var journey = slots[slot] else { throw .slotEmpty(slot) }
        guard journey.status == .paused else {
            throw .journey(.invalidTransition(from: journey.status, action: .resume))
        }
        let note = pauseOthers(except: slot, now: now)
        do { try journey.resume(now: now) } catch { throw .journey(error) }
        slots[slot] = journey
        return note
    }

    public mutating func pause(slot: Int, now: Date) throws(SlotError) {
        try mutate(slot) { j throws(JourneyError) in try j.pause(now: now) }
    }

    public mutating func dock(slot: Int, now: Date) throws(SlotError) {
        try mutate(slot) { j throws(JourneyError) in try j.dock(now: now) }
    }

    public mutating func markLogged(slot: Int) throws(SlotError) {
        try mutate(slot) { j throws(JourneyError) in try j.markLogged() }
    }

    /// Empties a logged slot.
    public mutating func free(slot: Int) throws(SlotError) {
        try check(slot)
        guard let journey = slots[slot] else { return }
        guard journey.status == .logged else { throw .slotNotFreeable(slot) }
        slots[slot] = nil
    }

    /// Finalises any arrival that happened while suspended. Returns the slots that arrived.
    @discardableResult
    public mutating func reconcile(now: Date) -> [Int] {
        var arrived: [Int] = []
        for i in slots.indices {
            if slots[i]?.reconcile(now: now) == true { arrived.append(i) }
        }
        return arrived
    }

    // MARK: Helpers

    static func romanNumeral(_ slot: Int) -> String {
        switch slot {
        case 0: "I"
        case 1: "II"
        case 2: "III"
        default: String(slot + 1)
        }
    }

    private func check(_ slot: Int) throws(SlotError) {
        guard slots.indices.contains(slot) else { throw .slotOutOfRange(slot) }
    }

    private mutating func mutate(_ slot: Int, _ body: (inout JourneyState) throws(JourneyError) -> Void) throws(SlotError) {
        try check(slot)
        guard var journey = slots[slot] else { throw .slotEmpty(slot) }
        do { try body(&journey) } catch { throw .journey(error) }
        slots[slot] = journey
    }

    /// Pauses every running journey other than `slot`. A journey that already reached its
    /// target arrives (with its exact timestamp) instead and produces no note.
    private mutating func pauseOthers(except slot: Int, now: Date) -> AutoPauseNote? {
        var note: AutoPauseNote?
        for i in slots.indices where i != slot {
            guard var other = slots[i], other.status == .running else { continue }
            try? other.pause(now: now)
            if other.status == .paused { note = AutoPauseNote(pausedSlot: i) }
            slots[i] = other
        }
        return note
    }
}
