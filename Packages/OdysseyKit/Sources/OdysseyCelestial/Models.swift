import Foundation
import OdysseyCore

/// `object.dist_src` (mirrors `DistSrc` in catalog.py; never renumber).
public enum DistanceSource: Int, CaseIterable, Codable, Sendable {
    case curated = 0
    case hipparcos = 1
    case gaiaBailerJones = 2
    case openNGCParallax = 3
    /// Solar-system body: `distanceLy` is a mean heliocentric distance.
    case ephemeris = 4
    case gaiaDR3 = 5
    case gaiaDR2 = 6
}

/// One row of `object`. `key` is the canonical designation used as `objectKey` in the logbook.
public struct CelestialObject: Hashable, Sendable, Identifiable {
    public var id: Int64
    public var key: String
    /// Unknown future kinds decode as nil rather than failing the row.
    public var kind: ObjectKind?
    public var kindRaw: Int
    public var nameKey: String?
    /// J2000 right ascension and declination, degrees.
    public var ra: Double?
    public var dec: Double?
    public var distanceLy: Double?
    public var distanceSource: DistanceSource?
    public var distanceErrorLy: Double?
    public var vmag: Double?
    public var bv: Double?
    public var teff: Double?
    public var radiusSun: Double?
    public var majorArcmin: Double?
    public var minorArcmin: Double?
    public var positionAngleDeg: Double?
    public var hubbleType: String?
    /// Interest tier 0…3.
    public var famous: Int
    public var asset: String?
}

/// One row of `course`.
public struct Course: Hashable, Sendable, Identifiable {
    public var id: Int64
    public var key: String
    /// Last grid slot built for this course (the DB may cover less than 10,000 h).
    public var maxSlot: Int
    public var sort: Int

    /// Last waypoint ordinal available on this course.
    public var maxOrdinal: Int {
        min(WaypointSchedule.ordinal(ofSlot: maxSlot), WaypointSchedule.lastOrdinal)
    }

    /// Longest target (seconds) whose destination this course can resolve.
    public var coverageSeconds: TimeInterval { WaypointSchedule.time(ofOrdinal: maxOrdinal) }

    public func contains(ordinal: Int) -> Bool { (WaypointSchedule.firstOrdinal ... maxOrdinal).contains(ordinal) }
}

/// A waypoint of one course, resolved to its object.
///
/// Ordinals follow `WaypointSchedule`: 0…8 are the shared solar tour (Moon…Pluto), `8 + k` is grid slot `k`.
public struct Waypoint: Hashable, Sendable {
    public var courseKey: String
    public var ordinal: Int
    public var object: CelestialObject
    /// Odometer along the course path, light-years. Nil on tour waypoints before Pluto.
    public var odometerLy: Double?
    /// Flyby offset from the path (renderer geometry). Zero on the tour.
    public var offsetX: Double
    public var offsetY: Double

    /// Planned time of this waypoint, seconds after departure.
    public var time: TimeInterval { WaypointSchedule.time(ofOrdinal: ordinal) }
    public var gridSlot: Int? { WaypointSchedule.gridSlot(ofOrdinal: ordinal) }
    public var solarBody: SolarBody? { WaypointSchedule.solarBody(ofOrdinal: ordinal) }
}

/// Outcome of Abort & Dock (PLAN §5.6).
public enum DockResult: Hashable, Sendable {
    /// Elapsed under 2.5 min: no naming (D4).
    case returnedToEarth
    case waypoint(Waypoint)
}

/// A knot of the smoothed odometer `s(t)` published for the renderer.
public struct OdometerKnot: Hashable, Sendable {
    public var seconds: TimeInterval
    public var odometerLy: Double
}

public enum CelestialStoreError: Error, Equatable, Sendable {
    case unsupportedSchema(found: String?, supported: Int)
}
