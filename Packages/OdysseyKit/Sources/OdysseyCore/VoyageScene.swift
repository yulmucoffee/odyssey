import Foundation

/// Mirrors `object.kind` in celestial.sqlite (tools/celestial-pipeline catalog.Kind). Never renumber.
public enum ObjectKind: Int, Sendable, Hashable, Codable {
    case planet = 0, moon, dwarf, spacecraft, star, openCluster, globularCluster, emissionNebula,
         reflectionNebula, planetaryNebula, snr, galaxy, quasar, blackHole, darkNebula
}

/// One waypoint on a course, resolved for display and rendering.
public struct WaypointInfo: Sendable, Hashable, Codable {
    public var ordinal: Int              // WaypointSchedule ordinal (0…8 tour, 8+k grid)
    public var time: TimeInterval        // seconds from launch
    public var objectKey: String         // canonical designation, e.g. "SOL-MOON", "HIP 70890"
    public var name: String?             // proper name if famous (display language)
    public var kind: ObjectKind
    public var ra: Double                // degrees, J2000
    public var dec: Double               // degrees, J2000
    public var distanceLy: Double        // from Earth (tour bodies: geocentric at the route date)
    public var vmag: Double?
    public var bv: Double?
    public var radiusRsun: Double?

    public init(ordinal: Int, time: TimeInterval, objectKey: String, name: String?, kind: ObjectKind,
                ra: Double, dec: Double, distanceLy: Double, vmag: Double? = nil, bv: Double? = nil,
                radiusRsun: Double? = nil) {
        self.ordinal = ordinal; self.time = time; self.objectKey = objectKey; self.name = name; self.kind = kind
        self.ra = ra; self.dec = dec; self.distanceLy = distanceLy; self.vmag = vmag; self.bv = bv
        self.radiusRsun = radiusRsun
    }

    public var displayName: String { name ?? objectKey }
}

/// Everything the window renderer needs to know, handed over by the UI layer.
/// The renderer derives elapsed time per frame from `journey` (pure timestamp math).
public struct VoyageScene: Sendable, Equatable {
    public enum Phase: Sendable, Equatable { case ready, running, paused, arrived }

    public var phase: Phase
    public var journey: JourneyState?
    public var courseKey: String
    /// Waypoints from launch up to and including the destination, in order.
    public var route: [WaypointInfo]
    /// Demo acceleration (1 = real time). Elapsed shown to the renderer = real elapsed × timeScale.
    public var timeScale: Double

    public init(phase: Phase, journey: JourneyState?, courseKey: String, route: [WaypointInfo], timeScale: Double = 1) {
        self.phase = phase; self.journey = journey; self.courseKey = courseKey; self.route = route
        self.timeScale = timeScale
    }

    /// Idle: high Earth orbit, nothing scheduled.
    public static let ready = VoyageScene(phase: .ready, journey: nil, courseKey: "centaurus", route: [])
}
