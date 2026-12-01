import Foundation
import simd
import OdysseyCore

extension WaypointInfo: WaypointLike {}

/// One resolved body to draw this frame.
struct HeroDraw {
    var key: String
    var look: BodyLook
    var centerAU: SIMD3<Double>
    var radiusAU: Double
    var rows: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)
    var lightAU: SIMD3<Double>          // position of the light source
    var lightIrradiance: Float
    var pointEnergy: Float              // integrated brightness when unresolved (already × star gain)
    var cloudDrift: Float
}

struct FramePose {
    var camAU: SIMD3<Double>
    var forward: SIMD3<Double>
    var up: SIMD3<Double>
    var heroes: [HeroDraw]
}

/// Choreographs the window: departure from high Earth orbit, flybys along the course, arrival.
/// Motion is cinematic (log-distance pacing), appearance is physical.
@MainActor
final class FlightDirector {
    struct Station {
        var key: String
        var time: Double
        var bodyAU: SIMD3<Double>
        var radiusAU: Double
        var look: BodyLook
        var info: WaypointInfo?
        var standAU: SIMD3<Double>     // where the camera is at `time`
        var scaleAU: Double            // pacing scale near this station
    }

    private(set) var scene: VoyageScene = .ready
    private var stations: [Station] = []
    private var epoch = Date()
    private let sunVFlux = 4.9e10                    // Sun's flux at 1 AU relative to V = 0
    static let starGain: Double = Double(RenderTuning.starGain)
    var horizontalHalfFov: Double = 0.21

    func update(scene new: VoyageScene) {
        guard new != scene || stations.isEmpty else { return }
        let rebuild = new.route != scene.route || stations.isEmpty
        scene = new
        if rebuild { build() }
    }

    // MARK: building the course
    private func bodyAU(_ w: WaypointInfo) -> SIMD3<Double> {
        if let p = Ephemeris.position(of: w.objectKey, at: epoch) { return p }
        let earth = Ephemeris.position(of: "SOL-EARTH", at: epoch) ?? .zero
        return earth + Ephemeris.unit(raDeg: w.ra, decDeg: w.dec) * w.distanceLy * Ephemeris.lyAU
    }

    private func look(for w: WaypointInfo) -> BodyLook {
        if let l = SolarBodies.looks[w.objectKey] { return l }
        switch w.kind {
        case .star: return Stellar.look(for: w)
        case .spacecraft: return .point(0.003)
        case .dwarf, .moon, .planet: return .point(600)
        default: return Stellar.look(for: w)   // deep-sky objects: their light, unresolved (P8 brings images)
        }
    }

    private func build() {
        epoch = scene.journey?.segments.first?.start ?? Date()
        let earth = Ephemeris.position(of: "SOL-EARTH", at: epoch)!
        let moon = Ephemeris.position(of: "SOL-MOON", at: epoch)!
        let earthLook = SolarBodies.looks["SOL-EARTH"]!
        let rE = earthLook.radiusKm / Ephemeris.auKm
        let up = Ephemeris.eclipticNorth
        let toMoon = simd_normalize(moon - earth)
        var side = simd_normalize(up - toMoon * simd_dot(up, toMoon))
        if !side.x.isFinite { side = SIMD3(0, 0, 1) }
        var list: [Station] = [Station(key: "SOL-EARTH", time: 0, bodyAU: earth, radiusAU: rE, look: earthLook,
                                       info: nil, standAU: earth + side * rE * 1.18, scaleAU: rE * 0.6)]
        let route = scene.route
        for (i, w) in route.enumerated() {
            let lk = look(for: w)
            let r = lk.radiusKm / Ephemeris.auKm
            let pos = bodyAU(w)
            let prev = list.last!.standAU
            var dirIn = simd_normalize(pos - prev)
            if !dirIn.x.isFinite { dirIn = SIMD3(1, 0, 0) }
            let isFinal = i == route.count - 1
            var lateral = simd_normalize(simd_cross(dirIn, up))
            if !lateral.x.isFinite { lateral = SIMD3(1, 0, 0) }
            let ringFactor = lk.ringOuter > 0 ? Double(lk.ringOuter) : 1
            // bodies without imagery stay a point of light: never come close enough to resolve them
            let unresolved = lk.albedoMap == nil && !lk.moonCube && lk.surface != .star
            let pointGuard = r / 0.0003
            let stand: SIMD3<Double>
            if isFinal {
                let d = unresolved ? pointGuard : viewingDistance(radius: r * ringFactor)
                if unresolved || lk.surface == .star || simd_length(pos) < 1e-9 {
                    stand = pos - simd_normalize(dirIn * 0.96 + lateral * 0.28) * d
                } else {
                    // planets: hang in the window at a ~60° phase so the terminator and relief show
                    let toSun = simd_normalize(-pos)
                    var perp = simd_normalize(simd_cross(toSun, up))
                    if simd_dot(perp, -dirIn) < 0 { perp = -perp }
                    let a = 58.0 * Double.pi / 180
                    stand = pos + simd_normalize(toSun * cos(a) + perp * sin(a)) * d
                }
            } else {
                let pass = lk.surface == .star ? 9.0 : 2.6
                let passDistance = unresolved ? pointGuard : r * pass * ringFactor
                stand = pos + lateral * passDistance * (i % 2 == 0 ? 1 : -1)
            }
            var t = w.time
            if isFinal, let target = scene.journey?.targetSeconds { t = max(t, Double(target)) }
            list.append(Station(key: w.objectKey, time: t, bodyAU: pos, radiusAU: r, look: lk, info: w,
                                standAU: stand, scaleAU: unresolved ? pointGuard : max(r * ringFactor * 2.5, 1e-7)))
        }
        stations = list
    }

    private func viewingDistance(radius: Double) -> Double {
        // body spans ~72 % of the window width
        radius / sin(horizontalHalfFov * 0.72)
    }

    // MARK: per frame
    func demoElapsed(now: Date) -> Double {
        guard let j = scene.journey else { return 0 }
        let target = Double(j.targetSeconds)
        #if DEBUG
        if let scrub = ProcessInfo.processInfo.environment["ODY_SCRUB"].flatMap(Double.init) { return min(scrub, target) }
        #endif
        guard let since = j.runningSince else { return min(j.accumulatedSeconds, target) }
        return min(target, j.accumulatedSeconds + max(0, now.timeIntervalSince(since)) * scene.timeScale)
    }

    func pose(now: Date, time: Double) -> FramePose {
        if stations.isEmpty { build() }
        let up = Ephemeris.eclipticNorth
        var cam: SIMD3<Double>
        var forward: SIMD3<Double>
        var arrived = false

        switch scene.phase {
        case .ready:
            (cam, forward) = departurePose(drift: time)
        case .arrived:
            let s = stations.last!
            cam = s.standAU
            forward = simd_normalize(s.bodyAU - cam)
            arrived = true
        case .running, .paused:
            let e = demoElapsed(now: now)
            (cam, forward) = flightPose(elapsed: e)
            if let last = stations.last, e >= last.time - 0.001, stations.count > 1 { arrived = true }
        }
        _ = arrived
        return FramePose(camAU: cam, forward: forward, up: up, heroes: heroes(cam: cam, now: now))
    }

    /// The arrival centre for orbit drags.
    var arrivalCenterAU: SIMD3<Double>? { stations.count > 1 ? stations.last!.bodyAU : nil }

    private func departurePose(drift: Double) -> (SIMD3<Double>, SIMD3<Double>) {
        let s0 = stations[0]
        let next = stations.count > 1 ? stations[1].bodyAU : (Ephemeris.position(of: "SOL-MOON", at: epoch) ?? s0.bodyAU)
        let down = simd_normalize(s0.bodyAU - s0.standAU)
        var fwd = simd_normalize(next - s0.standAU)
        fwd = simd_normalize(fwd - down * simd_dot(fwd, down))      // level with the horizon
        let pitch = 0.40                                            // look down toward the limb
        fwd = simd_normalize(fwd * cos(pitch) + down * sin(pitch))
        // imperceptible orbital drift
        let q = simd_quatd(angle: drift * 0.0012, axis: down)
        return (s0.standAU, q.act(fwd))
    }

    private func flightPose(elapsed e: Double) -> (SIMD3<Double>, SIMD3<Double>) {
        guard stations.count > 1 else { return departurePose(drift: 0) }
        var i = 1
        while i < stations.count - 1 && e > stations[i].time { i += 1 }
        let a = stations[i - 1], b = stations[i]
        let span = max(b.time - a.time, 1)
        var f = min(max((e - a.time) / span, 0), 1)
        let first = i == 1, final = i == stations.count - 1
        if first && final { f = f * f * (3 - 2 * f) }
        else if first { f = 0.15 * f * f + 0.85 * f }              // gentle departure
        else if final { f = 1 - pow(1 - f, 3) }                   // settle into the arrival
        let cam = pathPoint(a.standAU, b.standAU, ra: a.scaleAU, rb: b.scaleAU, f: f)

        // look: at the body ahead; around each station turn from the passing body to the next
        func dir(_ p: SIMD3<Double>) -> SIMD3<Double> { simd_normalize(p - cam) }
        var fwd = dir(b.bodyAU)
        if first {
            let (_, depFwd) = departurePose(drift: 0)
            let w = smooth(0, 0.35, (e - a.time) / span)
            fwd = slerp(depFwd, fwd, w)
        } else {
            let window = min(span, a.time - stations[i - 2].time) * 0.18
            let w = smooth(-window, window, e - a.time)
            fwd = slerp(dir(a.bodyAU), fwd, 0.5 + 0.5 * w)
        }
        if !final {
            let next = stations[i + 1]
            let window = min(span, next.time - b.time) * 0.18
            let w = smooth(-window, window, e - b.time)
            fwd = slerp(fwd, dir(next.bodyAU), 0.5 * w)
        }
        return (cam, fwd)
    }

    private func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / max(b - a, 1e-9), 0), 1); return t * t * (3 - 2 * t)
    }

    private func slerp(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> {
        let d = min(max(simd_dot(a, b), -1), 1)
        let th = acos(d)
        if th < 1e-6 { return b }
        let s = sin(th)
        return simd_normalize(a * (sin((1 - t) * th) / s) + b * (sin(t * th) / s))
    }

    /// Log-distance pacing: equal time per factor of distance from either end.
    private func pathPoint(_ a: SIMD3<Double>, _ b: SIMD3<Double>, ra: Double, rb: Double, f: Double) -> SIMD3<Double> {
        let d = b - a
        let L = simd_length(d)
        guard L > 0 else { return a }
        let ra = min(ra, L * 0.25), rb = min(rb, L * 0.25)
        func u(_ p: Double) -> Double { log(1 + p / ra) - log(1 + (L - p) / rb) }
        let u0 = u(0), u1 = u(L)
        let target = u0 + f * (u1 - u0)
        var lo = 0.0, hi = L
        for _ in 0..<60 {
            let mid = (lo + hi) / 2
            if u(mid) < target { lo = mid } else { hi = mid }
        }
        return a + d / L * ((lo + hi) / 2)
    }

    // MARK: heroes
    private func heroes(cam: SIMD3<Double>, now: Date) -> [HeroDraw] {
        var keys = Set<String>()
        var out: [HeroDraw] = []
        func add(key: String, pos: SIMD3<Double>, look: BodyLook, info: WaypointInfo?) {
            guard keys.insert(key).inserted else { return }
            let r = look.radiusKm / Ephemeris.auKm
            let dist = simd_length(pos - cam)
            guard dist > r * 1.001 else { return }
            var energy: Double
            if look.surface == .star {
                if key == "SOL-SUN" { energy = sunVFlux / (dist * dist) }
                else if let w = info, let v = w.vmag {
                    let dEarth = w.distanceLy * Ephemeris.lyAU
                    energy = pow(10, -0.4 * v) * pow(dEarth / dist, 2)
                } else { energy = 1e-3 }
            } else {
                let rs = max(simd_length(pos), 1e-6)
                let phase = 0.5 * (1 + simd_dot(simd_normalize(-pos), simd_normalize(cam - pos)))
                energy = sunVFlux / (rs * rs) * 0.3 * pow(r / dist, 2) * phase
            }
            energy = min(energy * Self.starGain, Double(RenderTuning.starFluxClamp) * 4)
            let rows = bodyRows(look, now: now)
            let lightAU: SIMD3<Double> = look.surface == .star ? pos : .zero
            let rs = max(simd_length(pos), 1e-9)
            let irr = look.surface == .star ? 1 : Float(RenderTuning.sunIrradiance)
                * Float(min(1.0, pow(1.0 / rs, 0.35)))   // outer planets darker, but not by 1/r² (camera adapts)
            out.append(HeroDraw(key: key, look: look, centerAU: pos, radiusAU: r, rows: rows, lightAU: lightAU,
                                lightIrradiance: irr, pointEnergy: Float(energy),
                                cloudDrift: Float(now.timeIntervalSince1970.truncatingRemainder(dividingBy: 864_000) / 864_000 * 2 * .pi)))
        }
        add(key: "SOL-SUN", pos: .zero, look: SolarBodies.looks["SOL-SUN"]!, info: nil)
        if let e = Ephemeris.position(of: "SOL-EARTH", at: epoch) { add(key: "SOL-EARTH", pos: e, look: SolarBodies.looks["SOL-EARTH"]!, info: nil) }
        if let m = Ephemeris.position(of: "SOL-MOON", at: epoch) { add(key: "SOL-MOON", pos: m, look: SolarBodies.looks["SOL-MOON"]!, info: nil) }
        for s in stations.dropFirst() {
            add(key: s.key, pos: s.bodyAU, look: s.look, info: s.info)
        }
        // far to near
        return out.sorted { simd_length($0.centerAU - cam) > simd_length($1.centerAU - cam) }
    }

    private func bodyRows(_ look: BodyLook, now: Date) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
        let z = Ephemeris.unit(raDeg: look.poleRA, decDeg: look.poleDec)
        var x = simd_cross(SIMD3<Double>(0, 0, 1), z)
        if simd_length(x) < 1e-6 { x = SIMD3(1, 0, 0) }
        x = simd_normalize(x)
        let y0 = simd_cross(z, x)
        let hours = now.timeIntervalSince1970 / 3600
        let w = look.rotationHours == 0 ? 0 : (hours / look.rotationHours).truncatingRemainder(dividingBy: 1) * 2 * .pi
        let bx = x * cos(w) + y0 * sin(w)
        let by = simd_cross(z, bx)
        return (SIMD3<Float>(bx), SIMD3<Float>(by), SIMD3<Float>(z))
    }
}
