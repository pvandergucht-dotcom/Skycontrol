import Foundation
import SkyCore

/// Everything the instrument strip and the map need after one navigation update.
/// Directions are degrees true unless the name says magnetic; distances NM; times seconds.
public struct NavSnapshot: Hashable, Sendable {
    public var timestamp: Date
    public var position: Coordinate
    /// GPS altitude, ft AMSL.
    public var altitudeFt: Double?
    /// Smoothed ground speed, kt.
    public var groundSpeedKt: Double?
    /// Smoothed track over ground.
    public var trackTrue: Double?
    public var trackMagnetic: Double?
    /// Reported (smoothed) or estimated vertical speed, ft/min.
    public var verticalSpeedFpm: Double?
    /// Magnetic variation at the position (east positive).
    public var magneticVariation: Double
    public var mode: NavEngine.Mode

    /// Index of the active route leg (nil for direct-to and without a route).
    public var activeLegIndex: Int?
    /// Start of the active (possibly virtual direct-to) leg — draw the course line from here.
    public var activeLegStart: Coordinate?
    public var nextWaypoint: RouteWaypoint?
    /// Index of `nextWaypoint` in the route (nil when off-route).
    public var nextWaypointIndex: Int?
    /// Desired track of the active leg at the abeam point.
    public var desiredTrackTrue: Double?
    public var desiredTrackMagnetic: Double?
    public var bearingToNextTrue: Double?
    public var bearingToNextMagnetic: Double?
    public var distanceToNextNM: Double?
    public var eteToNextSeconds: TimeInterval?
    public var etaAtNext: Date?
    /// The route's last waypoint (or the direct-to target when off-route).
    public var destination: RouteWaypoint?
    /// Distance to the next waypoint plus the remaining route legs (what is left to fly).
    public var distanceToDestinationNM: Double?
    /// Straight-line (great-circle) distance from the aircraft to the destination.
    public var directDistanceToDestinationNM: Double?
    /// Direct bearing from the aircraft to the destination (nil when overhead).
    public var bearingToDestinationTrue: Double?
    public var bearingToDestinationMagnetic: Double?
    public var eteToDestinationSeconds: TimeInterval?
    public var etaAtDestination: Date?
    /// Cross-track error: positive when the aircraft is RIGHT of the course (steer left).
    public var crossTrackErrorNM: Double?
    /// Track − desired track, in (−180, 180]: positive when tracking right of the course.
    public var trackAngleErrorDegrees: Double?
    /// Track to fly (no wind correction) to regain and follow the course.
    public var steerToTrue: Double?
    public var steerToMagnetic: Double?
    /// Where the current intercept meets the leg (rejoin by intercept only).
    public var interceptPoint: Coordinate?
    /// Distance flown along the active leg (negative when behind its start).
    public var alongTrackDistanceNM: Double?
    public var legDistanceNM: Double?
    /// 0…1 progress along the active leg.
    public var legProgress: Double?

    /// Estimated fuel on board (litres).
    public var fuelRemainingL: Double?
    /// Time until the tanks are dry at the configured burn rate.
    public var enduranceSeconds: TimeInterval?
    /// Time until only the final reserve is left.
    public var enduranceToReserveSeconds: TimeInterval?
    /// Estimated fuel on arrival at the destination (negative = shortfall).
    public var fuelAtDestinationL: Double?
    public var airborneSeconds: TimeInterval

    /// True once the destination has been reached.
    public var isArrived: Bool
    /// Events of the update that produced this snapshot.
    public var events: [NavEngine.Event]

    public init(timestamp: Date, position: Coordinate, altitudeFt: Double? = nil, groundSpeedKt: Double? = nil,
                trackTrue: Double? = nil, verticalSpeedFpm: Double? = nil, magneticVariation: Double = 0,
                mode: NavEngine.Mode = .none, airborneSeconds: TimeInterval = 0, isArrived: Bool = false,
                events: [NavEngine.Event] = []) {
        self.timestamp = timestamp
        self.position = position
        self.altitudeFt = altitudeFt
        self.groundSpeedKt = groundSpeedKt
        self.trackTrue = trackTrue
        self.verticalSpeedFpm = verticalSpeedFpm
        self.magneticVariation = magneticVariation
        self.mode = mode
        self.airborneSeconds = airborneSeconds
        self.isArrived = isArrived
        self.events = events
    }

    /// The smoothed state for the alert, glide, nearest and radio engines.
    public var aircraftState: NavAircraftState {
        NavAircraftState(timestamp: timestamp, position: position, altitudeFt: altitudeFt, groundSpeedKt: groundSpeedKt,
                         trackTrue: trackTrue, verticalSpeedFpm: verticalSpeedFpm)
    }

    /// "L" / "R" side of the course, nil when on course (< 0.005 NM) or unknown.
    public var crossTrackSide: String? {
        guard let x = crossTrackErrorNM, abs(x) >= 0.005 else { return nil }
        return x > 0 ? "R" : "L"
    }

    /// Point reached after `minutes` on the current track at the current ground speed
    /// (for the track-vector line), nil when not moving.
    public func trackVectorEnd(minutes: Double) -> Coordinate? {
        guard let gs = groundSpeedKt, let trk = trackTrue, gs > 0, minutes.isFinite, minutes > 0 else { return nil }
        return Geodesy.destination(from: position, bearing: trk, distanceNM: gs * minutes / 60)
    }

    // MARK: Instrument strip

    /// One formatted value for a box of the instrument strip.
    public func instrumentReading(_ kind: NavInstrumentKind, formatter: UnitFormatter = .init(),
                                  magnetic: Bool = true) -> NavInstrumentReading {
        let dash = "---"
        func direction(_ t: Double?, _ m: Double?) -> String {
            guard let v = magnetic ? m : t else { return dash }
            return formatter.heading(v) + (magnetic ? "M" : "T")
        }
        let value: String
        switch kind {
        case .groundSpeed: value = groundSpeedKt.map { formatter.speed(kt: $0) } ?? dash
        case .track: value = direction(trackTrue, trackMagnetic)
        case .altitude: value = altitudeFt.map { formatter.altitude(ft: $0) } ?? dash
        case .verticalSpeed:
            value = verticalSpeedFpm.map { v in
                let text = formatter.verticalSpeed(fpm: v)
                return v > 0.5 ? "+" + text : text
            } ?? dash
        case .nextWaypoint: value = nextWaypoint?.label ?? dash
        case .desiredTrack: value = direction(desiredTrackTrue, desiredTrackMagnetic)
        case .bearing: value = direction(bearingToNextTrue, bearingToNextMagnetic)
        case .distance: value = distanceToNextNM.map { formatter.distance(nm: $0) } ?? dash
        case .ete: value = eteToNextSeconds.map(NavText.ete) ?? dash
        case .eta: value = etaAtNext.map(NavText.eta) ?? dash
        case .crossTrack:
            value = crossTrackErrorNM.map { x in
                let text = formatter.distance(nm: abs(x), decimals: abs(x) < 10 ? 2 : 0)
                return crossTrackSide.map { "\(text) \($0)" } ?? text
            } ?? dash
        case .steerTo: value = direction(steerToTrue, steerToMagnetic)
        case .fuel: value = fuelRemainingL.map { formatter.fuel(liters: $0) } ?? dash
        case .endurance: value = enduranceSeconds.map(NavText.ete) ?? dash
        case .bearingToDestination: value = direction(bearingToDestinationTrue, bearingToDestinationMagnetic)
        case .distanceToDestination: value = distanceToDestinationNM.map { formatter.distance(nm: $0) } ?? dash
        case .eteToDestination: value = eteToDestinationSeconds.map(NavText.ete) ?? dash
        case .etaAtDestination: value = etaAtDestination.map(NavText.eta) ?? dash
        }
        return NavInstrumentReading(kind: kind, title: kind.shortTitle, value: value)
    }

    /// Formatted values for several instrument boxes, in the given order.
    public func instrumentReadings(_ kinds: [NavInstrumentKind] = NavInstrumentKind.defaultStrip,
                                   formatter: UnitFormatter = .init(), magnetic: Bool = true) -> [NavInstrumentReading] {
        kinds.map { instrumentReading($0, formatter: formatter, magnetic: magnetic) }
    }
}

/// The values the instrument strip can show.
public enum NavInstrumentKind: String, Codable, CaseIterable, Sendable {
    case groundSpeed, track, altitude, verticalSpeed, nextWaypoint, desiredTrack, bearing, distance, ete, eta
    case crossTrack, steerTo, fuel, endurance, bearingToDestination, distanceToDestination, eteToDestination, etaAtDestination

    /// "GS", "TRK", "DTK" …
    public var shortTitle: String {
        switch self {
        case .groundSpeed: "GS"
        case .track: "TRK"
        case .altitude: "ALT"
        case .verticalSpeed: "VS"
        case .nextWaypoint: "NEXT"
        case .desiredTrack: "DTK"
        case .bearing: "BRG"
        case .distance: "DIST"
        case .ete: "ETE"
        case .eta: "ETA"
        case .crossTrack: "XTK"
        case .steerTo: "STEER"
        case .fuel: "FUEL"
        case .endurance: "ENDUR"
        case .bearingToDestination: "BRG DEST"
        case .distanceToDestination: "DEST"
        case .eteToDestination: "ETE DEST"
        case .etaAtDestination: "ETA DEST"
        }
    }

    /// The classic SkyDemon-style strip.
    public static let defaultStrip: [NavInstrumentKind] = [.groundSpeed, .track, .altitude, .verticalSpeed, .nextWaypoint,
                                                           .desiredTrack, .bearing, .distance, .ete, .eta, .crossTrack, .fuel]
}

/// A formatted instrument value: title ("GS") and value ("105 kt").
public struct NavInstrumentReading: Identifiable, Hashable, Sendable {
    public var kind: NavInstrumentKind
    public var title: String
    public var value: String
    public var id: NavInstrumentKind { kind }

    public init(kind: NavInstrumentKind, title: String, value: String) {
        self.kind = kind
        self.title = title
        self.value = value
    }
}
