#if canImport(UIKit)
import SwiftUI
import MetalKit
import UIKit
import OdysseyCore

/// The window. A live Metal view; drag drifts the viewpoint, tap is forwarded to the UI layer.
public struct SpaceView: UIViewRepresentable {
    var scene: VoyageScene
    var onTap: () -> Void

    public init(scene: VoyageScene = .ready, onTap: @escaping () -> Void = {}) {
        self.scene = scene
        self.onTap = onTap
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.framebufferOnly = true
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.autoResizeDrawable = true
        view.backgroundColor = .black
        context.coordinator.attach(to: view, onTap: onTap)
        context.coordinator.renderer?.update(scene: scene)
        return view
    }

    public func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.renderer?.update(scene: scene)
    }

    public static func dismantleUIView(_ uiView: MTKView, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    public final class Coordinator: NSObject {
        var renderer: Renderer?
        weak var view: MTKView?
        var onTap: () -> Void = {}
        private var link: CADisplayLink?
        private var lastTouch = CACurrentMediaTime()
        private var interactive = false

        func attach(to view: MTKView, onTap: @escaping () -> Void) {
            self.view = view
            self.onTap = onTap
            do {
                renderer = try Renderer(device: view.device!, colorPixelFormat: view.colorPixelFormat)
            } catch {
                assertionFailure("Renderer init failed: \(error)")
            }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            pan.maximumNumberOfTouches = 1
            view.addGestureRecognizer(pan)
            let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
            view.addGestureRecognizer(tap)

            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
            setInteractive(false)
        }

        func stop() { link?.invalidate(); link = nil }

        /// Frame governor (PLAN §9): 120 Hz while touching or easing, 30 fps cruise.
        private func setInteractive(_ on: Bool) {
            interactive = on
            link?.preferredFrameRateRange = on
                ? CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
                : CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        }

        @objc private func tick() {
            guard let view, let renderer else { return }
            let idle = CACurrentMediaTime() - lastTouch
            if interactive && idle > 3 && !renderer.dragging { setInteractive(false) }
            renderer.draw(in: view)
        }

        private func touched() {
            lastTouch = CACurrentMediaTime()
            if !interactive { setInteractive(true) }
        }

        @objc private func tap(_ g: UITapGestureRecognizer) { touched(); onTap() }

        @objc private func pan(_ g: UIPanGestureRecognizer) {
            guard let renderer, let view else { return }
            touched()
            // one screen height of drag ≈ 70° of drift around the object
            let k = Float(1.2 / view.bounds.height)
            switch g.state {
            case .began:
                renderer.dragging = true
            case .changed:
                let t = g.translation(in: view)
                renderer.camera.yaw -= Float(t.x) * k
                renderer.camera.pitch = max(-1.2, min(1.2, renderer.camera.pitch + Float(t.y) * k))
                g.setTranslation(.zero, in: view)
            default:
                let v = g.velocity(in: view)
                renderer.camera.yawVelocity = -Float(v.x) * k * 0.6
                renderer.camera.pitchVelocity = Float(v.y) * k * 0.6
                renderer.dragging = false
            }
        }
    }
}
#endif
