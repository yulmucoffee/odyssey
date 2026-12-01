import Foundation

/// A focus interval. `end == nil` while the journey runs.
public struct FocusSegment: Hashable, Codable, Sendable {
    public var start: Date
    public var end: Date?
    public init(start: Date, end: Date? = nil) {
        self.start = start
        self.end = end
    }
    /// Duration up to `now` for an open segment; never negative.
    public func duration(now: Date) -> TimeInterval {
        max(0, (end ?? now).timeIntervalSince(start))
    }
}

/// How an ended journey finished.
public enum JourneyOutcome: String, Codable, Sendable {
    /// Elapsed reached the target.
    case completed
    /// Abort & Dock at the nearest waypoint (counts as success).
    case docked
    /// Docked before 2.5 min: recorded as "Returned to Earth", no naming.
    case returned
}

public enum JourneyStatus: String, Codable, Sendable {
    case ready, running, paused
    /// Ended; the log entry (name / title) is still pending.
    case arrived
    /// Log saved or skipped; the slot can be freed.
    case logged
}

public enum JourneyError: Error, Hashable, Sendable {
    case invalidTarget(seconds: Int)
    case invalidTransition(from: JourneyStatus, action: JourneyAction)
}

public enum JourneyAction: String, Hashable, Sendable {
    case start, pause, resume, dock, log
}

/// Timestamp-based journey timer and state machine (PLAN §4.1, §4.2).
///
/// Nothing ticks: every query and transition takes `now`, and arrival is computed as
/// `arrivedAt = runningSince + (target − accumulated)`.
public struct JourneyState: Hashable, Codable, Sendable {
    public private(set) var targetSeconds: Int
    public private(set) var status: JourneyStatus
    public private(set) var accumulatedSeconds: Double
    public private(set) var runningSince: Date?
    public private(set) var segments: [FocusSegment]
    public private(set) var arrivedAt: Date?
    public private(set) var outcome: JourneyOutcome?
    /// Waypoint reached at the end (destination, dock waypoint), nil for "Returned to Earth".
    public private(set) var finalWaypoint: Int?

    public init(targetSeconds: Int) throws(JourneyError) {
        guard Tier.isValidTarget(targetSeconds) else { throw .invalidTarget(seconds: targetSeconds) }
        self.targetSeconds = targetSeconds
        status = .ready
        accumulatedSeconds = 0
        runningSince = nil
        segments = []
        arrivedAt = nil
        outcome = nil
        finalWaypoint = nil
    }

    public var target: TimeInterval { TimeInterval(targetSeconds) }
    public var tier: Tier? { Tier.tier(forTarget: targetSeconds) }
    public var destinationIndex: Int? { WaypointSchedule.destinationIndex(forTarget: targetSeconds) }

    /// Whether the journey is still travelling (running or paused).
    public var isActive: Bool { status == .running || status == .paused }
    public var isEnded: Bool { status == .arrived || status == .logged }

    // MARK: Time math

    /// `min(target, accumulated + max(0, now − runningSince))`.
    public func elapsed(now: Date) -> TimeInterval {
        let live = runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0
        return min(target, accumulatedSeconds + live)
    }

    public func remaining(now: Date) -> TimeInterval { target - elapsed(now: now) }

    /// Progress 0…1.
    public func progress(now: Date) -> Double { elapsed(now: now) / target }

    /// When the running journey reaches its target; nil unless running.
    /// Usable directly as the end of a `Text(timerInterval:)` range.
    public var expectedArrival: Date? {
        runningSince.map { $0 + max(0, target - accumulatedSeconds) }
    }

    /// Start of the interval to feed a count-up `timerInterval` view while running:
    /// `now − elapsed` expressed without `now`, i.e. `runningSince − accumulated`.
    public var virtualStart: Date? {
        runningSince.map { $0 - accumulatedSeconds }
    }

    // MARK: Transitions

    /// ready → running.
    public mutating func start(now: Date) throws(JourneyError) {
        guard status == .ready else { throw .invalidTransition(from: status, action: .start) }
        status = .running
        runningSince = now
        segments.append(FocusSegment(start: now))
    }

    /// running → paused. If the target was reached in the meantime, the journey arrives instead
    /// (with the exact arrival timestamp) and the status after the call is `.arrived`.
    public mutating func pause(now: Date) throws(JourneyError) {
        reconcile(now: now)
        guard status == .running, let since = runningSince else {
            if status == .arrived { return }
            throw .invalidTransition(from: status, action: .pause)
        }
        let end = max(now, since)
        accumulatedSeconds = min(target, accumulatedSeconds + end.timeIntervalSince(since))
        runningSince = nil
        closeOpenSegment(at: end)
        status = .paused
    }

    /// paused → running.
    public mutating func resume(now: Date) throws(JourneyError) {
        guard status == .paused else { throw .invalidTransition(from: status, action: .resume) }
        status = .running
        runningSince = now
        segments.append(FocusSegment(start: now))
    }

    /// Abort & Dock from running or paused (PLAN §5.6). Records the real elapsed time.
    /// If the target was already reached, the journey arrives as completed instead.
    public mutating func dock(now: Date) throws(JourneyError) {
        reconcile(now: now)
        guard isActive else {
            if status == .arrived, outcome == .completed { return }
            throw .invalidTransition(from: status, action: .dock)
        }
        let e = elapsed(now: now)
        let endDate: Date
        if let since = runningSince {
            endDate = max(now, since)
            closeOpenSegment(at: endDate)
        } else {
            endDate = max(now, segments.last?.end ?? now)
        }
        accumulatedSeconds = e
        runningSince = nil
        arrivedAt = endDate
        switch WaypointSchedule.dockTarget(elapsed: e, targetSeconds: targetSeconds) {
        case .returnedToEarth:
            outcome = .returned
            finalWaypoint = nil
        case .waypoint(let ordinal):
            outcome = .docked
            finalWaypoint = ordinal
        }
        status = .arrived
    }

    /// arrived → logged (name or log title saved, or skipped).
    public mutating func markLogged() throws(JourneyError) {
        guard status == .arrived else { throw .invalidTransition(from: status, action: .log) }
        status = .logged
    }

    /// Finalises an arrival that happened while the app was suspended, using the exact
    /// computed timestamp. Safe to call at any time (foreground, significant time change).
    /// Returns true if this call caused the arrival.
    @discardableResult
    public mutating func reconcile(now: Date) -> Bool {
        guard status == .running, let since = runningSince else { return false }
        let needed = max(0, target - accumulatedSeconds)
        guard now.timeIntervalSince(since) >= needed else { return false }
        let at = since + needed
        closeOpenSegment(at: at)
        accumulatedSeconds = target
        runningSince = nil
        arrivedAt = at
        outcome = .completed
        finalWaypoint = destinationIndex
        status = .arrived
        return true
    }

    private mutating func closeOpenSegment(at date: Date) {
        guard let i = segments.indices.last, segments[i].end == nil else { return }
        segments[i].end = max(date, segments[i].start)
    }
}
