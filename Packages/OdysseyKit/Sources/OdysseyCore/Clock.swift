import Foundation

/// Source of wall-clock time. Injected everywhere so tests are deterministic (PLAN §4.2).
public protocol Clock: Sendable {
    var now: Date { get }
}

/// The real wall clock.
public struct SystemClock: Clock {
    public init() {}
    public var now: Date { Date() }
}

/// An immutable-by-default clock value for tests and previews.
public struct FixedClock: Clock, Hashable {
    public var now: Date
    public init(_ now: Date = Date(timeIntervalSinceReferenceDate: 0)) { self.now = now }
    public mutating func advance(by seconds: TimeInterval) { now += seconds }
}

/// A shareable, thread-safe test clock whose time can be moved forwards or backwards.
public final class ManualClock: Clock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    public init(_ start: Date = Date(timeIntervalSinceReferenceDate: 0)) { current = start }

    public var now: Date { lock.withLock { current } }
    public func set(_ date: Date) { lock.withLock { current = date } }
    public func advance(by seconds: TimeInterval) { lock.withLock { current += seconds } }
}
