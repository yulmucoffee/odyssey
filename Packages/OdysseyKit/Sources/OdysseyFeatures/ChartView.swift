#if os(iOS)
import SwiftUI
import OdysseyCore
import OdysseyDesign
import OdysseyData

/// Chart (setup): a scale of time over the live window (PLAN §10.3).
struct ChartView: View {
    let slot: Int
    let onLaunch: (_ targetSeconds: Int, _ course: String, _ destination: WaypointInfo) -> Void
    let onClose: () -> Void

    @Environment(JourneyEngine.self) private var engine
    @Environment(\.catalog) private var catalog
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingKey.lastCourse) private var course = "centaurus"
    @AppStorage(SettingKey.explicitControls) private var explicit = false

    @State private var tier: Tier = .sprint
    @State private var hours = 0
    @State private var minutes = 25
    @State private var expeditionHours = 412
    @State private var odysseyHours = 4_500
    @State private var odysseyText = ""
    @FocusState private var typing: Bool
    @State private var launchProgress: CGFloat = 0
    @State private var launched = 0

    private var targetSeconds: Int {
        switch tier {
        case .sprint: Tier.sprint.clamp((hours * 60 + minutes) * 60)
        case .expedition: expeditionHours * 3_600
        case .odyssey: odysseyHours * 3_600
        }
    }

    private var destination: WaypointInfo { catalog.destination(course: course, targetSeconds: targetSeconds) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Spacer(minLength: 0)
            numerals
                .animation(Motion.adapt(Motion.reveal, reduceMotion: reduceMotion), value: tier)
            Spacer(minLength: 0)
            courseLine
            Spacer().frame(height: 56)
            launch
                .padding(.bottom, 40)
        }
        .contentShape(Rectangle())
        .onTapGesture { typing = false }
        .simultaneousGesture(
            MagnifyGesture().onEnded { v in
                if v.magnification > 1.15 { step(tier: +1) } else if v.magnification < 0.87 { step(tier: -1) }
            }
        )
        .gesture(
            DragGesture(minimumDistance: 30).onEnded { v in
                if v.translation.height > 90, abs(v.translation.width) < v.translation.height { onClose() }
            }
        )
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: launched)
        .onAppear {
            if !catalog.courses.contains(where: { $0.key == course }) { course = catalog.courses.first?.key ?? course }
        }
        .accessibilityAction(named: "Close") { onClose() }
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(Fmt.tierWord(tier))
                .capsLabel(Ink.primary)
                .contentTransition(.opacity)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { cycleTier() }
                .accessibilityLabel("Scale")
                .accessibilityValue(Fmt.tierWord(tier))
                .accessibilityAdjustableAction { d in step(tier: d == .increment ? 1 : -1) }
            Spacer()
            Text("CLOSE")
                .capsLabel(Ink.tertiary)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
                .accessibilityAddTraits(.isButton)
        }
        .padding(.horizontal, Metric.margin)
        .padding(.top, 4)
    }

    @ViewBuilder private var numerals: some View {
        switch tier {
        case .sprint:
            HStack(spacing: 0) {
                NumeralWheel(values: 0...99, value: $hours, digits: 2, label: "Hours")
                    .frame(width: 150)
                Text(":")
                    .font(.system(size: 72, weight: .ultraLight))
                    .foregroundStyle(Ink.tertiary)
                    .offset(y: -6)
                    .accessibilityHidden(true)
                NumeralWheel(values: 0...59, value: $minutes, digits: 2, label: "Minutes")
                    .frame(width: 150)
            }
            .onChange(of: hours) { clampSprint() }
            .onChange(of: minutes) { clampSprint() }
            .transition(.opacity)
        case .expedition:
            NumeralWheel(values: 100...999, value: $expeditionHours, digits: 3, label: "Hours")
                .frame(width: 240)
                .transition(.opacity)
        case .odyssey:
            ZStack {
                TextField("", text: $odysseyText)
                    .keyboardType(.numberPad)
                    .focused($typing)
                    .font(.chartNumeral)
                    .foregroundStyle(Ink.primary)
                    .tint(Ink.secondary)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
                    .opacity(typing ? 1 : 0)
                    .onChange(of: odysseyText) { _, new in
                        let digits = String(new.filter(\.isNumber).prefix(5))
                        if digits != new { odysseyText = digits }
                        if let n = Int(digits) { odysseyHours = min(max(n, 1_000), 10_000) }
                    }
                    .onChange(of: typing) { _, now in
                        if !now { odysseyText = String(odysseyHours) }
                    }
                    .accessibilityLabel("Hours, 1,000 to 10,000")
                if !typing {
                    Text(Fmt.grouped(odysseyHours))
                        .font(.chartNumeral)
                        .foregroundStyle(Ink.primary)
                        .minimumScaleFactor(0.4)
                        .lineLimit(1)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            odysseyText = String(odysseyHours)
                            typing = true
                        }
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, Metric.margin)
            .frame(height: 132 * 3)
            .transition(.opacity)
        }
    }

    private var courseLine: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(alignment: .firstTextBaseline) {
                Text(catalog.courseName(course))
                    .capsLabel(Ink.secondary)
                    .id(course)
                    .transition(.opacity)
                Spacer(minLength: 16)
                Text("\(name(of: destination).uppercased()) · \(Fmt.distance(destination.distanceLy))")
                    .capsLabel(Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.opacity)
            }
            .padding(.horizontal, Metric.margin)
            .frame(height: 64)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 20).onEnded { v in
                    guard abs(v.translation.width) > abs(v.translation.height) else { return }
                    step(course: v.translation.width < 0 ? 1 : -1)
                }
            )
            .animation(Motion.adapt(Motion.reveal, reduceMotion: reduceMotion), value: course)
            .animation(.easeInOut(duration: 0.4), value: destination.objectKey)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Course \(catalog.courseName(course)), destination \(name(of: destination))")
            .accessibilityValue(Fmt.distance(destination.distanceLy))
            .accessibilityAdjustableAction { d in step(course: d == .increment ? 1 : -1) }
        }
    }

    private var launch: some View {
        VStack(spacing: 14) {
            Text(explicit ? "LAUNCH" : "HOLD TO LAUNCH")
                .capsLabel(Color.white.opacity(0.28 + 0.64 * launchProgress))
            GeometryReader { geo in
                Rectangle()
                    .fill(Ink.secondary)
                    .frame(width: geo.size.width * launchProgress, height: Metric.hairline)
                    .frame(maxWidth: .infinity)
            }
            .frame(height: Metric.hairline)
            .padding(.horizontal, 64)
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .holdToConfirm(duration: Motion.launchHold, progress: $launchProgress, onComplete: launchNow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Launch")
        .accessibilityHint("Press and hold, or use the Launch action")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Launch", launchNow)
        .accessibilityAction(.default, launchNow)
    }

    // MARK: Actions

    private func name(of w: WaypointInfo) -> String {
        w.name ?? engine.nickname(for: w.objectKey) ?? w.objectKey
    }

    private func clampSprint() {
        if hours == 0 && minutes < 5 { minutes = 5 }
    }

    private func cycleTier() {
        let all = Tier.allCases
        tier = all[(all.firstIndex(of: tier)! + 1) % all.count]
        typing = false
    }

    private func step(tier delta: Int) {
        let all = Tier.allCases
        let i = min(max(all.firstIndex(of: tier)! + delta, 0), all.count - 1)
        tier = all[i]
        typing = false
    }

    private func step(course delta: Int) {
        let keys = catalog.courses.map(\.key)
        guard !keys.isEmpty else { return }
        let i = keys.firstIndex(of: course) ?? 0
        course = keys[(i + delta + keys.count) % keys.count]
    }

    private func launchNow() {
        typing = false
        launched += 1
        onLaunch(targetSeconds, course, destination)
    }
}

#Preview("Chart") {
    let container = try! OdysseySchema.makeContainer(inMemory: true)
    ChartView(slot: 0, onLaunch: { _, _, _ in }, onClose: {})
        .environment(JourneyEngine(context: container.mainContext))
        .modelContainer(container)
        .background(.black)
        .preferredColorScheme(.dark)
}
#endif
