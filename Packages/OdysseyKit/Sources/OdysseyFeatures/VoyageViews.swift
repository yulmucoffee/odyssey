#if os(iOS)
import SwiftUI
import OdysseyCore
import OdysseyDesign
import OdysseyData

/// The only thing on screen while cruising: the time, top centre, 15 pt Thin (PLAN §10.3).
/// Long-press cycles the hidden demo accelerator 1× → 60× → 600×.
struct VoyageTimer: View {
    let slot: Int
    @Environment(JourneyEngine.self) private var engine
    @AppStorage(SettingKey.showRemaining) private var showRemaining = false
    @State private var scaleNote: String?
    @State private var noteTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 6) {
            time
                .font(.voyageTimer)
                .tracking(15 * 0.12)
                .foregroundStyle(engine[slot]?.status == .paused ? Ink.tertiary : Ink.secondary)
                .frame(minWidth: 120, minHeight: 32)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 0.7) { cycleScale() }
            Text(scaleNote ?? " ")
                .capsLabel(Ink.tertiary)
                .opacity(scaleNote == nil ? 0 : 1)
                .accessibilityHidden(scaleNote == nil)
        }
        .animation(Motion.reveal, value: scaleNote)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(showRemaining ? "Remaining" : "Elapsed")
        .accessibilityAction(named: "Change demo speed") { cycleScale() }
    }

    @ViewBuilder private var time: some View {
        if let s = engine[slot] {
            let scale = engine.timeScale(slot)
            if s.status == .running, scale == 1, let start = engine.virtualStart(slot) {
                Text(timerInterval: start...(start + s.target), countsDown: showRemaining)
                    .monospacedDigit()
            } else if s.status == .running {
                TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
                    Text(label(engine.elapsed(slot, now: ctx.date), target: s.target))
                }
            } else {
                Text(label(engine.elapsed(slot), target: s.target))
            }
        }
    }

    private func label(_ elapsed: TimeInterval, target: TimeInterval) -> String {
        Fmt.clock(showRemaining ? target - elapsed : elapsed)
    }

    private func cycleScale() {
        let s = engine.cycleTimeScale(slot: slot)
        scaleNote = "×\(Int(s))"
        noteTask?.cancel()
        noteTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            scaleNote = nil
        }
    }
}

/// PAUSE · DOCK · SOUND · CAPTURE in one clear-glass capsule (PLAN §10.5). Shown only while revealed.
struct VoyageControls: View {
    let slot: Int
    /// Any touch inside keeps the row alive.
    let onInteract: () -> Void
    let onCapture: () -> Void
    let onDocked: () -> Void

    @Environment(JourneyEngine.self) private var engine
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(SettingKey.soundPreset) private var sound = "DEEP SPACE"
    @State private var dockProgress: CGFloat = 0

    private var paused: Bool { engine[slot]?.status == .paused }

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 14) {
                word(paused ? "RESUME" : "PAUSE") {
                    onInteract()
                    if paused { try? engine.resume(slot: slot) } else { try? engine.pause(slot: slot) }
                }
                dot
                dock
                dot
                word(sound == "OFF" ? "SILENCE" : "SOUND") {
                    onInteract()
                    sound = sound == "OFF" ? "DEEP SPACE" : "OFF"
                }
                dot
                word("CAPTURE") { onCapture() }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 6)
            .background {
                if reduceTransparency { Capsule().fill(Color(white: 0.04)) }
            }
            .glassEffect(reduceTransparency ? .identity : .clear.interactive(), in: .capsule)
            .overlay(Capsule().strokeBorder(Ink.hairline, lineWidth: Metric.hairline))
        }
    }

    private var dot: some View {
        Text("·").font(.label).foregroundStyle(Ink.tertiary).accessibilityHidden(true)
    }

    private func word(_ text: String, action: @escaping () -> Void) -> some View {
        Text(text)
            .capsLabel(Ink.primary)
            .contentTransition(.opacity)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }

    /// Dock is the one irreversible act: hold for 2 s while a hairline ring fills.
    private var dock: some View {
        Text("DOCK")
            .capsLabel(Ink.primary)
            .frame(minHeight: 44)
            .overlay {
                Circle()
                    .trim(from: 0, to: dockProgress)
                    .stroke(Ink.primary, lineWidth: Metric.hairline)
                    .rotationEffect(.degrees(-90))
                    .frame(width: 54, height: 54)
                    .allowsHitTesting(false)
            }
            .holdToConfirm(duration: Motion.dockHold, progress: $dockProgress, onBegin: onInteract,
                           onCancel: onInteract) { performDock() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Dock")
            .accessibilityHint("Ends the journey at the nearest object. Hold for two seconds.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Dock", performDock)
    }

    private func performDock() {
        dockProgress = 0
        try? engine.dock(slot: slot)
        onDocked()
    }
}

#Preview("Voyage") {
    let container = try! OdysseySchema.makeContainer(inMemory: true)
    let engine = JourneyEngine(context: container.mainContext)
    try? engine.start(slot: 0, targetSeconds: 85 * 60, courseKey: "orion", destinationName: "Sirius")
    return ZStack {
        Color.black.ignoresSafeArea()
        VoyageTimer(slot: 0).frame(maxHeight: .infinity, alignment: .top)
    }
    .overlay(alignment: .bottom) {
        VoyageControls(slot: 0, onInteract: {}, onCapture: {}, onDocked: {}).padding(.bottom, 40)
    }
    .environment(engine)
    .modelContainer(container)
    .preferredColorScheme(.dark)
}
#endif
