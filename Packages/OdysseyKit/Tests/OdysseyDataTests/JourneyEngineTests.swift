import Foundation
import SwiftData
import Testing
import OdysseyCore
@testable import OdysseyData

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

@MainActor
@Suite("JourneyEngine")
struct JourneyEngineTests {
    private func makeEngine(_ clock: ManualClock) throws -> (JourneyEngine, ModelContainer) {
        let container = try OdysseySchema.makeContainer(inMemory: true)
        return (JourneyEngine(context: container.mainContext, clock: clock), container)
    }

    @Test func restoreRoundTrips() throws {
        var s = try JourneyState(targetSeconds: 3_600)
        try s.start(now: t0)
        try s.pause(now: t0 + 100)
        let r = JourneyRestore.state(targetSeconds: s.targetSeconds, status: s.status,
                                     accumulatedSeconds: s.accumulatedSeconds, runningSince: s.runningSince,
                                     segments: s.segments, arrivedAt: s.arrivedAt, outcome: s.outcome,
                                     finalWaypoint: s.finalWaypoint)
        #expect(r == s)
    }

    @Test func persistsAcrossEngines() throws {
        let clock = ManualClock(t0)
        let (engine, container) = try makeEngine(clock)
        try engine.start(slot: 1, targetSeconds: 1_800, courseKey: "orion", destinationName: "Pluto")
        clock.advance(by: 120)
        try engine.pause(slot: 1)
        let again = JourneyEngine(context: container.mainContext, clock: clock)
        #expect(again[1]?.status == .paused)
        #expect(again.elapsed(1) == 120)
        #expect(again.courseKey(1) == "orion")
    }

    @Test func demoScaleKeepsElapsedContinuousAndArrives() throws {
        let clock = ManualClock(t0)
        let (engine, container) = try makeEngine(clock)
        defer { withExtendedLifetime(container) {} }
        try engine.start(slot: 0, targetSeconds: 3_600, courseKey: "centaurus", destinationName: "X")
        clock.advance(by: 60)
        #expect(engine.elapsed(0) == 60)
        engine.setTimeScale(60, slot: 0)
        #expect(engine.elapsed(0) == 60)
        clock.advance(by: 10)
        #expect(engine.elapsed(0) == 660)
        #expect(engine.expectedArrival(0) == clock.now + (3_600 - 660) / 60)
        clock.advance(by: 100)
        #expect(engine.reconcile() == [0])
        #expect(engine[0]?.status == .arrived)
        #expect(engine[0]?.outcome == .completed)
        #expect(engine[0]?.arrivedAt == t0 + 60 + 10 + (3_600 - 660) / 60)
        #expect(engine.timeScale(0) == 1)
    }

    @Test func dockUsesShownElapsedAndLogFreesSlot() throws {
        let clock = ManualClock(t0)
        let (engine, container) = try makeEngine(clock)
        try engine.start(slot: 2, targetSeconds: 7_200, courseKey: "centaurus", destinationName: "X")
        engine.setTimeScale(600, slot: 2)
        clock.advance(by: 6) // 3,600 s shown
        try engine.dock(slot: 2)
        #expect(engine[2]?.status == .arrived)
        #expect(engine[2]?.outcome == .docked)
        #expect(engine[2]?.accumulatedSeconds == 3_600)
        let w = WaypointInfo(ordinal: engine[2]!.finalWaypoint!, time: 3_600, objectKey: "HIP 1", name: nil,
                             kind: .star, ra: 0, dec: 0, distanceLy: 10)
        try engine.log(slot: 2, waypoint: w, title: nil, nickname: "Illumina")
        #expect(engine[2] == nil)
        #expect(engine.nickname(for: "HIP 1") == "Illumina")
        let entries = try container.mainContext.fetch(FetchDescriptor<LogEntry>())
        #expect(entries.count == 1)
        #expect(entries.first?.displayName == "Illumina")
    }

    @Test func singleRunning() throws {
        let clock = ManualClock(t0)
        let (engine, container) = try makeEngine(clock)
        defer { withExtendedLifetime(container) {} }
        try engine.start(slot: 0, targetSeconds: 3_600, courseKey: "a", destinationName: "")
        clock.advance(by: 10)
        try engine.start(slot: 1, targetSeconds: 3_600, courseKey: "a", destinationName: "")
        #expect(engine[0]?.status == .paused)
        #expect(engine.note == "I · PAUSED")
        #expect(engine.slots.runningCount == 1)
    }
}
