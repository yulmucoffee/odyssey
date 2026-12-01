import Foundation
import Metal
import MetalKit
import QuartzCore
import simd
import os
import OdysseyCore

/// Layout must match `FrameUniforms` in Odyssey.metal.
struct FrameUniforms {
    var camRight: SIMD4<Float>
    var camUp: SIMD4<Float>
    var camForward: SIMD4<Float>
    var viewport: SIMD4<Float>
    var sky: SIMD4<Float>
    var camPosLy: SIMD4<Float>
}

/// Layout must match `HeroUniforms` in Odyssey.metal.
struct HeroUniforms {
    var center: SIMD4<Float>
    var bodyX: SIMD4<Float>
    var bodyY: SIMD4<Float>
    var bodyZ: SIMD4<Float>
    var sunDir: SIMD4<Float>
    var atmosphere: SIMD4<Float>
    var ring: SIMD4<Float>
    var tint: SIMD4<Float>
    var star: SIMD4<Float>
    var misc: SIMD4<Float>
}

/// Look-around offsets. In flight they spring back; on arrival they orbit the viewpoint around the object (D8).
struct WindowCamera {
    var yaw: Float = 0
    var pitch: Float = 0
    var yawVelocity: Float = 0
    var pitchVelocity: Float = 0
    var verticalFov: Float = 50 * .pi / 180

    mutating func step(dt: Float, dragging: Bool, springBack: Bool) {
        guard !dragging else { return }
        yaw += yawVelocity * dt
        pitch += pitchVelocity * dt
        let damping = exp(-dt / 0.45)
        yawVelocity *= damping
        pitchVelocity *= damping
        if springBack {
            let k = 1 - exp(-dt / 1.6)
            yaw -= yaw * k; pitch -= pitch * k
        }
        pitch = max(-1.3, min(1.3, pitch))
    }
}

enum RenderTuning {
    static let skyGain: Float = 0.09
    static let starGain: Float = 90
    static let starSigmaPx: Float = 1.1
    static let grain: Float = 0.012
    static let sunIrradiance: Float = 1.35
    static let starFluxClamp: Float = 600
    static let starSurface: Float = 1.6
}

@MainActor
public final class Renderer: NSObject {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let skyPipeline, starPipeline, heroPipeline, postPipeline: MTLRenderPipelineState
    private let skyCube, moonAlbedo, moonSlope: MTLTexture
    private let dummy2D: MTLTexture
    private let starBuffer: MTLBuffer
    private let starCount: Int
    private var hdrTarget: MTLTexture?
    private let inflight = DispatchSemaphore(value: 3)
    private let startTime = CACurrentMediaTime()
    private var lastTime = CACurrentMediaTime()
    private let textures: TextureCache

    var camera = WindowCamera()
    var dragging = false
    let director = FlightDirector()
    private var fade: Float = 1
    private var debugFrame = 0
    private let gpuStats = GPUStats()

    public init(device: MTLDevice, colorPixelFormat: MTLPixelFormat) throws {
        self.device = device
        queue = device.makeCommandQueue()!
        let library = try device.makeDefaultLibrary(bundle: .module)

        func pipeline(_ v: String, _ f: String, _ format: MTLPixelFormat, blend: (MTLRenderPipelineColorAttachmentDescriptor) -> Void = { _ in }) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: v)
            d.fragmentFunction = library.makeFunction(name: f)
            d.colorAttachments[0].pixelFormat = format
            blend(d.colorAttachments[0])
            return try device.makeRenderPipelineState(descriptor: d)
        }
        let hdr = MTLPixelFormat.rgba16Float
        skyPipeline = try pipeline("fullscreenVertex", "skyFragment", hdr)
        starPipeline = try pipeline("starVertex", "starFragment", hdr) { c in
            c.isBlendingEnabled = true
            c.rgbBlendOperation = .add; c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
            c.alphaBlendOperation = .add; c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
        }
        heroPipeline = try pipeline("fullscreenVertex", "heroFragment", hdr) { c in
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        postPipeline = try pipeline("fullscreenVertex", "postFragment", colorPixelFormat)

        skyCube = try AssetLoader.cube("sky_diffuse.cube", device: device)
        moonAlbedo = try AssetLoader.cube("moon_albedo.cube", device: device)
        moonSlope = try AssetLoader.cube("moon_slope.cube", device: device)
        (starBuffer, starCount) = try AssetLoader.stars(device: device)
        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        dummy2D = device.makeTexture(descriptor: dd)!
        dummy2D.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt8(128), 128, 128, 255], bytesPerRow: 4)
        textures = TextureCache(device: device)
        super.init()
    }

    func update(scene: VoyageScene) {
        let before = director.scene
        director.update(scene: scene)
        if before.phase != scene.phase, scene.phase == .arrived || before.phase == .arrived {
            camera.yaw = 0; camera.pitch = 0
        }
    }

    func ensureTargets(size: CGSize) {
        let w = Int(size.width), h = Int(size.height)
        guard w > 0, h > 0 else { return }
        if let t = hdrTarget, t.width == w, t.height == h { return }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        hdrTarget = device.makeTexture(descriptor: d)
    }

    /// Re-acquisition after coming back: a short exposure dip, like a camera finding the scene again.
    func reacquire() { fade = 0 }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = Float(min(now - lastTime, 0.1))
        lastTime = now
        let arrived = director.scene.phase == .arrived
        camera.step(dt: dt, dragging: dragging, springBack: !arrived)
        fade = min(1, fade + dt / 0.6)

        ensureTargets(size: view.drawableSize)
        guard let hdr = hdrTarget else { return }
        inflight.wait()
        guard let drawable = view.currentDrawable, let cb = queue.makeCommandBuffer() else { inflight.signal(); return }

        let width = Float(hdr.width), height = Float(hdr.height)
        let tanY = tan(camera.verticalFov / 2)
        let tanX = tanY * width / height
        director.horizontalHalfFov = Double(atan(tanX))
        var pose = director.pose(now: Date(), time: now - startTime)
        applyLook(&pose, arrived: arrived)
        debugFrame += 1
        if debugFrame % 90 == 0, ProcessInfo.processInfo.environment["ODY_DEBUG"] != nil {
            let e = director.demoElapsed(now: Date())
            let earth = Ephemeris.position(of: "SOL-EARTH", at: Date()) ?? .zero
            print("ODY phase=\(director.scene.phase) route=\(director.scene.route.count) e=\(Int(e)) dEarthKm=\(Int(simd_length(pose.camAU - earth) * Ephemeris.auKm)) heroes=\(pose.heroes.map(\.key))")
        }

        let f = SIMD3<Float>(pose.forward)
        let r = simd_normalize(simd_cross(f, SIMD3<Float>(pose.up)))
        let u = simd_cross(r, f)
        var fu = FrameUniforms(
            camRight: SIMD4(r, tanX), camUp: SIMD4(u, tanY), camForward: SIMD4(f, 1.0),
            viewport: SIMD4(width, height, Float(now - startTime), 2 * tanY / height),
            sky: SIMD4(RenderTuning.skyGain, RenderTuning.starGain, RenderTuning.starSigmaPx, RenderTuning.grain),
            camPosLy: SIMD4(SIMD3<Float>(pose.camAU / Ephemeris.lyAU), RenderTuning.starFluxClamp))

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = hdr
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        if let enc = cb.makeRenderCommandEncoder(descriptor: pass) {
            enc.label = "HDR scene"
            enc.setFragmentBytes(&fu, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            enc.setVertexBytes(&fu, length: MemoryLayout<FrameUniforms>.stride, index: 0)

            enc.setRenderPipelineState(skyPipeline)
            enc.setFragmentTexture(skyCube, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

            enc.setRenderPipelineState(starPipeline)
            enc.setVertexBuffer(starBuffer, offset: 0, index: 1)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: starCount)

            enc.setRenderPipelineState(heroPipeline)
            for hero in pose.heroes {
                drawHero(hero, pose: pose, right: r, up: u, forward: f, tanX: tanX, tanY: tanY,
                         width: width, height: height, encoder: enc)
            }
            enc.endEncoding()
        }

        let post = MTLRenderPassDescriptor()
        post.colorAttachments[0].texture = drawable.texture
        post.colorAttachments[0].loadAction = .dontCare
        post.colorAttachments[0].storeAction = .store
        if let enc = cb.makeRenderCommandEncoder(descriptor: post) {
            enc.label = "Post"
            enc.setRenderPipelineState(postPipeline)
            enc.setFragmentBytes(&fu, length: MemoryLayout<FrameUniforms>.stride, index: 0)
            var fadeV = SIMD4<Float>(fade * fade * (3 - 2 * fade), 0, 0, 0)
            enc.setFragmentBytes(&fadeV, length: 16, index: 1)
            enc.setFragmentTexture(hdr, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
        }

        cb.present(drawable)
        let sem = inflight, stats = gpuStats
        cb.addCompletedHandler { cb in
            stats.add(cb.gpuEndTime - cb.gpuStartTime)
            sem.signal()
        }
        cb.commit()
    }

    private func applyLook(_ pose: inout FramePose, arrived: Bool) {
        guard camera.yaw != 0 || camera.pitch != 0 else { return }
        let f = pose.forward
        let right = simd_normalize(simd_cross(f, pose.up))
        let up = simd_cross(right, f)
        let q = simd_quatd(angle: Double(camera.yaw), axis: up) * simd_quatd(angle: Double(camera.pitch), axis: right)
        if arrived, let c = director.arrivalCenterAU {
            // orbit the viewpoint around the object at a fixed distance; the light never moves
            let rel = pose.camAU - c
            pose.camAU = c + q.act(rel)
            pose.forward = simd_normalize(c - pose.camAU)
            pose.up = q.act(up)
        } else {
            pose.forward = simd_normalize(q.act(f))
            pose.up = q.act(up)
        }
    }

    private func drawHero(_ h: HeroDraw, pose: FramePose, right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>,
                          tanX: Float, tanY: Float, width: Float, height: Float, encoder enc: MTLRenderCommandEncoder) {
        let relAU = h.centerAU - pose.camAU
        let dist = simd_length(relAU)
        let relR = SIMD3<Float>(relAU / h.radiusAU)
        let dir = SIMD3<Float>(relAU / dist)
        let z = simd_dot(dir, forward)
        let ang = asin(min(1, h.radiusAU / dist))
        let pixAng = 2 * tanY / height
        let rPx = Float(ang) / pixAng
        let resolved = rPx >= 1.2

        let look = h.look
        var extent: Float = 1.15
        if look.ringOuter > 0 { extent = look.ringOuter * 1.05 }
        if look.surface == .star { extent = 9 }
        let angE = Float(min(ang * Double(extent), 1.5))
        var scissor = MTLScissorRect(x: 0, y: 0, width: Int(width), height: Int(height))
        if z > 0.05 && angE < 0.9 {
            // exact angular extent per axis on the image plane
            let tx = atan2(simd_dot(dir, right), z), ty = atan2(simd_dot(dir, up), z)
            func span(_ t: Float, _ tanH: Float) -> (Float, Float) {
                let lo = t - angE, hi = t + angE
                let a: Float = lo <= -1.5 ? -10 : tan(lo) / tanH
                let b: Float = hi >= 1.5 ? 10 : tan(hi) / tanH
                return (a, b)
            }
            let (x0n, x1n) = span(tx, tanX), (y0n, y1n) = span(ty, tanY)
            let minPx: Float = resolved ? 2 : 14
            let px0 = (x0n * 0.5 + 0.5) * width - minPx, px1 = (x1n * 0.5 + 0.5) * width + minPx
            let py0 = (0.5 - y1n * 0.5) * height - minPx, py1 = (0.5 - y0n * 0.5) * height + minPx
            let x0 = max(0, Int(max(px0, -1))), y0 = max(0, Int(max(py0, -1)))
            let x1 = min(Int(width), Int(min(px1, width + 1)) + 1), y1 = min(Int(height), Int(min(py1, height + 1)) + 1)
            guard x1 > x0, y1 > y0 else { return }
            scissor = MTLScissorRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        } else if z <= 0.05 && Float(dist / h.radiusAU) > 3 * extent {
            return
        }
        if !resolved && h.pointEnergy < 0.0004 { return }

        let model: Float
        switch look.surface {
        case .regolith: model = 0
        case .rocky: model = 1
        case .earth: model = 2
        case .gas: model = 3
        case .star: model = 4
        }
        let light = simd_normalize(SIMD3<Float>(h.lightAU - h.centerAU))
        var albedo: MTLTexture = dummy2D
        if resolved, let name = look.albedoMap {
            if let t = textures.texture(name, srgb: true) { albedo = t } else { return }   // still loading
        }
        let night = resolved ? look.nightMap.flatMap { textures.texture($0, srgb: true) } : nil
        let clouds = resolved ? look.cloudMap.flatMap { textures.texture($0, srgb: false) } : nil
        let ring = look.ringMap.flatMap { textures.texture($0, srgb: true) }
        let plain = look.albedoMap == nil && !look.moonCube && look.surface != .star

        var hu = HeroUniforms(
            center: SIMD4(relR, model),
            bodyX: SIMD4(h.rows.0, 0), bodyY: SIMD4(h.rows.1, 0), bodyZ: SIMD4(h.rows.2, 0),
            sunDir: SIMD4(light.x.isFinite ? light : SIMD3(1, 0, 0), h.lightIrradiance),
            atmosphere: look.atmosphere,
            ring: SIMD4(look.ringInner, look.ringOuter, ring != nil ? 1 : 0, look.moonCube ? 1 : 0),
            tint: SIMD4(look.tint * (plain ? SIMD3(repeating: 0.5) : .one), night != nil ? 1 : 0),
            star: SIMD4(look.starColor, RenderTuning.starSurface),
            misc: SIMD4(clouds != nil ? 1 : 0, h.cloudDrift, h.pointEnergy, 0.3))
        enc.setScissorRect(scissor)
        enc.setFragmentBytes(&hu, length: MemoryLayout<HeroUniforms>.stride, index: 1)
        enc.setFragmentTexture(albedo, index: 0)
        enc.setFragmentTexture(night ?? dummy2D, index: 1)
        enc.setFragmentTexture(clouds ?? dummy2D, index: 2)
        enc.setFragmentTexture(ring ?? dummy2D, index: 3)
        enc.setFragmentTexture(moonAlbedo, index: 4)
        enc.setFragmentTexture(moonSlope, index: 5)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.setScissorRect(MTLScissorRect(x: 0, y: 0, width: Int(width), height: Int(height)))
    }

    /// Mean GPU time of the last 120 frames (ms). Simulator numbers are not representative.
    public var gpuMilliseconds: Double { gpuStats.meanMs }
}

/// Lazily loads equirect planet maps (async, mipmapped) and keeps a handful resident.
@MainActor
final class TextureCache {
    private let loader: MTKTextureLoader
    private var cache: [String: MTLTexture] = [:]
    private var loading: Set<String> = []
    private var lastUse: [String: CFTimeInterval] = [:]

    init(device: MTLDevice) { loader = MTKTextureLoader(device: device) }

    func texture(_ name: String, srgb: Bool) -> MTLTexture? {
        lastUse[name] = CACurrentMediaTime()
        if let t = cache[name] { return t }
        guard !loading.contains(name),
              let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Assets/planets") else { return nil }
        loading.insert(name)
        let opts: [MTKTextureLoader.Option: Any] = [.SRGB: srgb, .generateMipmaps: true]
        loader.newTexture(URL: url, options: opts) { [weak self] tex, _ in
            nonisolated(unsafe) let tex = tex
            Task { @MainActor in
                guard let self else { return }
                self.loading.remove(name)
                if let tex { self.cache[name] = tex }
                self.evict()
            }
        }
        return nil
    }

    private func evict() {
        guard cache.count > 7 else { return }
        let now = CACurrentMediaTime()
        for (k, t) in lastUse where now - t > 20 && cache[k] != nil { cache[k] = nil }
    }
}

final class GPUStats: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: (sum: 0.0, n: 0, mean: 0.0))
    private static let log = Logger(subsystem: "com.yulmu.odyssey", category: "gpu")
    func add(_ seconds: Double) {
        let report: Double? = lock.withLock { s in
            s.sum += seconds; s.n += 1
            guard s.n == 120 else { return nil }
            s.mean = s.sum / 120 * 1000; s.sum = 0; s.n = 0
            return s.mean
        }
        if let ms = report { Self.log.info("gpu frame \(ms, format: .fixed(precision: 2)) ms") }
    }
    var meanMs: Double { lock.withLock { $0.mean } }
}
