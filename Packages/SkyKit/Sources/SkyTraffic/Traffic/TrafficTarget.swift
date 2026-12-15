import Foundation
import SkyCore

/// Where a traffic target was received from.
public enum TrafficSource: String, Codable, CaseIterable, Sendable {
    /// ADS-B (1090ES or UAT) received directly.
    case adsb
    /// FLARM (or a FLARM-compatible protocol).
    case flarm
    /// TIS-B, rebroadcast by a ground station (not available in Belgium at the time of writing).
    case tisb
    /// ADS-R, ADS-B rebroadcast between link types.
    case adsr
    /// Mode-S / Mode-C transponder detected by a PowerFLARM-type receiver (usually bearingless).
    case modeS
    case unknown

    /// "ADS-B", "FLARM", …
    public var displayName: String {
        switch self {
        case .adsb: "ADS-B"
        case .flarm: "FLARM"
        case .tisb: "TIS-B"
        case .adsr: "ADS-R"
        case .modeS: "Mode S"
        case .unknown: "Unknown"
        }
    }
}

/// The address space a 24-bit target address belongs to.
public enum TrafficAddressKind: String, Codable, CaseIterable, Sendable {
    /// ICAO 24-bit aircraft address (the same for ADS-B, Mode S and FLARM ID type 1, so a
    /// target heard on several systems merges into one).
    case icao
    /// ADS-B self-assigned (anonymous) address.
    case adsbSelfAssigned
    /// FLARM-assigned device ID.
    case flarm
    /// Random / stealth ID that changes over time (FLARM ID type 0).
    case random
    /// TIS-B track file number.
    case tisbTrackFile
    case surfaceVehicle
    case groundStation
    case unknown

    /// Short prefix used in display strings.
    public var shortName: String {
        switch self {
        case .icao: "ICAO"
        case .adsbSelfAssigned: "ANON"
        case .flarm: "FLARM"
        case .random: "RND"
        case .tisbTrackFile: "TISB"
        case .surfaceVehicle: "VEH"
        case .groundStation: "GND"
        case .unknown: "ID"
        }
    }
}

/// Stable identity of a traffic target: address kind + 24-bit address.
public struct TrafficTargetID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public var kind: TrafficAddressKind
    /// 24-bit address.
    public var address: UInt32

    public init(kind: TrafficAddressKind, address: UInt32) {
        self.kind = kind
        self.address = address & 0xFF_FFFF
    }

    /// Six upper-case hex digits, e.g. "44A5B1".
    public var hex: String { String(format: "%06X", address) }

    /// "ICAO 44A5B1".
    public var description: String { "\(kind.shortName) \(hex)" }

    public static func < (lhs: TrafficTargetID, rhs: TrafficTargetID) -> Bool {
        lhs.kind.rawValue == rhs.kind.rawValue ? lhs.address < rhs.address : lhs.kind.rawValue < rhs.kind.rawValue
    }
}

/// What kind of aircraft or object a target is, merged from ADS-B emitter categories
/// and FLARM aircraft types. Drives the map symbol.
public enum TrafficAircraftCategory: String, Codable, CaseIterable, Sendable {
    case unknown
    /// ADS-B "light" (< 15 500 lb) — most GA aeroplanes.
    case light
    /// ADS-B "small" (15 500–75 000 lb) — business jets, turboprops.
    case small
    case large
    case heavy
    case highPerformance
    case rotorcraft
    case glider
    /// Glider tow plane (FLARM).
    case towPlane
    /// Parachute drop aircraft (FLARM) — common around Belgian drop zones.
    case dropPlane
    case parachutist
    case hangGlider
    case paraglider
    /// ADS-B "ultralight / hang glider / paraglider".
    case ultralight
    /// Aircraft with reciprocating engine(s) (FLARM).
    case pistonAircraft
    /// Aircraft with jet or turboprop engine(s) (FLARM).
    case jetOrTurboprop
    case lighterThanAir
    case balloon
    case airship
    case unmanned
    case spaceVehicle
    case surfaceVehicle
    /// Static obstacle or obstacle cluster.
    case obstacle

    public var displayName: String {
        switch self {
        case .unknown: "Unknown"
        case .light: "Light aircraft"
        case .small: "Small aircraft"
        case .large: "Large aircraft"
        case .heavy: "Heavy aircraft"
        case .highPerformance: "High performance"
        case .rotorcraft: "Helicopter"
        case .glider: "Glider"
        case .towPlane: "Tow plane"
        case .dropPlane: "Skydiver drop plane"
        case .parachutist: "Parachutist"
        case .hangGlider: "Hang glider"
        case .paraglider: "Paraglider"
        case .ultralight: "Ultralight"
        case .pistonAircraft: "Piston aircraft"
        case .jetOrTurboprop: "Jet / turboprop"
        case .lighterThanAir: "Lighter than air"
        case .balloon: "Balloon"
        case .airship: "Airship"
        case .unmanned: "Drone"
        case .spaceVehicle: "Space vehicle"
        case .surfaceVehicle: "Ground vehicle"
        case .obstacle: "Obstacle"
        }
    }

    /// Ground vehicles and obstacles: not airborne traffic.
    public var isGroundObject: Bool { self == .surfaceVehicle || self == .obstacle }
}

/// One traffic target with an absolute position.
public struct TrafficTarget: Identifiable, Hashable, Sendable, Codable {
    public var id: TrafficTargetID
    /// Call sign or registration ("OOABC"), nil when unknown.
    public var callsign: String?
    public var source: TrafficSource
    public var coordinate: Coordinate
    /// Pressure altitude (1013.25 hPa), ft.
    public var pressureAltitudeFt: Double?
    /// Geometric (GPS, MSL) altitude, ft. For FLARM targets this is ownship GPS altitude
    /// plus the relative vertical separation measured by FLARM.
    public var geometricAltitudeFt: Double?
    /// Vertical separation reported directly by the device (FLARM), target minus ownship, ft.
    public var reportedRelativeAltitudeFt: Double?
    /// Track over ground (or heading when the source only gives heading), degrees true.
    public var trackTrue: Double?
    public var groundSpeedKt: Double?
    public var verticalSpeedFpm: Double?
    /// Turn rate, degrees per second, positive clockwise (FLARM, usually absent).
    public var turnRateDegreesPerSecond: Double?
    public var category: TrafficAircraftCategory
    /// Airborne (true) / on ground (false) / unknown (nil).
    public var isAirborne: Bool?
    /// The alert level the receiving device itself assigns (FLARM alarm level, GDL 90
    /// traffic-alert flag), mapped to SkyControl's levels.
    public var deviceAlertLevel: TrafficAlertLevel
    public var emergency: TrafficEmergencyCode
    /// ADS-B NIC / NACp when known.
    public var navigationIntegrityCategory: UInt8?
    public var navigationAccuracyCategory: UInt8?
    /// The source marked the report as extrapolated rather than freshly measured.
    public var isExtrapolated: Bool
    /// Receive time of the last update (device clock).
    public var lastUpdate: Date

    public init(id: TrafficTargetID, callsign: String? = nil, source: TrafficSource, coordinate: Coordinate,
                pressureAltitudeFt: Double? = nil, geometricAltitudeFt: Double? = nil,
                reportedRelativeAltitudeFt: Double? = nil, trackTrue: Double? = nil, groundSpeedKt: Double? = nil,
                verticalSpeedFpm: Double? = nil, turnRateDegreesPerSecond: Double? = nil,
                category: TrafficAircraftCategory = .unknown, isAirborne: Bool? = nil,
                deviceAlertLevel: TrafficAlertLevel = .none, emergency: TrafficEmergencyCode = .none,
                navigationIntegrityCategory: UInt8? = nil, navigationAccuracyCategory: UInt8? = nil,
                isExtrapolated: Bool = false, lastUpdate: Date) {
        self.id = id
        let trimmed = callsign?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.callsign = (trimmed?.isEmpty ?? true) ? nil : trimmed
        self.source = source
        self.coordinate = coordinate
        self.pressureAltitudeFt = TrafficMath.finiteOrNil(pressureAltitudeFt)
        self.geometricAltitudeFt = TrafficMath.finiteOrNil(geometricAltitudeFt)
        self.reportedRelativeAltitudeFt = TrafficMath.finiteOrNil(reportedRelativeAltitudeFt)
        self.trackTrue = TrafficMath.finiteOrNil(trackTrue).map(Geodesy.normalize)
        self.groundSpeedKt = TrafficMath.finiteOrNil(groundSpeedKt).map { max(0, $0) }
        self.verticalSpeedFpm = TrafficMath.finiteOrNil(verticalSpeedFpm)
        self.turnRateDegreesPerSecond = TrafficMath.finiteOrNil(turnRateDegreesPerSecond)
        self.category = category
        self.isAirborne = isAirborne
        self.deviceAlertLevel = deviceAlertLevel
        self.emergency = emergency
        self.navigationIntegrityCategory = navigationIntegrityCategory
        self.navigationAccuracyCategory = navigationAccuracyCategory
        self.isExtrapolated = isExtrapolated
        self.lastUpdate = lastUpdate
    }

    /// Call sign when known, otherwise the address ("ICAO 44A5B1").
    public var displayName: String { callsign ?? id.description }

    /// Seconds since the last update (never negative).
    public func age(at now: Date) -> TimeInterval { max(0, now.timeIntervalSince(lastUpdate)) }

    /// Velocity over ground in kt (east, north); nil without track or speed.
    public var velocityKt: (east: Double, north: Double)? {
        guard let track = trackTrue, let gs = groundSpeedKt else { return nil }
        let t = Geodesy.rad(track)
        return (gs * sin(t), gs * cos(t))
    }

    /// Position dead-reckoned to `date` along the last track and speed, extrapolating at most
    /// `maximumSeconds` (and never backwards).
    public func predictedCoordinate(at date: Date, maximumSeconds: TimeInterval = 20) -> Coordinate {
        let dt = min(max(0, date.timeIntervalSince(lastUpdate)), max(0, maximumSeconds))
        guard dt > 0, let track = trackTrue, let gs = groundSpeedKt, gs > 0 else { return coordinate }
        return Geodesy.destination(from: coordinate, bearing: track, distanceNM: gs * dt / 3600)
    }

    /// Merges a newer report for the same target. Fresh values replace old ones; values the
    /// newer report lacks (call sign, category, the "other" altitude when ADS-B and FLARM
    /// alternate) are kept when the previous report is no older than `carryOverSeconds`.
    public mutating func merge(with newer: TrafficTarget, carryOverSeconds: TimeInterval = 10) {
        let previous = self
        self = newer
        if callsign == nil { callsign = previous.callsign }
        if category == .unknown { category = previous.category }
        let recent = newer.lastUpdate.timeIntervalSince(previous.lastUpdate) <= carryOverSeconds
        guard recent else { return }
        if pressureAltitudeFt == nil { pressureAltitudeFt = previous.pressureAltitudeFt }
        if geometricAltitudeFt == nil { geometricAltitudeFt = previous.geometricAltitudeFt }
        if reportedRelativeAltitudeFt == nil, newer.source == previous.source {
            reportedRelativeAltitudeFt = previous.reportedRelativeAltitudeFt
        }
        if trackTrue == nil { trackTrue = previous.trackTrue }
        if groundSpeedKt == nil { groundSpeedKt = previous.groundSpeedKt }
        if verticalSpeedFpm == nil { verticalSpeedFpm = previous.verticalSpeedFpm }
        if isAirborne == nil { isAirborne = previous.isAirborne }
        if navigationIntegrityCategory == nil { navigationIntegrityCategory = previous.navigationIntegrityCategory }
        if navigationAccuracyCategory == nil { navigationAccuracyCategory = previous.navigationAccuracyCategory }
    }
}

/// A target whose direction is unknown (e.g. a Mode-C/S transponder heard by a
/// PowerFLARM, or a GDL 90 report without position). Shown as a ring / list entry, never
/// on the map at a position.
public struct TrafficBearinglessTarget: Identifiable, Hashable, Sendable, Codable {
    public var id: TrafficTargetID
    public var callsign: String?
    public var source: TrafficSource
    /// Distance estimated by the device (e.g. from signal strength), NM. Treat as rough.
    public var estimatedDistanceNM: Double?
    /// Vertical separation reported by the device, target minus ownship, ft.
    public var reportedRelativeAltitudeFt: Double?
    /// Pressure altitude when reported (GDL 90), ft.
    public var pressureAltitudeFt: Double?
    public var deviceAlertLevel: TrafficAlertLevel
    public var lastUpdate: Date

    public init(id: TrafficTargetID, callsign: String? = nil, source: TrafficSource, estimatedDistanceNM: Double? = nil,
                reportedRelativeAltitudeFt: Double? = nil, pressureAltitudeFt: Double? = nil,
                deviceAlertLevel: TrafficAlertLevel = .none, lastUpdate: Date) {
        self.id = id
        let trimmed = callsign?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.callsign = (trimmed?.isEmpty ?? true) ? nil : trimmed
        self.source = source
        self.estimatedDistanceNM = TrafficMath.finiteOrNil(estimatedDistanceNM).map { max(0, $0) }
        self.reportedRelativeAltitudeFt = TrafficMath.finiteOrNil(reportedRelativeAltitudeFt)
        self.pressureAltitudeFt = TrafficMath.finiteOrNil(pressureAltitudeFt)
        self.deviceAlertLevel = deviceAlertLevel
        self.lastUpdate = lastUpdate
    }

    public var displayName: String { callsign ?? id.description }
}

/// The own aircraft, as needed for relative traffic geometry.
public struct TrafficOwnship: Hashable, Sendable, Codable {
    public var coordinate: Coordinate
    /// GPS altitude, ft MSL.
    public var geometricAltitudeFt: Double?
    /// Pressure altitude (1013.25 hPa), ft — from the receiver's baro sensor, the
    /// transponder encoder or a GDL 90 ownship report.
    public var pressureAltitudeFt: Double?
    /// Track over ground, degrees true.
    public var trackTrue: Double?
    public var groundSpeedKt: Double?
    public var verticalSpeedFpm: Double?
    /// Own ICAO 24-bit address (e.g. from the aircraft's Mode-S code or the receiver's
    /// ownship report). Targets with this address are ignored as own-transponder echoes.
    public var address: UInt32?
    public var timestamp: Date

    public init(coordinate: Coordinate, geometricAltitudeFt: Double? = nil, pressureAltitudeFt: Double? = nil,
                trackTrue: Double? = nil, groundSpeedKt: Double? = nil, verticalSpeedFpm: Double? = nil,
                address: UInt32? = nil, timestamp: Date) {
        self.coordinate = coordinate
        self.geometricAltitudeFt = TrafficMath.finiteOrNil(geometricAltitudeFt)
        self.pressureAltitudeFt = TrafficMath.finiteOrNil(pressureAltitudeFt)
        self.trackTrue = TrafficMath.finiteOrNil(trackTrue).map(Geodesy.normalize)
        self.groundSpeedKt = TrafficMath.finiteOrNil(groundSpeedKt).map { max(0, $0) }
        self.verticalSpeedFpm = TrafficMath.finiteOrNil(verticalSpeedFpm)
        self.address = address.map { $0 & 0xFF_FFFF }
        self.timestamp = timestamp
    }

    /// Builds the ownship from a SkyCore position fix.
    public init(fix: PositionFix, address: UInt32? = nil) {
        self.init(coordinate: fix.coordinate, geometricAltitudeFt: fix.altitudeFt,
                  pressureAltitudeFt: fix.pressureAltitudeFt, trackTrue: fix.trackTrue,
                  groundSpeedKt: fix.groundSpeedKt, verticalSpeedFpm: fix.verticalSpeedFpm,
                  address: address, timestamp: fix.timestamp)
    }

    /// Velocity over ground in kt (east, north); zero when track or speed is unknown.
    public var velocityKt: (east: Double, north: Double) {
        guard let track = trackTrue, let gs = groundSpeedKt else { return (0, 0) }
        let t = Geodesy.rad(track)
        return (gs * sin(t), gs * cos(t))
    }

    /// Position dead-reckoned to `date` (at most `maximumSeconds`, never backwards).
    public func predictedCoordinate(at date: Date, maximumSeconds: TimeInterval = 10) -> Coordinate {
        let dt = min(max(0, date.timeIntervalSince(timestamp)), max(0, maximumSeconds))
        guard dt > 0, let track = trackTrue, let gs = groundSpeedKt, gs > 0 else { return coordinate }
        return Geodesy.destination(from: coordinate, bearing: track, distanceNM: gs * dt / 3600)
    }
}
