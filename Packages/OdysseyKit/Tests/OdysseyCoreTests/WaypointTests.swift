import Testing
@testable import OdysseyCore

private let min = 60
private let hour = 3_600

@Suite("Waypoints")
struct WaypointTests {
    @Test func tourTimes() {
        #expect(SolarBody.allCases.map(\.minutes) == [5, 7, 9, 11, 14, 18, 22, 26, 30])
        #expect(WaypointSchedule.time(ofOrdinal: 0) == 300)
        #expect(WaypointSchedule.time(ofOrdinal: 8) == 1_800)
        #expect(WaypointSchedule.time(ofSlot: 0) == 1_800)
        #expect(WaypointSchedule.time(ofSlot: 1) == 2_100)
        #expect(WaypointSchedule.time(ofSlot: WaypointSchedule.lastGridSlot) == 36_000_000)
        #expect(WaypointSchedule.gridSlot(ofOrdinal: 7) == nil)
        #expect(WaypointSchedule.gridSlot(ofOrdinal: 8) == 0)
        #expect(WaypointSchedule.solarBody(ofOrdinal: 8) == .pluto)
        #expect(WaypointSchedule.solarBody(ofOrdinal: 9) == nil)
    }

    @Test func timesStrictlyIncrease() {
        for o in 0 ..< 40 {
            #expect(WaypointSchedule.time(ofOrdinal: o) < WaypointSchedule.time(ofOrdinal: o + 1))
        }
    }

    @Test(arguments: [
        (5 * min, 0), (6 * min, 0), (7 * min, 1), (13 * min, 3), (14 * min, 4),
        (26 * min, 7), (29 * min, 7), (30 * min, 8), (34 * min, 8), (35 * min, 9),
        (2 * hour + 13 * min, 8 + 20), // 2 h 10 min is slot 20
        (100 * hour, 8 + 1_194), (10_000 * hour, 8 + 119_994),
    ])
    func destination(target: Int, ordinal: Int) {
        #expect(WaypointSchedule.destinationIndex(forTarget: target) == ordinal)
    }

    @Test func destinationEdgeCases() {
        #expect(WaypointSchedule.destinationIndex(forTarget: 0) == nil)
        #expect(WaypointSchedule.destinationIndex(forTarget: 299) == nil)
        #expect(WaypointSchedule.destinationIndex(forTarget: 20_000 * hour) == WaypointSchedule.lastOrdinal)
        // Every valid sprint target lands on a waypoint at or before it, at most 4 min early.
        for t in stride(from: Tier.sprint.range.lowerBound, through: Tier.sprint.range.upperBound, by: 60) {
            let d = WaypointSchedule.destinationIndex(forTarget: t)!
            let td = WaypointSchedule.time(ofOrdinal: d)
            #expect(td <= Double(t))
            #expect(Double(t) - td <= 240)
            #expect(d == WaypointSchedule.lastOrdinal || WaypointSchedule.time(ofOrdinal: d + 1) > Double(t))
        }
        // Expedition and Odyssey targets always sit on the grid.
        for h in [100, 101, 999, 1_000, 5_555, 10_000] {
            let d = WaypointSchedule.destinationIndex(forTarget: h * hour)!
            #expect(WaypointSchedule.time(ofOrdinal: d) == Double(h * hour))
        }
    }

    @Test func dockRules() {
        typealias W = WaypointSchedule
        #expect(W.dockIndex(elapsed: 0) == nil)
        #expect(W.dockIndex(elapsed: 149.9) == nil)
        #expect(W.dockIndex(elapsed: 150) == 0, "2.5 min docks at the Moon")
        #expect(W.dockIndex(elapsed: 360) == 0, "6:00 tie Moon/Mercury → Moon (passed)")
        #expect(W.dockIndex(elapsed: 361) == 1)
        #expect(W.dockIndex(elapsed: 16 * 60) == 4, "tie Jupiter/Saturn → Jupiter")
        #expect(W.dockIndex(elapsed: 16 * 60 + 1) == 5)
        #expect(W.dockIndex(elapsed: 28 * 60) == 7, "tie Neptune/Pluto → Neptune")
        #expect(W.dockIndex(elapsed: 32 * 60 + 30) == 8, "tie on grid → passed slot")
        #expect(W.dockIndex(elapsed: 32 * 60 + 31) == 9)
        #expect(W.dockIndex(elapsed: 1e12) == W.lastOrdinal)
        #expect(W.dockTarget(elapsed: 10) == .returnedToEarth)
    }

    @Test func dockNeverPassesDestination() {
        // Target 2 h 13 min → destination slot 20 (2 h 10 min). Docking at 2 h 12 min 59 s
        // is nearer to 2 h 15 min but must stay at the destination.
        let target = 2 * hour + 13 * min
        let e = Double(2 * hour + 12 * min + 59)
        #expect(WaypointSchedule.dockIndex(elapsed: e) == 8 + 21)
        #expect(WaypointSchedule.dockIndex(elapsed: e, targetSeconds: target) == 8 + 20)
        // Target 6 min → destination Moon.
        #expect(WaypointSchedule.dockIndex(elapsed: 359, targetSeconds: 6 * min) == 0)
    }
}

@Suite("LegTiming")
struct LegTimingTests {
    @Test func onGridTargetIsUnstretched() throws {
        let leg = try #require(LegTiming(targetSeconds: 14 * min))
        #expect(leg.destinationOrdinal == SolarBody.jupiter.rawValue)
        #expect(leg.stretchSeconds == 0)
        #expect(leg.stretchFactor == 1)
        #expect(leg.finalLegStart == 11 * 60)
        let p = leg.position(elapsed: 12.5 * 60)
        #expect(p == LegPosition(fromOrdinal: 3, toOrdinal: 4, fraction: 0.5, isFinalLeg: true))
    }

    @Test func stretchedFinalLeg() throws {
        let leg = try #require(LegTiming(targetSeconds: 2 * hour + 13 * min))
        #expect(leg.destinationOrdinal == 28)
        #expect(leg.finalLegStart == Double(2 * hour + 5 * min), "leaves previous waypoint on schedule")
        #expect(leg.finalLegEnd == Double(2 * hour + 13 * min))
        #expect(leg.stretchSeconds == 180)
        #expect(leg.stretchFactor == 8.0 / 5.0)
        #expect(leg.position(elapsed: Double(2 * hour + 9 * min)).fraction == 0.5)
        #expect(leg.position(elapsed: leg.finalLegEnd) ==
            LegPosition(fromOrdinal: 27, toOrdinal: 28, fraction: 1, isFinalLeg: true))
        #expect(leg.position(elapsed: 1e9).fraction == 1)
        // Earlier legs are on schedule.
        #expect(leg.position(elapsed: Double(hour) + 150) ==
            LegPosition(fromOrdinal: 8 + 6, toOrdinal: 8 + 7, fraction: 0.5, isFinalLeg: false))
    }

    @Test func departureLegFromEarth() throws {
        let leg = try #require(LegTiming(targetSeconds: 6 * min))
        #expect(leg.destinationOrdinal == 0)
        #expect(leg.finalLegStart == 0)
        #expect(leg.position(elapsed: 180) == LegPosition(fromOrdinal: nil, toOrdinal: 0, fraction: 0.5, isFinalLeg: true))
        let long = try #require(LegTiming(targetSeconds: 30 * min))
        #expect(long.position(elapsed: 150) == LegPosition(fromOrdinal: nil, toOrdinal: 0, fraction: 0.5, isFinalLeg: false))
        #expect(long.position(elapsed: -50).fraction == 0)
        #expect(LegTiming(targetSeconds: 299) == nil)
    }

    @Test func fractionIsMonotonicWithinLegs() throws {
        let leg = try #require(LegTiming(targetSeconds: 47 * min))
        var last: (Int, Double) = (-1, -1)
        for e in stride(from: 0.0, through: 47.0 * 60, by: 7) {
            let p = leg.position(elapsed: e)
            #expect(p.fraction >= 0 && p.fraction <= 1)
            if p.toOrdinal == last.0 { #expect(p.fraction >= last.1) } else { #expect(p.toOrdinal > last.0) }
            last = (p.toOrdinal, p.fraction)
        }
        #expect(last.0 == leg.destinationOrdinal)
    }
}
