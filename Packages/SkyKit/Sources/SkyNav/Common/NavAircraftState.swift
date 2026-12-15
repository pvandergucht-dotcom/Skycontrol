import Foundation
import SkyCore

/// The aircraft's kinematic state as consumed by the SkyNav engines (alerts,
/// glide range, nearest aerodromes, radio advisor).
///
/// Build it from a raw `PositionFix` with `init(fix:)`, or — preferably in
/// flight — from the smoothed values of the navigation engine via
/// `NavSnapshot.aircraftState`. Non-finite values are treated as unknown (nil).
public struct NavAircraftState: Hashable, Sendable {
    /// Time of the observation.
    public var timestamp: Date
    public var position: Coordinate
    /// Altitude in feet AMSL (GPS or baro-corrected). nil when unknown.
    public var altitudeFt: Double?
    /// Ground speed in knots. nil when unknown.
    public var groundSpeedKt: Double?
    /// Track over ground, degrees true. nil when unknown.
    public var trackTrue: Double?
    /// Vertical speed in ft/min (climb positive). nil when unknown.
    public var verticalSpeedFpm: Double?

    public init(timestamp: Date = Date(), position: Coordinate, altitudeFt: Double? = nil, groundSpeedKt: Double? = nil,
                trackTrue: Double? = nil, verticalSpeedFpm: Double? = nil) {
        self.timestamp = timestamp
        self.position = position
        self.altitudeFt = NavMath.finite(altitudeFt)
        self.groundSpeedKt = NavMath.finite(groundSpeedKt).map { max(0, $0) }
        self.trackTrue = NavMath.finite(trackTrue).map(Geodesy.normalize)
        self.verticalSpeedFpm = NavMath.finite(verticalSpeedFpm)
    }

    /// The raw values of a GPS fix (no smoothing, no derived speed/track).
    public init(fix: PositionFix) {
        self.init(timestamp: fix.timestamp, position: fix.coordinate, altitudeFt: fix.altitudeFt,
                  groundSpeedKt: fix.groundSpeedKt, trackTrue: fix.trackTrue, verticalSpeedFpm: fix.verticalSpeedFpm)
    }

    /// True when ground speed and track are known and the ground speed is at least `minimumKt`.
    public func isMoving(minimumKt: Double = 5) -> Bool {
        guard let gs = groundSpeedKt, trackTrue != nil else { return false }
        return gs >= minimumKt
    }
}

/// Severity shared by the airspace and obstacle/terrain alerts.
public enum NavAlertLevel: Int, Codable, CaseIterable, Comparable, Sendable {
    /// Information only (e.g. inside an RMZ, airspace that needs no clearance).
    case advisory = 0
    /// Attention needed soon.
    case caution = 1
    /// Immediate action needed.
    case warning = 2

    public static func < (lhs: NavAlertLevel, rhs: NavAlertLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    /// "Advisory" / "Caution" / "Warning".
    public var title: String {
        switch self {
        case .advisory: "Advisory"
        case .caution: "Caution"
        case .warning: "Warning"
        }
    }
}
