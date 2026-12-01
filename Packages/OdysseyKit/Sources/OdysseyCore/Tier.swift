import Foundation

/// Journey length tiers (PLAN F2). Targets are always whole minutes (multiples of 60 s).
public enum Tier: String, CaseIterable, Codable, Sendable {
    /// 5 min up to (not including) 100 h, in 1-minute steps.
    case sprint
    /// 100…999 h, whole hours.
    case expedition
    /// 1,000…10,000 h, whole hours.
    case odyssey

    public static let minuteSeconds = 60
    public static let hourSeconds = 3_600

    /// Inclusive range of valid target seconds.
    public var range: ClosedRange<Int> {
        switch self {
        case .sprint: 5 * 60 ... (100 * 3_600 - 60)
        case .expedition: 100 * 3_600 ... 999 * 3_600
        case .odyssey: 1_000 * 3_600 ... 10_000 * 3_600
        }
    }

    /// Step between valid targets, in seconds.
    public var stepSeconds: Int {
        switch self {
        case .sprint: Self.minuteSeconds
        case .expedition, .odyssey: Self.hourSeconds
        }
    }

    /// Whether `seconds` is a valid target for this tier.
    public func isValid(_ seconds: Int) -> Bool {
        range.contains(seconds) && seconds % stepSeconds == 0
    }

    /// Rounds `seconds` to the nearest step (half up) and clamps it into this tier's range.
    public func clamp(_ seconds: Int) -> Int {
        let step = stepSeconds
        let rounded = Int((Double(seconds) / Double(step)).rounded(.toNearestOrAwayFromZero)) * step
        return min(max(rounded, range.lowerBound), range.upperBound)
    }

    /// The tier whose rules accept `seconds`, or nil if no tier does
    /// (e.g. 4 min, 100 h 30 min, 999 h 30 min, 10,001 h).
    public static func tier(forTarget seconds: Int) -> Tier? {
        allCases.first { $0.isValid(seconds) }
    }

    /// Whether `seconds` is a valid target in any tier.
    public static func isValidTarget(_ seconds: Int) -> Bool {
        tier(forTarget: seconds) != nil
    }

    /// Absolute bounds across all tiers.
    public static let minimumTargetSeconds = Tier.sprint.range.lowerBound
    public static let maximumTargetSeconds = Tier.odyssey.range.upperBound
}
