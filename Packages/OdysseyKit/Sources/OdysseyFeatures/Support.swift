@_exported import OdysseyData
import SwiftUI
import OdysseyCore

// MARK: - Environment

private struct CatalogKey: EnvironmentKey {
    static let defaultValue: any CourseCatalog = FixtureCatalog()
}

public extension EnvironmentValues {
    /// The course catalogue (celestial.sqlite in the app, fixtures in previews).
    var catalog: any CourseCatalog {
        get { self[CatalogKey.self] }
        set { self[CatalogKey.self] = newValue }
    }
}

/// Settings (PLAN §4.3: `@AppStorage`).
public enum SettingKey {
    public static let hintSeen = "hintSeen"
    public static let showRemaining = "showRemaining"
    public static let explicitControls = "explicitControls"
    public static let soundPreset = "soundPreset"
    public static let lastCourse = "lastCourse"
    // arrival notification: JourneyEngine.notificationSettingKey
}

/// Memoises routes: a long journey resolves ~1,200 waypoints, and the scene is rebuilt often.
@MainActor
final class RouteCache {
    private var key: String?
    private var value: [WaypointInfo] = []

    func route(_ catalog: any CourseCatalog, course: String, target: Int) -> [WaypointInfo] {
        let k = "\(course)|\(target)"
        if k != key {
            key = k
            value = catalog.route(course: course, upToTargetSeconds: target)
        }
        return value
    }
}

#if os(iOS)
import CoreHaptics
import UIKit

// MARK: - Haptics

/// The soft continuous rumble while holding to launch / dock (PLAN §10.2).
@MainActor
final class HoldHaptics {
    private var engine: CHHapticEngine?
    private var player: CHHapticPatternPlayer?

    func start(duration: Double) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let engine = try engine ?? CHHapticEngine()
            self.engine = engine
            try engine.start()
            let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.35),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.05),
            ], relativeTime: 0, duration: duration)
            let ramp = CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                .init(relativeTime: 0, value: 0.3), .init(relativeTime: duration, value: 1.0),
            ], relativeTime: 0)
            let pattern = try CHHapticPattern(events: [event], parameterCurves: [ramp])
            player = try engine.makePlayer(with: pattern)
            try player?.start(atTime: CHHapticTimeImmediate)
        } catch {
            player = nil
        }
    }

    func stop() {
        try? player?.stop(atTime: CHHapticTimeImmediate)
        player = nil
    }
}

// MARK: - Gestures

/// Two-finger tap on the window (hide all UI). Lives on the hosting view, so the
/// renderer's own one-finger pan and tap keep working.
struct TwoFingerTap: UIGestureRecognizerRepresentable {
    var action: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let g = UITapGestureRecognizer()
        g.numberOfTouchesRequired = 2
        g.cancelsTouchesInView = false
        return g
    }

    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) {
        if recognizer.state == .ended { action() }
    }
}

/// Press and hold for `duration`; progress runs 0→1 linearly, release early cancels (and eases back).
struct HoldToConfirm: ViewModifier {
    let duration: Double
    @Binding var progress: CGFloat
    var onBegin: () -> Void = {}
    var onCancel: () -> Void = {}
    let onComplete: () -> Void

    @State private var holding = false
    @State private var task: Task<Void, Never>?
    @State private var haptics = HoldHaptics()

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { _ in begin() }
                    .onEnded { _ in end() }
            )
    }

    private func begin() {
        guard !holding else { return }
        holding = true
        onBegin()
        haptics.start(duration: duration)
        withAnimation(.linear(duration: duration)) { progress = 1 }
        task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, holding else { return }
            holding = false
            haptics.stop()
            onComplete()
        }
    }

    private func end() {
        guard holding else { return }
        holding = false
        task?.cancel()
        haptics.stop()
        onCancel()
        withAnimation(.easeOut(duration: 0.5)) { progress = 0 }
    }
}

extension View {
    func holdToConfirm(duration: Double, progress: Binding<CGFloat>, onBegin: @escaping () -> Void = {},
                       onCancel: @escaping () -> Void = {}, onComplete: @escaping () -> Void) -> some View {
        modifier(HoldToConfirm(duration: duration, progress: progress, onBegin: onBegin, onCancel: onCancel,
                               onComplete: onComplete))
    }
}
#endif
