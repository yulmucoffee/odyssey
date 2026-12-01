#if os(iOS)
import SwiftUI
import SwiftData
import OdysseyCore
import OdysseyDesign
import OdysseyData
import OdysseyRender

/// The window, with the renderer's scene. Single seam to the Metal layer.
/// Target API: `SpaceView(scene: VoyageScene, onTap: () -> Void)`.
struct WindowLayer: View {
    let scene: VoyageScene
    let onTap: () -> Void

    var body: some View {
        SpaceView(scene: scene, onTap: onTap)
    }
}

/// Root of the app: the live window fills the screen and is never covered by panels.
/// Everything else is type and hairlines laid over it (PLAN §10).
public struct OdysseyRootView: View {
    enum Mode: Equatable { case space, chart, voyage, log, settings, memory }

    @Environment(JourneyEngine.self) private var engine
    @Environment(\.catalog) private var catalog
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingKey.hintSeen) private var hintSeen = false
    @AppStorage(SettingKey.explicitControls) private var explicit = false
    @AppStorage(SettingKey.lastCourse) private var lastCourse = "centaurus"

    @State private var selected = 0
    @State private var mode: Mode = .space
    @State private var controlsVisible = false
    @State private var uiHidden = false
    @State private var memory: LogEntry?
    @State private var hideTask: Task<Void, Never>?
    @State private var routes = RouteCache()
    @State private var didRestore = false

    public init() {}

    public var body: some View {
        WindowLayer(scene: scene, onTap: windowTapped)
            .gesture(TwoFingerTap { fade { uiHidden.toggle() } })
            .ignoresSafeArea()
            .overlay(alignment: .top) {
                if showsTimer {
                    VoyageTimer(slot: selected)
                        .padding(.top, 6)
                        .transition(.opacity)
                }
            }
            .overlay { screens }
            .overlay(alignment: .bottom) {
                if !uiHidden, mode == .space, journey?.status != .arrived {
                    SlotMarks(selected: $selected, onLog: { go(.log) }, onSettings: { go(.settings) },
                              onChart: { go(.chart) })
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .bottom) {
                // Voyage: swipe up from the lower edge returns to Space. No glass. The band starts
                // above the home indicator (the bottom few points belong to the system's home
                // gesture, which keeps working) and is tall enough to catch a thumb swipe.
                if !uiHidden, mode == .voyage, journey?.isActive == true {
                    Color.clear
                        .frame(height: 96)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 12).onEnded { v in
                            let up = -v.translation.height
                            if up > 36, up > abs(v.translation.width) { go(.space) }
                        })
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                // Liquid Glass lives only here: a tight bottom overlay, never a full-screen container.
                if showsControls {
                    VoyageControls(slot: selected, onInteract: scheduleHide,
                                   onCapture: { fade { controlsVisible = false; uiHidden = true } },
                                   onDocked: { fade { controlsVisible = false } })
                        .padding(.bottom, 36)
                        .transition(.opacity)
                }
            }
            .background(.black)
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
            .animation(anim(Motion.fade), value: mode)
            .animation(anim(Motion.fade), value: uiHidden)
            .animation(anim(Motion.reveal), value: controlsVisible)
            .animation(anim(Motion.slow), value: journey?.status)
            .onAppear(perform: restoreSelection)
            .onChange(of: selected) {
                controlsVisible = false
                if mode == .voyage, journey?.isActive != true { mode = .space }
            }
            .onChange(of: journey?.status) { _, status in
                if status == .arrived { controlsVisible = false; uiHidden = false }
            }
            .accessibilityAction(named: uiHidden ? "Show interface" : "Hide interface") { fade { uiHidden.toggle() } }
    }

    // MARK: Screens

    @ViewBuilder private var screens: some View {
        if !uiHidden {
            if let entry = memory, mode == .memory {
                MemoryView(entry: entry, onBack: { go(.log) })
                    .transition(.opacity)
            } else if mode == .log {
                LogView(onOpen: { entry in memory = entry; go(.memory) }, onClose: { go(.space) })
                    .transition(.opacity)
            } else if mode == .settings {
                SettingsView(onClose: { go(.space) })
                    .transition(.opacity)
            } else if let j = journey, j.status == .arrived {
                ArrivalView(slot: selected, journey: j,
                            waypoint: catalog.finalWaypoint(course: courseKey, journey: j),
                            onSaved: { withAnimation(anim(Motion.slow)) { mode = .space } })
                    .id(engine.journeyID(selected))
                    .transition(.opacity)
            } else if mode == .chart, journey == nil {
                ChartView(slot: selected, onLaunch: launch, onClose: { go(.space) })
                    .transition(.opacity)
            } else if !hintSeen, mode == .space {
                FirstRunHint(onDone: { hintSeen = true })
                    .transition(.opacity)
            }
        }
    }

    // MARK: Scene

    private var journey: JourneyState? { engine[selected] }
    private var courseKey: String { engine.courseKey(selected) ?? lastCourse }

    private var showsTimer: Bool {
        !uiHidden && mode == .voyage && journey?.isActive == true
    }

    private var showsControls: Bool {
        !uiHidden && mode == .voyage && journey?.isActive == true && (controlsVisible || explicit)
    }

    /// What the window shows (contract: OdysseyCore/VoyageScene.swift).
    private var scene: VoyageScene {
        if mode == .memory, let entry = memory, let w = entry.waypoint {
            return VoyageScene(phase: .arrived, journey: nil, courseKey: entry.courseKey, route: [w])
        }
        guard let j = journey else {
            return VoyageScene(phase: .ready, journey: nil, courseKey: courseKey, route: [])
        }
        let phase: VoyageScene.Phase = switch j.status {
        case .ready: .ready
        case .running: .running
        case .paused: .paused
        case .arrived, .logged: .arrived
        }
        // An arrival ends at its final waypoint (the dock point when docked).
        var routeTarget = j.targetSeconds
        if j.isEnded {
            guard j.outcome != .returned else {
                return VoyageScene(phase: .ready, journey: nil, courseKey: courseKey, route: [])
            }
            if let o = j.finalWaypoint { routeTarget = Int(WaypointSchedule.time(ofOrdinal: o).rounded(.up)) }
        }
        #if DEBUG
        if let t = ProcessInfo.processInfo.environment["ODY_ROUTE_TARGET"].flatMap(Int.init) {
            let c = ProcessInfo.processInfo.environment["ODY_ROUTE_COURSE"] ?? courseKey
            let jj = JourneyRestore.state(targetSeconds: t, status: .running, accumulatedSeconds: 0,
                                          runningSince: Date(), segments: j.segments, arrivedAt: nil,
                                          outcome: nil, finalWaypoint: nil) ?? j
            return VoyageScene(phase: .running, journey: jj, courseKey: c,
                               route: routes.route(catalog, course: c, target: t), timeScale: 1)
        }
        #endif
        return VoyageScene(phase: phase, journey: j, courseKey: courseKey,
                           route: routes.route(catalog, course: courseKey, target: routeTarget),
                           timeScale: engine.timeScale(selected))
    }

    // MARK: Actions

    private func windowTapped() {
        if uiHidden { fade { uiHidden = false }; return }
        switch mode {
        case .space:
            if journey == nil {
                go(.chart)
            } else if journey?.isActive == true {
                go(.voyage)
                revealControls()
            }
        case .voyage:
            if controlsVisible { fade { controlsVisible = false } } else { revealControls() }
        case .memory:
            go(.log)
        default:
            break
        }
    }

    private func launch(target: Int, course: String, destination: WaypointInfo) {
        let name = destination.name ?? engine.nickname(for: destination.objectKey) ?? destination.objectKey
        do {
            try engine.start(slot: selected, targetSeconds: target, courseKey: course, destinationName: name)
            lastCourse = course
            withAnimation(anim(Motion.slow)) { mode = .voyage }
        } catch {
            go(.space)
        }
    }

    private func revealControls() {
        withAnimation(anim(Motion.reveal)) { controlsVisible = true }
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(Motion.controlsLinger))
            guard !Task.isCancelled else { return }
            withAnimation(anim(Motion.fade)) { controlsVisible = false }
        }
    }

    private func go(_ m: Mode) {
        controlsVisible = false
        if m != .memory, m != .log { memory = nil }
        withAnimation(anim(Motion.fade)) { mode = m }
    }

    private func fade(_ body: () -> Void) { withAnimation(anim(Motion.fade), body) }

    private func anim(_ a: Animation) -> Animation { Motion.adapt(a, reduceMotion: reduceMotion) }

    /// On open: a pending arrival first (PLAN §4.1), else the running journey.
    private func restoreSelection() {
        guard !didRestore else { return }
        didRestore = true
        if let pending = engine.pendingLogSlots.first {
            selected = pending
        } else if let running = engine.slots.runningSlot {
            selected = running
            mode = .voyage
        }
    }
}

#Preview("Root") {
    let container = try! OdysseySchema.makeContainer(inMemory: true)
    OdysseyRootView()
        .environment(JourneyEngine(context: container.mainContext))
        .modelContainer(container)
        .preferredColorScheme(.dark)
}
#endif
