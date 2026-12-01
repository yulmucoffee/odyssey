import Testing
@testable import OdysseyCore

@Suite("Tier")
struct TierTests {
    @Test(arguments: [
        (300, Tier.sprint), (359_940, .sprint), (7_980, .sprint),
        (360_000, .expedition), (3_596_400, .expedition),
        (3_600_000, .odyssey), (36_000_000, .odyssey),
    ])
    func validTargets(seconds: Int, tier: Tier) {
        #expect(Tier.tier(forTarget: seconds) == tier)
    }

    @Test(arguments: [0, 240, 299, 301, 330, 360_060, 361_800, 3_598_200, 3_599_940, 3_603_600 + 60, 36_003_600, -60])
    func invalidTargets(seconds: Int) {
        #expect(Tier.tier(forTarget: seconds) == nil)
        #expect(!Tier.isValidTarget(seconds))
    }

    @Test func clamping() {
        #expect(Tier.sprint.clamp(0) == 300)
        #expect(Tier.sprint.clamp(329) == 300)
        #expect(Tier.sprint.clamp(330) == 360)
        #expect(Tier.sprint.clamp(400 * 3_600) == 359_940)
        #expect(Tier.expedition.clamp(5 * 3_600) == 360_000)
        #expect(Tier.expedition.clamp(150 * 3_600 + 1_799) == 150 * 3_600)
        #expect(Tier.expedition.clamp(150 * 3_600 + 1_800) == 151 * 3_600)
        #expect(Tier.expedition.clamp(2_000 * 3_600) == 999 * 3_600)
        #expect(Tier.odyssey.clamp(20_000 * 3_600) == 36_000_000)
        #expect(Tier.odyssey.clamp(0) == 3_600_000)
        for tier in Tier.allCases {
            for s in stride(from: -1_000, through: 40_000_000, by: 77_777) {
                #expect(tier.isValid(tier.clamp(s)))
            }
        }
    }

    @Test func everyValidTargetIsWholeMinutes() {
        for tier in Tier.allCases {
            #expect(tier.range.lowerBound % 60 == 0 && tier.range.upperBound % 60 == 0)
        }
    }
}
