import Foundation
import Testing
@testable import OdysseyCore

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
private func at(_ s: TimeInterval) -> Date { t0 + s }

@Suite("JourneyState time math")
struct JourneyStateTests {
    @Test func readyHasZeroElapsed() throws {
        let j = try JourneyState(targetSeconds: 25 * 60)
        #expect(j.status == .ready)
        #expect(j.elapsed(now: at(1_000)) == 0)
        #expect(j.expectedArrival == nil)
    }

    @Test func invalidTargetThrows() {
        #expect(throws: JourneyError.invalidTarget(seconds: 240)) { try JourneyState(targetSeconds: 240) }
        #expect(throws: JourneyError.invalidTarget(seconds: 301)) { try JourneyState(targetSeconds: 301) }
    }

    @Test func pauseResumeAccumulates() throws {
        var j = try JourneyState(targetSeconds: 60 * 60)
        try j.start(now: at(0))
        #expect(j.elapsed(now: at(100)) == 100)
        try j.pause(now: at(100))
        #expect(j.status == .paused)
        #expect(j.accumulatedSeconds == 100)
        #expect(j.elapsed(now: at(5_000)) == 100, "pause keeps position")
        try j.resume(now: at(1_000))
        #expect(j.elapsed(now: at(1_050)) == 150)
        try j.pause(now: at(1_200))
        #expect(j.accumulatedSeconds == 300)
        #expect(j.segments == [
            FocusSegment(start: at(0), end: at(100)),
            FocusSegment(start: at(1_000), end: at(1_200)),
        ])
    }

    @Test func backgroundGapCountsAsRunning() throws {
        var j = try JourneyState(targetSeconds: 2 * 3_600)
        try j.start(now: at(0))
        // App suspended for 40 minutes; nothing ticks, the next query just reads the clock.
        #expect(j.elapsed(now: at(40 * 60)) == 40 * 60)
        do { let arrived = j.reconcile(now: at(40 * 60)); #expect(!arrived) }
        #expect(j.status == .running)
    }

    @Test func clockGoingBackwardsIsClamped() throws {
        var j = try JourneyState(targetSeconds: 60 * 60)
        try j.start(now: at(1_000))
        #expect(j.elapsed(now: at(500)) == 0)
        try j.pause(now: at(400))
        #expect(j.accumulatedSeconds == 0)
        #expect(j.segments.last?.end == at(1_000), "segment never ends before it starts")
        try j.resume(now: at(300))
        #expect(j.elapsed(now: at(360)) == 60)
        #expect(j.elapsed(now: at(200)) == 0, "still clamped after resume")
        #expect(j.segments.allSatisfy { ($0.end ?? $0.start) >= $0.start })
    }

    @Test func arrivalTimestampIsExactWhileSuspended() throws {
        var j = try JourneyState(targetSeconds: 30 * 60)
        try j.start(now: at(0))
        try j.pause(now: at(600))
        try j.resume(now: at(10_000))
        #expect(j.expectedArrival == at(10_000 + 1_200))
        // Foregrounded hours later.
        do { let arrived = j.reconcile(now: at(50_000)); #expect(arrived) }
        #expect(j.status == .arrived)
        #expect(j.outcome == .completed)
        #expect(j.arrivedAt == at(11_200))
        #expect(j.accumulatedSeconds == 1_800)
        #expect(j.elapsed(now: at(99_999)) == 1_800)
        #expect(j.segments.last?.end == at(11_200))
        #expect(j.finalWaypoint == SolarBody.pluto.rawValue)
        do { let arrived = j.reconcile(now: at(60_000)); #expect(!arrived, "idempotent") }
    }

    @Test func arrivalExactlyAtTarget() throws {
        var j = try JourneyState(targetSeconds: 5 * 60)
        try j.start(now: at(0))
        do { let arrived = j.reconcile(now: at(299)); #expect(!arrived) }
        do { let arrived = j.reconcile(now: at(300)); #expect(arrived) }
        #expect(j.arrivedAt == at(300))
        #expect(j.finalWaypoint == SolarBody.moon.rawValue)
    }

    @Test func elapsedNeverExceedsTarget() throws {
        var j = try JourneyState(targetSeconds: 5 * 60)
        try j.start(now: at(0))
        #expect(j.elapsed(now: at(1_000_000)) == 300)
        #expect(j.remaining(now: at(1_000_000)) == 0)
        #expect(j.progress(now: at(150)) == 0.5)
    }

    @Test func pauseAfterTargetArrivesInstead() throws {
        var j = try JourneyState(targetSeconds: 5 * 60)
        try j.start(now: at(0))
        try j.pause(now: at(900))
        #expect(j.status == .arrived)
        #expect(j.arrivedAt == at(300))
    }

    @Test func dockRecordsRealElapsedAndNearestWaypoint() throws {
        var j = try JourneyState(targetSeconds: 3 * 3_600)
        try j.start(now: at(0))
        try j.dock(now: at(12 * 60 + 20)) // 12:20 → Mars (11) is 80 s away, Jupiter (14) 100 s
        #expect(j.status == .arrived)
        #expect(j.outcome == .docked)
        #expect(j.accumulatedSeconds == 740)
        #expect(j.arrivedAt == at(740))
        #expect(j.finalWaypoint == SolarBody.mars.rawValue)
        #expect(j.segments.last?.end == at(740))
    }

    @Test func dockFromPaused() throws {
        var j = try JourneyState(targetSeconds: 3 * 3_600)
        try j.start(now: at(0))
        try j.pause(now: at(16 * 60)) // tie between Jupiter (14) and Saturn (18) → Jupiter
        try j.dock(now: at(99_999))
        #expect(j.outcome == .docked)
        #expect(j.finalWaypoint == SolarBody.jupiter.rawValue)
        #expect(j.accumulatedSeconds == 960)
    }

    @Test func dockEarlyReturnsToEarth() throws {
        var j = try JourneyState(targetSeconds: 25 * 60)
        try j.start(now: at(0))
        try j.dock(now: at(149))
        #expect(j.outcome == .returned)
        #expect(j.finalWaypoint == nil)
    }

    @Test func dockAfterTargetCompletes() throws {
        var j = try JourneyState(targetSeconds: 5 * 60)
        try j.start(now: at(0))
        try j.dock(now: at(400))
        #expect(j.outcome == .completed)
        #expect(j.arrivedAt == at(300))
    }

    @Test func invalidTransitionsThrow() throws {
        var j = try JourneyState(targetSeconds: 10 * 60)
        #expect(throws: JourneyError.invalidTransition(from: .ready, action: .pause)) { try j.pause(now: at(0)) }
        #expect(throws: JourneyError.invalidTransition(from: .ready, action: .resume)) { try j.resume(now: at(0)) }
        #expect(throws: JourneyError.invalidTransition(from: .ready, action: .dock)) { try j.dock(now: at(0)) }
        #expect(throws: JourneyError.invalidTransition(from: .ready, action: .log)) { try j.markLogged() }
        try j.start(now: at(0))
        #expect(throws: JourneyError.invalidTransition(from: .running, action: .start)) { try j.start(now: at(1)) }
        #expect(throws: JourneyError.invalidTransition(from: .running, action: .resume)) { try j.resume(now: at(1)) }
        try j.dock(now: at(400))
        try j.markLogged()
        #expect(j.status == .logged)
        #expect(throws: JourneyError.invalidTransition(from: .logged, action: .dock)) { try j.dock(now: at(500)) }
    }

    @Test func codableRoundTrip() throws {
        var j = try JourneyState(targetSeconds: 100 * 3_600)
        try j.start(now: at(0))
        try j.pause(now: at(77))
        let data = try JSONEncoder().encode(j)
        #expect(try JSONDecoder().decode(JourneyState.self, from: data) == j)
    }
}

@Suite("Clock")
struct ClockTests {
    @Test func clocksAreUsableAsTheProtocol() {
        let manual = ManualClock(t0)
        manual.advance(by: 10)
        var fixed = FixedClock(t0)
        fixed.advance(by: 5)
        let clocks: [any Clock] = [manual, fixed, SystemClock()]
        #expect(clocks[0].now == at(10))
        #expect(clocks[1].now == at(5))
        manual.set(at(-100))
        #expect(manual.now == at(-100))
    }
}
