import Foundation
import simd

/// Physical and visual description of a resolved body (planet, moon or star) seen out of the window.
struct BodyLook: Sendable {
    enum Surface: Sendable { case regolith, rocky, earth, gas, star }
    var radiusKm: Double
    var surface: Surface
    var albedoMap: String?          // equirect texture in Assets/planets (nil + moonCube → cube maps)
    var moonCube = false
    var nightMap: String?
    var cloudMap: String?
    var ringMap: String?
    var ringInner: Float = 0        // planet radii
    var ringOuter: Float = 0
    var poleRA: Double = 0          // IAU north pole (deg, J2000)
    var poleDec: Double = 90
    var rotationHours: Double = 24
    var atmosphere: SIMD4<Float> = .zero   // rgb scattering colour × strength, w: scale height (radii)
    var tint: SIMD3<Float> = .one
    var starColor: SIMD3<Float> = .one     // for .star: linear rgb (luminance 1)
    var starTeff: Double = 5772

    /// Default visible radius when the object has no map: a point of light.
    static func point(_ km: Double) -> BodyLook { BodyLook(radiusKm: km, surface: .rocky) }
}

enum SolarBodies {
    static let sunRadiusKm = 695_700.0

    static let looks: [String: BodyLook] = [
        "SOL-SUN": BodyLook(radiusKm: sunRadiusKm, surface: .star, poleRA: 286.13, poleDec: 63.87, rotationHours: 609.12,
                            starColor: Stellar.blackbody(5772), starTeff: 5772),
        "SOL-MOON": BodyLook(radiusKm: 1737.4, surface: .regolith, moonCube: true,
                             poleRA: 269.99, poleDec: 66.54, rotationHours: 655.72),
        "SOL-MERCURY": BodyLook(radiusKm: 2439.7, surface: .regolith, albedoMap: "mercury.jpg",
                                poleRA: 281.01, poleDec: 61.42, rotationHours: 1407.6),
        "SOL-VENUS": BodyLook(radiusKm: 6051.8, surface: .gas, albedoMap: "venus.jpg",
                              poleRA: 272.76, poleDec: 67.16, rotationHours: -96,  // cloud super-rotation (~4 days)
                              atmosphere: SIMD4(1.0, 0.86, 0.62, 0.010) * SIMD4(0.28, 0.28, 0.28, 1)),
        "SOL-EARTH": BodyLook(radiusKm: 6371.0, surface: .earth, albedoMap: "earth_day.jpg", nightMap: "earth_night.jpg",
                              cloudMap: "earth_clouds.jpg", poleRA: 0, poleDec: 90, rotationHours: 23.934,
                              atmosphere: SIMD4(0.20, 0.45, 1.0, 0.011)),
        "SOL-MARS": BodyLook(radiusKm: 3389.5, surface: .rocky, albedoMap: "mars.jpg",
                             poleRA: 317.68, poleDec: 52.89, rotationHours: 24.623,
                             atmosphere: SIMD4(0.9, 0.62, 0.42, 0.012) * SIMD4(0.35, 0.35, 0.35, 1)),
        "SOL-JUPITER": BodyLook(radiusKm: 69_911, surface: .gas, albedoMap: "jupiter.jpg",
                                poleRA: 268.06, poleDec: 64.50, rotationHours: 9.925,
                                atmosphere: SIMD4(0.55, 0.5, 0.42, 0.01) * SIMD4(0.3, 0.3, 0.3, 1)),
        "SOL-SATURN": BodyLook(radiusKm: 58_232, surface: .gas, albedoMap: "saturn.jpg", ringMap: "saturn_ring.png",
                               ringInner: 1.239, ringOuter: 2.270,
                               poleRA: 40.59, poleDec: 83.54, rotationHours: 10.656,
                               atmosphere: SIMD4(0.6, 0.55, 0.4, 0.01) * SIMD4(0.3, 0.3, 0.3, 1)),
        "SOL-URANUS": BodyLook(radiusKm: 25_362, surface: .gas, albedoMap: "uranus.jpg",
                               poleRA: 257.31, poleDec: -15.18, rotationHours: -17.24,
                               atmosphere: SIMD4(0.45, 0.75, 0.85, 0.008) * SIMD4(0.35, 0.35, 0.35, 1)),
        "SOL-NEPTUNE": BodyLook(radiusKm: 24_622, surface: .gas, albedoMap: "neptune.jpg",
                                poleRA: 299.36, poleDec: 43.46, rotationHours: 16.11,
                                atmosphere: SIMD4(0.3, 0.5, 1.0, 0.008) * SIMD4(0.35, 0.35, 0.35, 1)),
        "SOL-PLUTO": BodyLook(radiusKm: 1188.3, surface: .regolith, albedoMap: "pluto.jpg",
                              poleRA: 132.99, poleDec: -6.16, rotationHours: -153.29,
                              atmosphere: SIMD4(0.3, 0.5, 1.0, 0.03) * SIMD4(0.15, 0.15, 0.15, 1)),
    ]
}

enum Stellar {
    /// Linear sRGB of a blackbody, luminance-normalised (CIE fit, matches bake.py).
    static func blackbody(_ t: Double) -> SIMD3<Float> {
        var X = 0.0, Y = 0.0, Z = 0.0
        var lam = 380.0
        while lam <= 780 {
            let l = lam * 1e-9
            let p = 1 / (pow(l, 5) * (exp(1.4388e-2 / (l * t)) - 1))
            func g(_ x: Double, _ mu: Double, _ s1: Double, _ s2: Double) -> Double {
                let s = x < mu ? s1 : s2; return exp(-0.5 * pow((x - mu) / s, 2))
            }
            let xb = 1.056 * g(lam, 599.8, 37.9, 31.0) + 0.362 * g(lam, 442.0, 16.0, 26.7) - 0.065 * g(lam, 501.1, 20.4, 26.2)
            let yb = 0.821 * g(lam, 568.8, 46.9, 40.5) + 0.286 * g(lam, 530.9, 16.3, 31.1)
            let zb = 1.217 * g(lam, 437.0, 11.8, 36.0) + 0.681 * g(lam, 459.0, 26.0, 13.8)
            X += p * xb; Y += p * yb; Z += p * zb
            lam += 5
        }
        var r = 3.2406 * X - 1.5372 * Y - 0.4986 * Z
        var g = -0.9689 * X + 1.8758 * Y + 0.0415 * Z
        var b = 0.0557 * X - 0.2040 * Y + 1.0570 * Z
        r = max(r, 0); g = max(g, 0); b = max(b, 0)
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return SIMD3(Float(r / lum), Float(g / lum), Float(b / lum))
    }

    static func teff(bv: Double) -> Double {
        let b = min(max(bv, -0.4), 2.0)
        return 4600 * (1 / (0.92 * b + 1.7) + 1 / (0.92 * b + 0.62))
    }

    /// Radius in solar radii from apparent magnitude, distance and temperature (Stefan–Boltzmann, rough BC).
    static func radiusRsun(vmag: Double, distanceLy: Double, teff: Double) -> Double {
        let absMag = vmag - 5 * log10(max(distanceLy, 0.01) / 32.6156)
        let bc = -8.499 * pow(log10(teff) - 4, 4) + 13.421 * pow(log10(teff) - 4, 3)
            - 8.131 * pow(log10(teff) - 4, 2) - 3.901 * (log10(teff) - 4) - 0.438  // Flower/Torres BC_V fit
        let lum = pow(10, (4.74 - (absMag + bc)) / 2.5)
        return min(max(sqrt(lum) / pow(teff / 5772, 2), 0.08), 1500)
    }

    static func look(for w: WaypointLike) -> BodyLook {
        let t = teff(bv: w.bv ?? 0.65)
        let r = w.radiusRsun ?? radiusRsun(vmag: w.vmag ?? 5, distanceLy: w.distanceLy, teff: t)
        return BodyLook(radiusKm: r * SolarBodies.sunRadiusKm, surface: .star, rotationHours: 600,
                        starColor: blackbody(t), starTeff: t)
    }
}

protocol WaypointLike {
    var bv: Double? { get }
    var vmag: Double? { get }
    var radiusRsun: Double? { get }
    var distanceLy: Double { get }
}
