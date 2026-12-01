import Foundation
import Observation
import SwiftData
import OdysseyCore

/// Schedules (and cancels) the single arrival notification (PLAN D5).
@MainActor
public protocol ArrivalNotifying: AnyObject {
    func requestAuthorization() async
    func scheduleArrival(id: String, at date: Date, title: String, body: String)
    func cancelAll()
}

/// Owns the three journey slots, persists them, and finalises arrivals (PLAN §4.1).
///
/// Demo accelerator contract (shared with the renderer): shown elapsed =
/// `min(target, accumulatedSeconds + max(0, now − runningSince) × timeScale)`. Whenever the scale changes
/// (and before every Core transition) the journey is re-based: accumulated = shown elapsed,
/// runningSince = now, closing and reopening the focus segment. Arrival = runningSince + (target − accumulated) / scale.
@MainActor @Observable
public final class JourneyEngine {
    public private(set) var slots: SlotSet
    /// One-line note after an auto-pause ("I · PAUSED"); the UI clears it.
    public var note: String?

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored public var clock: any Clock
    @ObservationIgnored private let notifier: (any ArrivalNotifying)?
    @ObservationIgnored private var records: [Journey?] = Array(repeating: nil, count: SlotSet.capacity)
    @ObservationIgnored private var watch: Task<Void, Never>?
    private var scales: [Double] = Array(repeating: 1, count: SlotSet.capacity)
    /// Bumped on every change so views that read only computed values still refresh.
    public private(set) var revision = 0

    /// UserDefaults key for the arrival-notification setting (default on, D5).
    public static let notificationSettingKey = "arrivalNotification"

    public init(context: ModelContext, clock: any Clock = SystemClock(), notifier: (any ArrivalNotifying)? = nil) {
        self.context = context
        self.clock = clock
        self.notifier = notifier
        self.slots = SlotSet()
        load()
        reconcile()
    }

    // MARK: Queries

    public subscript(slot: Int) -> JourneyState? { slots[slot] }

    public func courseKey(_ slot: Int) -> String? { record(slot)?.courseKey }
    public func destinationName(_ slot: Int) -> String? { record(slot)?.destinationName }
    public func journeyID(_ slot: Int) -> UUID? { record(slot)?.id }
    public func timeScale(_ slot: Int) -> Double { scales.indices.contains(slot) ? scales[slot] : 1 }

    /// Shown elapsed (demo-scaled), clamped to the target.
    public func elapsed(_ slot: Int, now: Date? = nil) -> TimeInterval {
        guard let s = slots[slot] else { return 0 }
        guard let since = s.runningSince else { return s.accumulatedSeconds }
        let live = max(0, (now ?? clock.now).timeIntervalSince(since))
        return min(s.target, s.accumulatedSeconds + live * timeScale(slot))
    }

    /// Shown arrival time of a running journey (respects the demo scale).
    public func expectedArrival(_ slot: Int) -> Date? {
        guard let s = slots[slot], let since = s.runningSince else { return nil }
        return since + max(0, s.target - s.accumulatedSeconds) / timeScale(slot)
    }

    /// Start of a count-up `Text(timerInterval:)` range; only meaningful at scale 1.
    public func virtualStart(_ slot: Int) -> Date? {
        guard let s = slots[slot], let since = s.runningSince else { return nil }
        return since - s.accumulatedSeconds / timeScale(slot)
    }

    public var pendingLogSlots: [Int] { slots.pendingLogSlots }

    // MARK: Transitions

    public func start(slot: Int, targetSeconds: Int, courseKey: String, destinationName: String) throws {
        reconcile()
        let now = clock.now
        let pausedSlot = slots.runningSlot
        if let pausedSlot { rebase(pausedSlot, to: timeScale(pausedSlot), now: now) }
        if let old = slots[slot], old.status == .logged { try? slots.free(slot: slot) }
        let result = try slots.start(slot: slot, targetSeconds: targetSeconds, now: now)
        let journey = Journey(slotIndex: slot, courseKey: courseKey, targetSeconds: targetSeconds)
        journey.tierRaw = (Tier.tier(forTarget: targetSeconds) ?? .sprint).rawValue
        journey.targetSlot = WaypointSchedule.destinationIndex(forTarget: targetSeconds) ?? 0
        journey.destinationName = destinationName
        journey.createdAt = now
        context.insert(journey)
        records[slot] = journey
        scales[slot] = 1
        if let note = result?.text { self.note = note }
        if let pausedSlot { persist(pausedSlot) }
        persist(slot)
        changed()
    }

    public func pause(slot: Int) throws {
        reconcile()
        guard slots[slot]?.status == .running else { return }
        let now = clock.now
        rebase(slot, to: timeScale(slot), now: now)
        try slots.pause(slot: slot, now: now)
        persist(slot)
        changed()
    }

    public func resume(slot: Int) throws {
        reconcile()
        let pausedSlot = slots.runningSlot
        if let pausedSlot { rebase(pausedSlot, to: timeScale(pausedSlot), now: clock.now) }
        let result = try slots.resume(slot: slot, now: clock.now)
        if let note = result?.text { self.note = note }
        if let pausedSlot { persist(pausedSlot) }
        persist(slot)
        changed()
    }

    /// Abort & Dock (PLAN §5.6), using the shown (demo) elapsed.
    public func dock(slot: Int) throws {
        reconcile()
        guard let s = slots[slot], s.isActive else { return }
        let now = clock.now
        if timeScale(slot) != 1 { rebase(slot, to: 1, now: now) }
        try slots.dock(slot: slot, now: now)
        persist(slot)
        changed()
    }

    /// Changes the demo accelerator, keeping the shown elapsed continuous.
    public func setTimeScale(_ scale: Double, slot: Int) {
        reconcile()
        guard scale > 0, let s = slots[slot], s.isActive else { return }
        rebase(slot, to: scale, now: clock.now)
        persist(slot)
        changed()
    }

    /// 1× → 60× → 600× → 1×. Returns the new scale.
    @discardableResult
    public func cycleTimeScale(slot: Int) -> Double {
        let next: Double = switch timeScale(slot) {
        case ..<2: 60
        case ..<100: 600
        default: 1
        }
        setTimeScale(next, slot: slot)
        return timeScale(slot)
    }

    /// Finalises arrivals that happened while suspended, with their exact timestamps.
    /// Call on foreground, on significant time changes, and before any transition.
    @discardableResult
    public func reconcile() -> [Int] {
        let now = clock.now
        var arrived: [Int] = []
        for slot in 0..<SlotSet.capacity {
            guard let s = slots[slot], s.status == .running, let since = s.runningSince else { continue }
            let scale = timeScale(slot)
            if scale != 1 {
                let needReal = max(0, s.target - s.accumulatedSeconds) / scale
                guard now.timeIntervalSince(since) >= needReal else { continue }
                // Re-base to 1× at the exact arrival instant so Core closes it with that timestamp.
                let at = since + needReal
                replace(slot, JourneyRestore.replacing(s, accumulatedSeconds: s.target, runningSince: at))
                scales[slot] = 1
            }
            var set = slots
            if set.reconcile(now: now).contains(slot) {
                slots = set
                arrived.append(slot)
                persist(slot)
            }
        }
        if !arrived.isEmpty { changed() } else { scheduleWatch() }
        return arrived
    }

    /// Saves the log line for an arrival and frees the slot.
    /// - waypoint: the object reached, nil for "Returned to Earth".
    /// - title: the log title.
    /// - nickname: a permanent name for an unnamed object (ignored for famous ones).
    public func log(slot: Int, waypoint: WaypointInfo?, title: String?, nickname: String? = nil) throws {
        reconcile()
        guard let s = slots[slot], s.status == .arrived else { return }
        let entry = LogEntry()
        entry.journeyID = record(slot)?.id ?? UUID()
        entry.outcomeRaw = (s.outcome ?? .completed).rawValue
        entry.courseKey = record(slot)?.courseKey ?? "centaurus"
        entry.elapsedSeconds = s.accumulatedSeconds
        entry.targetSeconds = s.targetSeconds
        entry.arrivedAt = s.arrivedAt ?? clock.now
        entry.tierRaw = (s.tier ?? .sprint).rawValue
        func clean(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (t?.isEmpty ?? true) ? nil : t
        }
        let typed = clean(title)
        if let w = waypoint {
            entry.objectKey = w.objectKey
            entry.designation = w.objectKey
            entry.isFamous = w.name != nil
            entry.kindRaw = w.kind.rawValue
            entry.distanceLy = w.distanceLy
            entry.ra = w.ra; entry.dec = w.dec; entry.vmag = w.vmag; entry.bv = w.bv
            entry.slot = w.ordinal
            entry.logTitle = typed
            if let name = w.name {
                entry.displayName = name
            } else {
                if let nick = clean(nickname) { setNickname(nick, for: w.objectKey) }
                entry.displayName = self.nickname(for: w.objectKey) ?? w.objectKey
            }
        } else {
            entry.objectKey = "EARTH"
            entry.designation = "EARTH"
            entry.displayName = "EARTH"
            entry.isFamous = true
            entry.kindRaw = ObjectKind.planet.rawValue
            entry.logTitle = typed
        }
        context.insert(entry)
        try slots.markLogged(slot: slot)
        persist(slot)
        record(slot)?.endedAt = clock.now
        try slots.free(slot: slot)
        records[slot] = nil
        scales[slot] = 1
        changed()
    }

    // MARK: Nicknames (D6: editable later)

    public func nickname(for objectKey: String) -> String? {
        nicknameRecord(objectKey)?.name
    }

    public func setNickname(_ name: String, for objectKey: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let existing = nicknameRecord(objectKey) {
            existing.name = name
            existing.updatedAt = clock.now
        } else {
            context.insert(Nickname(objectKey: objectKey, name: name, now: clock.now))
        }
        // Snapshot names follow the nickname.
        let key = objectKey
        let entries = (try? context.fetch(FetchDescriptor<LogEntry>(predicate: #Predicate { $0.objectKey == key }))) ?? []
        for e in entries where !e.isFamous { e.displayName = name }
        save()
        revision += 1
    }

    public func requestNotificationPermission() async {
        await notifier?.requestAuthorization()
    }

    // MARK: Private

    private func record(_ slot: Int) -> Journey? { records.indices.contains(slot) ? records[slot] : nil }

    private func nicknameRecord(_ key: String) -> Nickname? {
        var d = FetchDescriptor<Nickname>(predicate: #Predicate { $0.objectKey == key },
                                          sortBy: [SortDescriptor(\.createdAt)])
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    private func replace(_ slot: Int, _ state: JourneyState) {
        var all = slots.slots
        all[slot] = state
        slots = JourneyRestore.slotSet(all)
    }

    /// accumulated = shown elapsed, runningSince = now (segment closed and reopened), new scale.
    private func rebase(_ slot: Int, to newScale: Double, now: Date) {
        guard let s = slots[slot], s.isActive else { return }
        let shown = elapsed(slot, now: now)
        var segments = s.segments
        var since: Date?
        if s.status == .running {
            since = now
            if let i = segments.indices.last, segments[i].end == nil, segments[i].start < now {
                segments[i].end = now
                segments.append(FocusSegment(start: now))
            }
        }
        let rebased = JourneyRestore.state(targetSeconds: s.targetSeconds, status: s.status,
                                           accumulatedSeconds: shown, runningSince: since, segments: segments,
                                           arrivedAt: s.arrivedAt, outcome: s.outcome, finalWaypoint: s.finalWaypoint)
        replace(slot, rebased ?? s)
        scales[slot] = newScale
    }

    private func load() {
        let logged = JourneyStatus.logged.rawValue
        let d = FetchDescriptor<Journey>(predicate: #Predicate { $0.statusRaw != logged },
                                         sortBy: [SortDescriptor(\.createdAt)])
        let rows = (try? context.fetch(d)) ?? []
        var states: [JourneyState?] = Array(repeating: nil, count: SlotSet.capacity)
        for row in rows where (0..<SlotSet.capacity).contains(row.slotIndex) {
            let segments = (row.segments ?? []).sorted { $0.start < $1.start }
                .map { FocusSegment(start: $0.start, end: $0.end) }
            guard let state = JourneyRestore.state(
                targetSeconds: row.targetSeconds, status: row.status,
                accumulatedSeconds: row.accumulatedSeconds, runningSince: row.runningSince,
                segments: segments, arrivedAt: row.arrivedAt,
                outcome: row.outcomeRaw.flatMap(JourneyOutcome.init(rawValue:)),
                finalWaypoint: row.finalWaypoint) else { continue }
            states[row.slotIndex] = state
            records[row.slotIndex] = row
            scales[row.slotIndex] = row.timeScale > 0 ? row.timeScale : 1
        }
        // Never more than one running journey, even if the store disagrees.
        var seenRunning = false
        for i in states.indices.reversed() where states[i]?.status == .running {
            if seenRunning, var s = states[i] { try? s.pause(now: clock.now); states[i] = s }
            seenRunning = true
        }
        slots = JourneyRestore.slotSet(states)
    }

    private func persist(_ slot: Int) {
        guard let r = record(slot), let s = slots[slot] else { return }
        r.statusRaw = s.status.rawValue
        r.accumulatedSeconds = s.accumulatedSeconds
        r.runningSince = s.runningSince
        r.arrivedAt = s.arrivedAt
        r.outcomeRaw = s.outcome?.rawValue
        r.finalWaypoint = s.finalWaypoint
        r.timeScale = timeScale(slot)
        if s.isEnded, r.endedAt == nil { r.endedAt = s.arrivedAt }
        var stored = (r.segments ?? []).sorted { $0.start < $1.start }
        for (i, seg) in s.segments.enumerated() {
            if i < stored.count {
                stored[i].start = seg.start
                stored[i].end = seg.end
            } else {
                let rec = FocusSegmentRecord(start: seg.start, end: seg.end)
                context.insert(rec)
                rec.journey = r
                stored.append(rec)
            }
        }
        r.segments = stored
    }

    private func changed() {
        save()
        revision += 1
        scheduleWatch()
        syncNotification()
    }

    private func save() {
        do { try context.save() } catch { assertionFailure("SwiftData save failed: \(error)") }
    }

    /// One sleep until the next arrival; nothing ticks (PLAN §4.2).
    private func scheduleWatch() {
        watch?.cancel()
        guard let slot = slots.runningSlot, let at = expectedArrival(slot) else { return }
        let delay = max(0, at.timeIntervalSince(clock.now)) + 0.05
        watch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.reconcile()
        }
    }

    /// Re-applies the arrival notification (e.g. after the setting changes).
    public func refreshNotification() { syncNotification() }

    private func syncNotification() {
        guard let notifier else { return }
        notifier.cancelAll()
        let enabled = UserDefaults.standard.object(forKey: Self.notificationSettingKey) as? Bool ?? true
        guard enabled, let slot = slots.runningSlot, let at = expectedArrival(slot),
              let id = record(slot)?.id else { return }
        let name = destinationName(slot) ?? ""
        notifier.scheduleArrival(id: "arrival-\(id.uuidString)", at: at,
                                 title: "ARRIVED", body: name.isEmpty ? "You have arrived." : name.uppercased())
    }
}
