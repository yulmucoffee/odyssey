#if os(iOS)
import SwiftUI
import OdysseyCore
import OdysseyDesign
import OdysseyData

/// Space (home): "I  II  III" with a hairline under the selected slot, and one state line above
/// (PLAN §10.3). Swipe sideways to switch slots, up for the Log, long-press for Settings.
struct SlotMarks: View {
    @Binding var selected: Int
    let onLog: () -> Void
    let onSettings: () -> Void
    let onChart: () -> Void

    @Environment(JourneyEngine.self) private var engine
    @Environment(\.catalog) private var catalog
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingKey.explicitControls) private var explicit = false

    var body: some View {
        VStack(spacing: 18) {
            if let note = engine.note {
                Text(note).capsLabel(Ink.tertiary).transition(.opacity)
            }
            stateLine
                .capsLabel(Ink.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentTransition(.opacity)
                .id(selected)
                .transition(.opacity)
            HStack(spacing: 48) {
                ForEach(0..<SlotSet.capacity, id: \.self) { i in
                    VStack(spacing: 9) {
                        Text(Fmt.roman(i))
                            .font(.system(size: 13, weight: .light))
                            .tracking(13 * 0.2)
                            .foregroundStyle(i == selected ? Ink.primary : Ink.tertiary)
                        Rectangle()
                            .fill(i == selected ? Ink.secondary : Color.clear)
                            .frame(width: 30, height: Metric.hairline)
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .onTapGesture { select(i) }
                }
            }
            if explicit {
                HStack(spacing: 32) {
                    if engine[selected] == nil { textButton("CHART", onChart) }
                    textButton("LOG", onLog)
                    textButton("SETTINGS", onSettings)
                }
            }
        }
        .padding(.horizontal, Metric.margin)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 18).onEnded { v in
                let dx = v.translation.width, dy = v.translation.height
                if abs(dx) > abs(dy) {
                    select(min(max(selected + (dx < 0 ? 1 : -1), 0), SlotSet.capacity - 1))
                } else if dy < -40 {
                    onLog()
                }
            }
        )
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.8).onEnded { _ in onSettings() })
        .animation(Motion.adapt(Motion.fade, reduceMotion: reduceMotion), value: selected)
        .animation(Motion.adapt(Motion.fade, reduceMotion: reduceMotion), value: engine.note)
        .task(id: engine.note) {
            guard engine.note != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            engine.note = nil
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Slot \(Fmt.roman(selected))")
        .accessibilityValue(accessibleState)
        .accessibilityAdjustableAction { d in
            select(min(max(selected + (d == .increment ? 1 : -1), 0), SlotSet.capacity - 1))
        }
        .accessibilityAction(named: "Chart a journey") { if engine[selected] == nil { onChart() } }
        .accessibilityAction(named: "Log", onLog)
        .accessibilityAction(named: "Settings", onSettings)
    }

    private func textButton(_ word: String, _ action: @escaping () -> Void) -> some View {
        Text(word).capsLabel(Ink.tertiary).frame(minHeight: 44).contentShape(Rectangle())
            .onTapGesture(perform: action)
    }

    private func select(_ i: Int) {
        guard i != selected else { return }
        selected = i
    }

    private var accessibleState: String { stateText }

    private var stateLine: Text { Text(stateText) }

    private var stateText: String {
        let numeral = Fmt.roman(selected)
        guard let s = engine[selected] else { return "\(numeral) · READY" }
        let course = engine.courseKey(selected) ?? "centaurus"
        switch s.status {
        case .ready:
            return "\(numeral) · READY"
        case .running:
            let dest = engine.destinationName(selected) ?? ""
            return "\(numeral) · EN ROUTE · → \(dest.uppercased())"
        case .paused:
            return "\(numeral) · PAUSED · \(Fmt.clock(engine.elapsed(selected)))"
        case .arrived, .logged:
            let name = catalog.finalWaypoint(course: course, journey: s)?.displayName ?? "EARTH"
            return "\(numeral) · ARRIVED · \(name.uppercased())"
        }
    }
}

/// First run only: three lines in the same voice, never again (PLAN §10.4).
struct FirstRunHint: View {
    let onDone: () -> Void
    @State private var shown = false

    var body: some View {
        VStack(spacing: 16) {
            Text("HOLD TO LAUNCH")
            Text("TAP TO REVEAL")
            Text("PINCH TO CHANGE SCALE")
        }
        .capsLabel(Ink.secondary)
        .opacity(shown ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: dismiss)
        .task {
            try? await Task.sleep(for: .seconds(0.8))
            withAnimation(Motion.slow) { shown = true }
            try? await Task.sleep(for: .seconds(7))
            dismiss()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Dismiss", dismiss)
    }

    private func dismiss() {
        withAnimation(Motion.fade) { shown = false }
        onDone()
    }
}

#Preview("Space marks") {
    @Previewable @State var selected = 1
    let container = try! OdysseySchema.makeContainer(inMemory: true)
    let engine = JourneyEngine(context: container.mainContext)
    try? engine.start(slot: 0, targetSeconds: 85 * 60, courseKey: "orion", destinationName: "Sirius")
    return Color.black.ignoresSafeArea()
        .overlay(alignment: .bottom) {
            SlotMarks(selected: $selected, onLog: {}, onSettings: {}, onChart: {})
        }
        .environment(engine)
        .modelContainer(container)
        .preferredColorScheme(.dark)
}

#Preview("First run") {
    FirstRunHint(onDone: {}).background(.black)
}
#endif
