#if os(iOS)
import SwiftUI
import OdysseyCore
import OdysseyDesign
import OdysseyData

/// Arrival and naming: the same window, stopped. A bottom-left block and nothing else (PLAN §10.3, F4).
struct ArrivalView: View {
    let slot: Int
    let journey: JourneyState
    /// nil = "Returned to Earth".
    let waypoint: WaypointInfo?
    let onSaved: () -> Void

    @Environment(JourneyEngine.self) private var engine
    @State private var text = ""
    @FocusState private var focused: Bool
    @State private var arrived = false

    private var nickname: String? { waypoint.flatMap { engine.nickname(for: $0.objectKey) } }
    /// Unnamed and never named: the caret line names it (permanently).
    private var naming: Bool { waypoint != nil && waypoint?.name == nil && nickname == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title = displayTitle {
                Text(title)
                    .font(.arrivalName)
                    .foregroundStyle(Ink.primary)
            }
            Text(designation)
                .capsLabel(Ink.secondary)
            CaretField(text: $text, focused: $focused, prompt: naming ? "Name" : "Log title", onSubmit: save)
            Text(infoLine)
                .capsLabel(Ink.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.leading, Metric.margin)
        .padding(.trailing, Metric.margin * 2)
        .padding(.bottom, 56)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: arrived)
        .onAppear { arrived = true }
        .accessibilityAction(named: "Skip") { text = ""; save() }
    }

    private var displayTitle: String? {
        guard let waypoint else { return "Earth" }
        return waypoint.name ?? nickname
    }

    private var designation: String {
        guard let waypoint else { return "RETURNED" }
        return waypoint.objectKey
    }

    private var infoLine: String {
        let parts = [waypoint.map { Fmt.distance($0.distanceLy) }, Fmt.duration(journey.accumulatedSeconds),
                     Fmt.date(journey.arrivedAt ?? .now)]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    private func save() {
        focused = false
        if naming {
            try? engine.log(slot: slot, waypoint: waypoint, title: nil, nickname: text)
        } else {
            try? engine.log(slot: slot, waypoint: waypoint, title: text)
        }
        onSaved()
    }
}

/// A line that is only a thin caret until something is typed. No field box.
struct CaretField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    let prompt: String
    let onSubmit: () -> Void
    @State private var blink = false

    var body: some View {
        ZStack(alignment: .leading) {
            TextField("", text: $text)
                .focused(focused)
                .font(.caretLine)
                .foregroundStyle(Ink.primary)
                .tint(Ink.secondary)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .onSubmit(onSubmit)
                .accessibilityLabel(prompt)
            if text.isEmpty && !focused.wrappedValue {
                Rectangle()
                    .fill(Ink.secondary)
                    .frame(width: 1, height: 20)
                    .opacity(blink ? 0.15 : 1)
                    .allowsHitTesting(false)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { blink = true }
                    }
            }
        }
        .frame(height: 32)
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = true }
    }
}

/// The window reopened at a logged object, from the Log. Nicknames stay editable (D6).
struct MemoryView: View {
    let entry: LogEntry
    let onBack: () -> Void

    @Environment(JourneyEngine.self) private var engine
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if entry.isFamous {
                Text(entry.displayName).font(.arrivalName).foregroundStyle(Ink.primary)
            } else {
                TextField("", text: $text)
                    .focused($focused)
                    .font(.arrivalName)
                    .foregroundStyle(Ink.primary)
                    .tint(Ink.secondary)
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    .onSubmit { engine.setNickname(text, for: entry.objectKey) }
                    .accessibilityLabel("Name")
            }
            Text(entry.designation).capsLabel(Ink.secondary)
            if let title = entry.logTitle {
                Text("“\(title)”").font(.caretLine).foregroundStyle(Ink.secondary)
            }
            Text(info).capsLabel(Ink.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.leading, Metric.margin)
        .padding(.trailing, Metric.margin * 2)
        .padding(.bottom, 56)
        .onAppear { text = engine.nickname(for: entry.objectKey) ?? entry.displayName }
        .accessibilityAction(named: "Back to log", onBack)
    }

    private var info: String {
        var parts = [Fmt.outcomeWord(entry.outcome)]
        if entry.slot != nil { parts.append(Fmt.distance(entry.distanceLy)) }
        parts += [Fmt.duration(entry.elapsedSeconds), Fmt.date(entry.arrivedAt)]
        return parts.joined(separator: " · ")
    }
}

#Preview("Arrival") {
    let container = try! OdysseySchema.makeContainer(inMemory: true)
    let engine = JourneyEngine(context: container.mainContext)
    let catalog = FixtureCatalog()
    let w = catalog.destination(course: "centaurus", targetSeconds: 90 * 60)
    let journey = JourneyRestore.arrived(targetSeconds: 90 * 60, elapsed: 90 * 60, at: .now,
                                         ordinal: w.ordinal, outcome: .completed)!
    return ArrivalView(slot: 0, journey: journey, waypoint: w, onSaved: {})
        .background(.black)
        .environment(engine)
        .modelContainer(container)
        .preferredColorScheme(.dark)
}
#endif
