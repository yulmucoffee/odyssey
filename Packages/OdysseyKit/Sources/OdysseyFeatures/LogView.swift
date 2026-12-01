#if os(iOS)
import SwiftUI
import SwiftData
import OdysseyCore
import OdysseyDesign
import OdysseyData

/// The Log: a mission record over the dimmed window, one line per entry, hairlines only (PLAN §10.3).
struct LogView: View {
    let onOpen: (LogEntry) -> Void
    let onClose: () -> Void

    @Query(sort: \LogEntry.arrivedAt, order: .reverse) private var entries: [LogEntry]
    @Environment(JourneyEngine.self) private var engine

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("LOG").capsLabel(Ink.secondary)
                Spacer()
                Text("CLOSE")
                    .capsLabel(Ink.tertiary)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                    .accessibilityAddTraits(.isButton)
            }
            .padding(.horizontal, Metric.margin)
            Hairline().padding(.horizontal, Metric.margin)
            if entries.isEmpty {
                Text("NO VOYAGES YET")
                    .capsLabel(Ink.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(entries) { entry in
                            row(entry)
                            Hairline()
                        }
                    }
                    .padding(.horizontal, Metric.margin)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Ink.dim.ignoresSafeArea())
        .gesture(
            DragGesture(minimumDistance: 30).onEnded { v in
                if v.translation.height > 90, abs(v.translation.width) < v.translation.height { onClose() }
            }
        )
        .accessibilityAction(named: "Close", onClose)
    }

    private func row(_ e: LogEntry) -> some View {
        let name = e.isFamous ? e.displayName : (engine.nickname(for: e.objectKey) ?? e.displayName)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Fmt.date(e.arrivedAt)).font(.logLine).foregroundStyle(Ink.tertiary)
            Text(Fmt.outcomeWord(e.outcome))
                .font(.system(size: 9)).tracking(1.6).foregroundStyle(Ink.tertiary)
                .fixedSize()
            Text(name.uppercased())
                .font(.logLine).foregroundStyle(Ink.primary)
                .lineLimit(1).layoutPriority(1)
            if let title = e.logTitle {
                Text("“\(title)”").font(.logLine).foregroundStyle(Ink.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(Fmt.duration(e.elapsedSeconds)).font(.logLine).foregroundStyle(Ink.secondary).fixedSize()
            if e.slot != nil {
                Text(Fmt.distance(e.distanceLy)).font(.logLine).foregroundStyle(Ink.secondary).fixedSize()
            }
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .onTapGesture { onOpen(e) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Reopens the window at this object")
    }
}

/// Settings: a typographic list (PLAN §10.3).
struct SettingsView: View {
    let onClose: () -> Void

    @Environment(JourneyEngine.self) private var engine
    @AppStorage(SettingKey.soundPreset) private var sound = "DEEP SPACE"
    @AppStorage(SettingKey.showRemaining) private var showRemaining = false
    @AppStorage(JourneyEngine.notificationSettingKey) private var notify = true
    @AppStorage(SettingKey.explicitControls) private var explicit = false

    private static let presets = ["DEEP SPACE", "UNKNOWN RADIO", "WAVES", "WIND", "OFF"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("SETTINGS").capsLabel(Ink.secondary)
                Spacer()
                Text("CLOSE")
                    .capsLabel(Ink.tertiary)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                    .accessibilityAddTraits(.isButton)
            }
            Hairline()
            row("SOUND", sound) {
                let i = Self.presets.firstIndex(of: sound) ?? 0
                sound = Self.presets[(i + 1) % Self.presets.count]
            }
            row("DISPLAY", showRemaining ? "REMAINING" : "ELAPSED") { showRemaining.toggle() }
            row("ARRIVAL NOTICE", notify ? "ON" : "OFF") {
                notify.toggle()
                engine.refreshNotification()
            }
            row("EXPLICIT CONTROLS", explicit ? "ON" : "OFF") { explicit.toggle() }
            Spacer().frame(height: 40)
            VStack(alignment: .leading, spacing: 10) {
                Text("CREDITS").capsLabel(Ink.secondary)
                Group {
                    Text("STARS · HIPPARCOS, GAIA DR3 · ESA")
                    Text("DEEP SKY · OPENNGC · IAU NAMES")
                    Text("IMAGERY · NASA · ESA/HUBBLE · ESO · CC BY 4.0")
                    Text("SOUND · PLACEHOLDER")
                }
                .capsLabel(Ink.tertiary)
            }
            Spacer()
            Text("ODYSSEY").capsLabel(Ink.tertiary).frame(maxWidth: .infinity).padding(.bottom, 24)
        }
        .padding(.horizontal, Metric.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Ink.dim.ignoresSafeArea())
        .gesture(
            DragGesture(minimumDistance: 30).onEnded { v in
                if v.translation.height > 90 { onClose() }
            }
        )
        .accessibilityAction(named: "Close", onClose)
    }

    private func row(_ label: String, _ value: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).capsLabel(Ink.secondary)
                Spacer()
                Text(value).capsLabel(Ink.primary).contentTransition(.opacity)
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(Motion.reveal) { action() } }
            Hairline()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

#Preview("Log") {
    let container = try! OdysseySchema.makeContainer(inMemory: true)
    let ctx = container.mainContext
    for (i, (name, title, dist, mins)) in [("Sirius", "first light", 8.6, 85), ("HIP 70890", nil, 4.24, 50),
                                            ("Orion Nebula", "the forge", 1_344.0, 1_440)].enumerated() {
        let e = LogEntry()
        e.displayName = name; e.designation = name; e.objectKey = name; e.isFamous = true
        e.logTitle = title; e.distanceLy = dist; e.elapsedSeconds = Double(mins * 60); e.slot = 8 + i
        e.arrivedAt = Date().addingTimeInterval(Double(-i) * 86_400)
        ctx.insert(e)
    }
    return LogView(onOpen: { _ in }, onClose: {})
        .background(Color.black)
        .environment(JourneyEngine(context: ctx))
        .modelContainer(container)
        .preferredColorScheme(.dark)
}

#Preview("Settings") {
    let container = try! OdysseySchema.makeContainer(inMemory: true)
    SettingsView(onClose: {})
        .background(Color.black)
        .environment(JourneyEngine(context: container.mainContext))
        .modelContainer(container)
        .preferredColorScheme(.dark)
}
#endif
