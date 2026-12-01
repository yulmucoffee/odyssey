import Foundation
import Testing
@testable import OdysseyCore

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

@Suite("SlotSet")
struct SlotSetTests {
    @Test func startingBAutoPausesA() throws {
        var set = SlotSet()
        #expect(try set.start(slot: 0, targetSeconds: 3_600, now: t0) == nil)
        let note = try set.start(slot: 1, targetSeconds: 1_800, now: t0 + 100)
        #expect(note == AutoPauseNote(pausedSlot: 0))
        #expect(note?.text == "I · PAUSED")
        #expect(set[0]?.status == .paused)
        #expect(set[0]?.accumulatedSeconds == 100)
        #expect(set.runningSlot == 1)
        let note2 = try set.resume(slot: 0, now: t0 + 200)
        #expect(note2?.text == "II · PAUSED")
        #expect(set.runningSlot == 0)
        #expect(set[1]?.accumulatedSeconds == 100)
    }

    @Test func autoPauseOfAlreadyArrivedJourneyGivesNoNote() throws {
        var set = SlotSet()
        try set.start(slot: 0, targetSeconds: 300, now: t0)
        let note = try set.start(slot: 2, targetSeconds: 600, now: t0 + 10_000)
        #expect(note == nil)
        #expect(set[0]?.status == .arrived)
        #expect(set[0]?.arrivedAt == t0 + 300)
        #expect(set.pendingLogSlots == [0])
    }

    @Test func slotLifecycle() throws {
        var set = SlotSet()
        try set.start(slot: 0, targetSeconds: 300, now: t0)
        #expect(throws: SlotError.slotOccupied(0)) { try set.start(slot: 0, targetSeconds: 300, now: t0) }
        #expect(throws: SlotError.slotOutOfRange(3)) { try set.start(slot: 3, targetSeconds: 300, now: t0) }
        #expect(throws: SlotError.slotEmpty(1)) { try set.pause(slot: 1, now: t0) }
        #expect(throws: SlotError.journey(.invalidTarget(seconds: 1))) { try set.start(slot: 1, targetSeconds: 1, now: t0) }
        #expect(set[1] == nil, "failed start leaves the slot empty")
        #expect(throws: SlotError.slotNotFreeable(0)) { try set.free(slot: 0) }
        let arrived = set.reconcile(now: t0 + 400)
        #expect(arrived == [0])
        try set.markLogged(slot: 0)
        try set.free(slot: 0)
        #expect(set[0] == nil)
        #expect(set.firstEmptySlot == 0)
    }

    @Test func failedResumeDoesNotPauseTheRunningJourney() throws {
        var set = SlotSet()
        try set.start(slot: 0, targetSeconds: 3_600, now: t0)
        try set.start(slot: 1, targetSeconds: 3_600, now: t0 + 1)
        try set.dock(slot: 0, now: t0 + 2)
        #expect(throws: SlotError.journey(.invalidTransition(from: .arrived, action: .resume))) {
            try set.resume(slot: 0, now: t0 + 3)
        }
        #expect(set.runningSlot == 1)
    }

    /// Property-style test: random operation sequences never leave more than one journey running,
    /// elapsed never decreases or exceeds the target, and a started/resumed slot is the running one.
    @Test(arguments: 0 ..< 40)
    func singleRunningInvariant(seed: Int) {
        var rng = SplitMix64(seed: UInt64(seed) &* 0x9E37_79B9 &+ 1)
        var set = SlotSet()
        var now = t0
        var lastElapsed: [Int: TimeInterval] = [:]
        let targets = [300, 420, 1_800, 7_980, 360_000]
        for _ in 0 ..< 400 {
            // Mostly forwards, occasionally backwards (clock tampering / NTP correction).
            let jump = Double(rng.next() % 900)
            now += rng.next() % 10 == 0 ? -jump : jump
            let slot = Int(rng.next() % 3)
            switch rng.next() % 7 {
            case 0: _ = try? set.start(slot: slot, targetSeconds: targets[Int(rng.next() % 5)], now: now)
            case 1:
                if (try? set.resume(slot: slot, now: now)) != nil { #expect(set.runningSlot == slot) }
            case 2: try? set.pause(slot: slot, now: now)
            case 3: try? set.dock(slot: slot, now: now)
            case 4: try? set.markLogged(slot: slot)
            case 5: try? set.free(slot: slot)
            default: set.reconcile(now: now)
            }
            #expect(set.runningCount <= 1)
            for i in 0 ..< 3 {
                guard let j = set[i] else { lastElapsed[i] = nil; continue }
                let e = j.elapsed(now: now)
                #expect(e >= 0 && e <= j.target)
                if j.status != .running {
                    if let prev = lastElapsed[i] { #expect(e >= prev) }
                    lastElapsed[i] = e
                } else {
                    // While running, wall clock may go backwards; only the banked part must hold.
                    if let prev = lastElapsed[i] { #expect(j.accumulatedSeconds >= prev) }
                    lastElapsed[i] = j.accumulatedSeconds
                }
                #expect(j.segments.filter { $0.end == nil }.count == (j.status == .running ? 1 : 0))
                #expect(j.segments.allSatisfy { ($0.end ?? $0.start) >= $0.start })
            }
        }
    }
}

struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
