import Foundation
import SkyCore

/// GDL 90 message identifiers (first byte of a message).
public enum GDL90MessageID: UInt8, CaseIterable, Sendable {
    case heartbeat = 0
    case initialization = 2
    case uplinkData = 7
    case heightAboveTerrain = 9
    case ownshipReport = 10
    case ownshipGeometricAltitude = 11
    case trafficReport = 20
    case basicReport = 30
    case longReport = 31
    /// ForeFlight extension messages (device ID, AHRS), distinguished by a sub-ID byte.
    case foreFlightExtension = 0x65
}

/// One decoded GDL 90 message.
public enum GDL90Message: Hashable, Sendable {
    case heartbeat(GDL90Heartbeat)
    case ownshipReport(GDL90TargetReport)
    case trafficReport(GDL90TargetReport)
    case ownshipGeometricAltitude(GDL90OwnshipGeometricAltitude)
    case heightAboveTerrain(GDL90HeightAboveTerrain)
    case foreFlightDeviceID(GDL90ForeFlightDeviceID)
    case foreFlightAHRS(GDL90ForeFlightAHRS)
    /// A standard message that SkyControl deliberately does not decode (Initialization,
    /// FIS-B Uplink Data, pass-through Basic/Long UAT reports).
    case ignored(messageID: UInt8, length: Int)
    /// An unknown or vendor-specific message (raw bytes, message ID first).
    case unknown(messageID: UInt8, bytes: [UInt8])

    /// The message ID byte.
    public var messageID: UInt8 {
        switch self {
        case .heartbeat: GDL90MessageID.heartbeat.rawValue
        case .ownshipReport: GDL90MessageID.ownshipReport.rawValue
        case .trafficReport: GDL90MessageID.trafficReport.rawValue
        case .ownshipGeometricAltitude: GDL90MessageID.ownshipGeometricAltitude.rawValue
        case .heightAboveTerrain: GDL90MessageID.heightAboveTerrain.rawValue
        case .foreFlightDeviceID, .foreFlightAHRS: GDL90MessageID.foreFlightExtension.rawValue
        case .ignored(let id, _): id
        case .unknown(let id, _): id
        }
    }
}

// MARK: - Heartbeat (ID 0)

/// Heartbeat message (ID 0), sent once per second by every GDL 90 device.
public struct GDL90Heartbeat: Hashable, Sendable {
    /// Status byte 1, bit 7: the device has a valid GPS position.
    public var gpsPositionValid: Bool
    /// Status byte 1, bit 6: the device needs maintenance.
    public var maintenanceRequired: Bool
    /// Status byte 1, bit 5: IDENT is active.
    public var identActive: Bool
    /// Status byte 1, bit 4: the ownship is transmitting an anonymous (self-assigned) address.
    public var ownshipAnonymousAddress: Bool
    /// Status byte 1, bit 3: the GPS battery is low.
    public var gpsBatteryLow: Bool
    /// Status byte 1, bit 2: RATCS (an ATC services flag; not used in Europe).
    public var ratcs: Bool
    /// Status byte 1, bit 0: the UAT receiver is initialised.
    public var uatInitialized: Bool
    /// Status byte 2, bit 6: CSA (conflict situational awareness) requested.
    public var csaRequested: Bool
    /// Status byte 2, bit 5: CSA not available.
    public var csaNotAvailable: Bool
    /// Status byte 2, bit 0: UTC timing is valid.
    public var utcOK: Bool
    /// The 17-bit time stamp: seconds since 0000Z (0…131071; only 0…86399 is meaningful).
    public var timestampSeconds: UInt32
    /// Number of UAT uplink messages received in the previous second (0…31).
    public var uplinkMessageCount: Int
    /// Number of UAT basic and long messages received in the previous second (0…1023).
    public var basicAndLongMessageCount: Int

    public init(gpsPositionValid: Bool = true, maintenanceRequired: Bool = false, identActive: Bool = false,
                ownshipAnonymousAddress: Bool = false, gpsBatteryLow: Bool = false, ratcs: Bool = false,
                uatInitialized: Bool = true, csaRequested: Bool = false, csaNotAvailable: Bool = false,
                utcOK: Bool = true, timestampSeconds: UInt32 = 0, uplinkMessageCount: Int = 0,
                basicAndLongMessageCount: Int = 0) {
        self.gpsPositionValid = gpsPositionValid
        self.maintenanceRequired = maintenanceRequired
        self.identActive = identActive
        self.ownshipAnonymousAddress = ownshipAnonymousAddress
        self.gpsBatteryLow = gpsBatteryLow
        self.ratcs = ratcs
        self.uatInitialized = uatInitialized
        self.csaRequested = csaRequested
        self.csaNotAvailable = csaNotAvailable
        self.utcOK = utcOK
        self.timestampSeconds = timestampSeconds & 0x1FFFF
        self.uplinkMessageCount = max(0, min(31, uplinkMessageCount))
        self.basicAndLongMessageCount = max(0, min(1023, basicAndLongMessageCount))
    }

    /// Builds a heartbeat whose time stamp is the UTC time of day of `date`.
    public init(date: Date, gpsPositionValid: Bool = true, uatInitialized: Bool = true, utcOK: Bool = true) {
        let seconds = Int(date.timeIntervalSince1970.rounded(.down)) % 86_400
        self.init(gpsPositionValid: gpsPositionValid, uatInitialized: uatInitialized, utcOK: utcOK,
                  timestampSeconds: UInt32(max(0, seconds)))
    }

    /// The time stamp as seconds since 0000Z, or nil when it is out of range.
    public var timeOfDaySeconds: Int? {
        timestampSeconds < 86_400 ? Int(timestampSeconds) : nil
    }

    /// "14:51:07Z".
    public var timeOfDayText: String? {
        guard let s = timeOfDaySeconds else { return nil }
        return String(format: "%02d:%02d:%02dZ", s / 3600, (s % 3600) / 60, s % 60)
    }

    /// The full UTC date of the time stamp, choosing the day so that the result is within
    /// 12 hours of `reference` (handles the 0000Z roll-over). Nil when UTC is not OK or
    /// the time stamp is out of range.
    public func date(near reference: Date) -> Date? {
        guard utcOK, let tod = timeOfDaySeconds else { return nil }
        return TrafficTime.resolve(timeOfDaySeconds: Double(tod), near: reference)
    }
}

// MARK: - Ownship / Traffic report (ID 10 / 20)

/// GDL 90 Ownship Report (ID 10) or Traffic Report (ID 20). Both share one 27-byte layout.
public struct GDL90TargetReport: Hashable, Sendable {
    /// Address qualifier ("t" nibble of byte 2).
    public enum AddressType: Hashable, Sendable {
        case adsbICAO, adsbSelfAssigned, tisbICAO, tisbTrackFile, surfaceVehicle, groundStationBeacon
        case reserved(UInt8)

        public init(code: UInt8) {
            switch code & 0x0F {
            case 0: self = .adsbICAO
            case 1: self = .adsbSelfAssigned
            case 2: self = .tisbICAO
            case 3: self = .tisbTrackFile
            case 4: self = .surfaceVehicle
            case 5: self = .groundStationBeacon
            default: self = .reserved(code & 0x0F)
            }
        }

        public var code: UInt8 {
            switch self {
            case .adsbICAO: 0
            case .adsbSelfAssigned: 1
            case .tisbICAO: 2
            case .tisbTrackFile: 3
            case .surfaceVehicle: 4
            case .groundStationBeacon: 5
            case .reserved(let c): c & 0x0F
            }
        }
    }

    /// Meaning of the track/heading byte (misc bits 1–0).
    public enum TrackType: UInt8, Hashable, Sendable, CaseIterable {
        case notValid = 0, trueTrack = 1, magneticHeading = 2, trueHeading = 3
    }

    /// True when the receiver flags this target as a traffic alert (alert status nibble = 1).
    public var trafficAlert: Bool
    public var addressType: AddressType
    /// 24-bit participant address.
    public var address: UInt32
    /// Degrees, north positive (24-bit semicircles, resolution 180/2²³ ≈ 2.1e-5°).
    public var latitude: Double
    /// Degrees, east positive.
    public var longitude: Double
    /// Pressure altitude (29.92 inHg / 1013.25 hPa reference), ft. Nil when 0xFFF (invalid).
    /// Resolution 25 ft, range −1000…+101 350 ft.
    public var pressureAltitudeFt: Int?
    public var trackType: TrackType
    /// Misc bit 2: the report was extrapolated rather than freshly updated.
    public var isExtrapolated: Bool
    /// Misc bit 3: airborne (true) or on the ground (false).
    public var isAirborne: Bool
    /// Navigation Integrity Category, 0…11 (0 = unknown).
    public var nic: UInt8
    /// Navigation Accuracy Category for Position, 0…11 (0 = unknown).
    public var nacp: UInt8
    /// Horizontal velocity, kt (12 bits). Nil when 0xFFF (no data); 4094 means "≥ 4094 kt".
    public var horizontalVelocityKt: Int?
    /// Vertical velocity, ft/min (12-bit signed × 64). Nil when 0x800 (no data) or a reserved code.
    public var verticalVelocityFpm: Int?
    /// Track or heading in degrees (8 bits × 360/256 ≈ 1.4° resolution), interpreted per
    /// `trackType`. Nil when `trackType == .notValid`.
    public var trackDegrees: Double?
    public var emitterCategory: GDL90EmitterCategory
    /// Call sign / registration, up to 8 characters, trailing spaces removed.
    public var callsign: String
    public var emergencyCode: TrafficEmergencyCode

    public init(trafficAlert: Bool = false, addressType: AddressType = .adsbICAO, address: UInt32,
                latitude: Double, longitude: Double, pressureAltitudeFt: Int?, trackType: TrackType = .trueTrack,
                isExtrapolated: Bool = false, isAirborne: Bool = true, nic: UInt8 = 8, nacp: UInt8 = 9,
                horizontalVelocityKt: Int?, verticalVelocityFpm: Int?, trackDegrees: Double?,
                emitterCategory: GDL90EmitterCategory = .light, callsign: String = "",
                emergencyCode: TrafficEmergencyCode = .none) {
        self.trafficAlert = trafficAlert
        self.addressType = addressType
        self.address = address & 0xFF_FFFF
        self.latitude = latitude
        self.longitude = longitude
        self.pressureAltitudeFt = pressureAltitudeFt
        if let track = trackDegrees, trackType != .notValid {
            self.trackType = trackType
            self.trackDegrees = Geodesy.normalize(track)
        } else {
            self.trackType = .notValid
            self.trackDegrees = nil
        }
        self.isExtrapolated = isExtrapolated
        self.isAirborne = isAirborne
        self.nic = nic & 0x0F
        self.nacp = nacp & 0x0F
        self.horizontalVelocityKt = horizontalVelocityKt
        self.verticalVelocityFpm = verticalVelocityFpm
        self.emitterCategory = emitterCategory
        self.callsign = callsign
        self.emergencyCode = emergencyCode
    }

    public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }

    /// False when the report carries no usable position: latitude and longitude both
    /// exactly zero with NIC 0 (the convention receivers use for "position unknown", e.g.
    /// Mode-S/C targets without position) or an out-of-range coordinate.
    public var hasValidPosition: Bool {
        if latitude == 0, longitude == 0, nic == 0 { return false }
        return coordinate.isValid
    }

    /// Address as 6 upper-case hex digits, e.g. "44A5B1".
    public var addressHex: String { String(format: "%06X", address) }
}

/// GDL 90 emitter category (byte 19 of an ownship/traffic report), as in the DO-282
/// emitter category set.
public enum GDL90EmitterCategory: Hashable, Sendable {
    case noInformation
    /// Light, < 15 500 lb.
    case light
    /// Small, 15 500–75 000 lb.
    case small
    /// Large, 75 000–300 000 lb.
    case large
    /// High-vortex large (e.g. B757).
    case highVortexLarge
    /// Heavy, > 300 000 lb.
    case heavy
    /// Highly manoeuvrable (> 5 g) and high speed.
    case highlyManeuverable
    case rotorcraft
    case glider
    case lighterThanAir
    case parachutist
    /// Ultralight, hang glider or paraglider.
    case ultralight
    case unmannedAerialVehicle
    case spaceVehicle
    case surfaceEmergencyVehicle
    case surfaceServiceVehicle
    case pointObstacle
    case clusterObstacle
    case lineObstacle
    /// Unassigned or reserved code.
    case unassigned(UInt8)

    public init(code: UInt8) {
        switch code {
        case 0: self = .noInformation
        case 1: self = .light
        case 2: self = .small
        case 3: self = .large
        case 4: self = .highVortexLarge
        case 5: self = .heavy
        case 6: self = .highlyManeuverable
        case 7: self = .rotorcraft
        case 9: self = .glider
        case 10: self = .lighterThanAir
        case 11: self = .parachutist
        case 12: self = .ultralight
        case 14: self = .unmannedAerialVehicle
        case 15: self = .spaceVehicle
        case 17: self = .surfaceEmergencyVehicle
        case 18: self = .surfaceServiceVehicle
        case 19: self = .pointObstacle
        case 20: self = .clusterObstacle
        case 21: self = .lineObstacle
        default: self = .unassigned(code)
        }
    }

    public var code: UInt8 {
        switch self {
        case .noInformation: 0
        case .light: 1
        case .small: 2
        case .large: 3
        case .highVortexLarge: 4
        case .heavy: 5
        case .highlyManeuverable: 6
        case .rotorcraft: 7
        case .glider: 9
        case .lighterThanAir: 10
        case .parachutist: 11
        case .ultralight: 12
        case .unmannedAerialVehicle: 14
        case .spaceVehicle: 15
        case .surfaceEmergencyVehicle: 17
        case .surfaceServiceVehicle: 18
        case .pointObstacle: 19
        case .clusterObstacle: 20
        case .lineObstacle: 21
        case .unassigned(let c): c
        }
    }

    /// The app-level aircraft category.
    public var trafficCategory: TrafficAircraftCategory {
        switch self {
        case .noInformation, .unassigned: .unknown
        case .light: .light
        case .small: .small
        case .large, .highVortexLarge: .large
        case .heavy: .heavy
        case .highlyManeuverable: .highPerformance
        case .rotorcraft: .rotorcraft
        case .glider: .glider
        case .lighterThanAir: .lighterThanAir
        case .parachutist: .parachutist
        case .ultralight: .ultralight
        case .unmannedAerialVehicle: .unmanned
        case .spaceVehicle: .spaceVehicle
        case .surfaceEmergencyVehicle, .surfaceServiceVehicle: .surfaceVehicle
        case .pointObstacle, .clusterObstacle, .lineObstacle: .obstacle
        }
    }

    /// Best GDL 90 code for an app-level category (used by the encoder and the simulator).
    public init(trafficCategory: TrafficAircraftCategory) {
        switch trafficCategory {
        case .unknown: self = .noInformation
        case .light, .pistonAircraft, .towPlane, .dropPlane: self = .light
        case .small, .jetOrTurboprop: self = .small
        case .large: self = .large
        case .heavy: self = .heavy
        case .highPerformance: self = .highlyManeuverable
        case .rotorcraft: self = .rotorcraft
        case .glider: self = .glider
        case .lighterThanAir, .balloon, .airship: self = .lighterThanAir
        case .parachutist: self = .parachutist
        case .ultralight, .hangGlider, .paraglider: self = .ultralight
        case .unmanned: self = .unmannedAerialVehicle
        case .spaceVehicle: self = .spaceVehicle
        case .surfaceVehicle: self = .surfaceServiceVehicle
        case .obstacle: self = .pointObstacle
        }
    }
}

// MARK: - Ownship geometric altitude (ID 11)

/// Ownship Geometric Altitude message (ID 11).
///
/// The GDL 90 specification defines this altitude as height above the WGS-84 ellipsoid
/// (HAE). Some receivers send MSL instead; ForeFlight-compatible devices declare the datum
/// in their ID message (`GDL90ForeFlightDeviceID.geometricAltitudeDatum`). Over Belgium
/// the geoid lies roughly 43–47 m (≈ 140–155 ft) above the ellipsoid, so HAE reads about
/// 150 ft higher than MSL.
public struct GDL90OwnshipGeometricAltitude: Hashable, Sendable {
    /// Geometric altitude, ft (16-bit signed, 5 ft resolution).
    public var altitudeFt: Int
    /// Vertical warning flag (bit 15 of the vertical metrics).
    public var verticalWarning: Bool
    /// Vertical figure of merit, metres. Nil when 0x7FFF (not available); 32766 means "> 32766 m".
    public var verticalFigureOfMeritMeters: Int?

    public init(altitudeFt: Int, verticalWarning: Bool = false, verticalFigureOfMeritMeters: Int? = 10) {
        self.altitudeFt = altitudeFt
        self.verticalWarning = verticalWarning
        self.verticalFigureOfMeritMeters = verticalFigureOfMeritMeters
    }
}

// MARK: - Height above terrain (ID 9)

/// Height Above Terrain message (ID 9). Few portable receivers send it.
public struct GDL90HeightAboveTerrain: Hashable, Sendable {
    /// Height above terrain, ft (16-bit signed). Nil when 0x8000 (invalid).
    public var heightFt: Int?
    public init(heightFt: Int?) { self.heightFt = heightFt }
}

// MARK: - ForeFlight extension (ID 0x65)

/// ForeFlight "ID" message (ID 0x65, sub-ID 0), normally sent once per second.
///
/// Layout per the public *ForeFlight GDL90 Extended Specification*: version (1), 64-bit
/// serial number (all ones = invalid), 8-byte short name, 16-byte long name (UTF-8,
/// NUL padded) and a 32-bit capabilities mask, all big-endian. Bit 0 of the mask gives the
/// datum of the geometric altitude (0 = WGS-84 ellipsoid, 1 = MSL); bits 1–2 the internet
/// policy. The capability bit meanings are taken from that public document and have not
/// been verified against every device.
public struct GDL90ForeFlightDeviceID: Hashable, Sendable {
    public enum GeometricAltitudeDatum: Hashable, Sendable { case wgs84Ellipsoid, meanSeaLevel }
    public enum InternetPolicy: Hashable, Sendable { case unrestricted, expensive, disallowed, reserved }

    public var version: UInt8
    /// Device serial number, or nil when transmitted as 0xFFFFFFFFFFFFFFFF.
    public var serialNumber: UInt64?
    /// Short device name (≤ 8 UTF-8 bytes), e.g. "SkyEcho".
    public var name: String
    /// Long device name (≤ 16 UTF-8 bytes).
    public var longName: String
    public var capabilitiesMask: UInt32

    public init(version: UInt8 = 1, serialNumber: UInt64? = nil, name: String, longName: String = "",
                capabilitiesMask: UInt32 = 0) {
        self.version = version
        self.serialNumber = serialNumber
        self.name = name
        self.longName = longName
        self.capabilitiesMask = capabilitiesMask
    }

    /// Datum of the Ownship Geometric Altitude message (capabilities bit 0).
    public var geometricAltitudeDatum: GeometricAltitudeDatum {
        capabilitiesMask & 1 == 0 ? .wgs84Ellipsoid : .meanSeaLevel
    }

    /// Internet policy (capabilities bits 1–2).
    public var internetPolicy: InternetPolicy {
        switch (capabilitiesMask >> 1) & 0x3 {
        case 0: .unrestricted
        case 1: .expensive
        case 2: .disallowed
        default: .reserved
        }
    }

    /// The long name when present, otherwise the short name.
    public var displayName: String { longName.isEmpty ? name : longName }
}

/// ForeFlight AHRS message (ID 0x65, sub-ID 1), typically sent at 5 Hz by receivers with
/// an attitude sensor.
///
/// Layout per the public *ForeFlight GDL90 Extended Specification* (big-endian): roll and
/// pitch in 0.1° (signed, 0x7FFF invalid, roll positive right wing down, pitch positive
/// nose up); heading with bit 15 = magnetic flag and bits 14–0 the heading in 0.1°
/// (0xFFFF invalid; negative values are decoded as 15-bit two's complement, which is our
/// reading of the document and unverified on real devices); indicated and true airspeed
/// in kt (0xFFFF invalid).
public struct GDL90ForeFlightAHRS: Hashable, Sendable {
    /// Roll, degrees, positive right wing down. Nil when invalid.
    public var rollDegrees: Double?
    /// Pitch, degrees, positive nose up. Nil when invalid.
    public var pitchDegrees: Double?
    /// Heading in [0, 360), true or magnetic per `headingIsMagnetic`. Nil when invalid.
    public var headingDegrees: Double?
    public var headingIsMagnetic: Bool
    public var indicatedAirspeedKt: Int?
    public var trueAirspeedKt: Int?

    public init(rollDegrees: Double?, pitchDegrees: Double?, headingDegrees: Double?, headingIsMagnetic: Bool = true,
                indicatedAirspeedKt: Int? = nil, trueAirspeedKt: Int? = nil) {
        self.rollDegrees = rollDegrees
        self.pitchDegrees = pitchDegrees
        self.headingDegrees = headingDegrees.map(Geodesy.normalize)
        self.headingIsMagnetic = headingIsMagnetic
        self.indicatedAirspeedKt = indicatedAirspeedKt
        self.trueAirspeedKt = trueAirspeedKt
    }

    /// Heading converted to true at `coordinate` (no conversion when already true).
    public func headingTrue(at coordinate: Coordinate, date: Date = Date(),
                            model: any MagneticModel = MagneticVariation.defaultModel) -> Double? {
        guard let h = headingDegrees else { return nil }
        return headingIsMagnetic ? MagneticVariation.trueDirection(fromMagnetic: h, at: coordinate, date: date, model: model) : h
    }

    /// Heading converted to magnetic at `coordinate`.
    public func headingMagnetic(at coordinate: Coordinate, date: Date = Date(),
                                model: any MagneticModel = MagneticVariation.defaultModel) -> Double? {
        guard let h = headingDegrees else { return nil }
        return headingIsMagnetic ? h : MagneticVariation.magnetic(fromTrue: h, at: coordinate, date: date, model: model)
    }
}
