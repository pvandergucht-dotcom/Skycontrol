import Foundation
import SkyCore

// Field layouts follow the FLARM data port specification (ICD "FLARM Data Port
// Specification", protocol version 7+). Optional trailing fields that newer firmware adds
// are decoded when present and ignored otherwise. Timing figures and code tables below
// are as documented by FLARM; verify against the firmware of the device in use.

/// FLARM alarm level (PFLAU/PFLAA `AlarmLevel`).
public enum FLARMAlarmLevel: Int, Comparable, CaseIterable, Codable, Sendable {
    /// No alarm (also used for plain traffic information).
    case none = 0
    /// Low-level alarm (FLARM documents roughly 13–18 s to predicted impact; firmware dependent).
    case low = 1
    /// Important alarm (roughly 9–12 s).
    case important = 2
    /// Urgent alarm (roughly 0–8 s).
    case urgent = 3

    public static func < (lhs: FLARMAlarmLevel, rhs: FLARMAlarmLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    /// SkyControl level: every FLARM collision alarm (levels 1–3) is a predicted collision
    /// within seconds, so all of them map to `.alert`.
    public var trafficAlertLevel: TrafficAlertLevel { self == .none ? .none : .alert }
}

/// FLARM `AlarmType` (hexadecimal) of a PFLAU sentence.
public enum FLARMAlarmType: Hashable, Sendable {
    /// No aircraft in range, or traffic information without alarm (code 0).
    case noAlarm
    /// Aircraft (collision) alarm (code 2).
    case aircraft
    /// Obstacle or Alert Zone alarm (code 3).
    case obstacle
    /// Traffic advisory (code 4): sent once when an aircraft comes close (FLARM documents
    /// ~1.5 km horizontally and ~300 m vertically) without a collision course.
    case trafficAdvisory
    /// Alert Zone alarm (codes 0x10–0xFF; the code identifies the zone type).
    case alertZone(UInt8)
    /// Any other (reserved) code.
    case other(UInt8)

    public init(code: UInt8) {
        switch code {
        case 0: self = .noAlarm
        case 2: self = .aircraft
        case 3: self = .obstacle
        case 4: self = .trafficAdvisory
        case 0x10...0xFF: self = .alertZone(code)
        default: self = .other(code)
        }
    }

    public var code: UInt8 {
        switch self {
        case .noAlarm: 0
        case .aircraft: 2
        case .obstacle: 3
        case .trafficAdvisory: 4
        case .alertZone(let c), .other(let c): c
        }
    }

    /// English name of an Alert Zone type, from the FLARM code table (unverified for
    /// every firmware); nil for other alarm types or unknown zone codes.
    public var alertZoneName: String? {
        guard case .alertZone(let c) = self else { return nil }
        switch c {
        case 0x41: return "Skydiver drop zone"
        case 0x42: return "Aerodrome traffic zone"
        case 0x43: return "Military firing area"
        case 0x44: return "Kite flying zone"
        case 0x45: return "Winch launching area"
        case 0x46: return "RC flying area"
        case 0x47: return "UAS flying area"
        case 0x48: return "Aerobatic box"
        case 0x7E: return "Danger area"
        case 0x7F: return "Prohibited area"
        default: return "Alert zone"
        }
    }
}

/// FLARM `IDType` of a PFLAA sentence.
public enum FLARMIDType: Hashable, Sendable {
    /// Random ID (stealth / privacy mode), changes regularly.
    case random
    /// Official ICAO 24-bit aircraft address.
    case icao
    /// Fixed FLARM ID chosen by the device manufacturer.
    case flarm
    case other(Int)

    public init(code: Int) {
        switch code {
        case 0: self = .random
        case 1: self = .icao
        case 2: self = .flarm
        default: self = .other(code)
        }
    }

    public var code: Int {
        switch self {
        case .random: 0
        case .icao: 1
        case .flarm: 2
        case .other(let c): c
        }
    }

    public var addressKind: TrafficAddressKind {
        switch self {
        case .random: .random
        case .icao: .icao
        case .flarm: .flarm
        case .other: .unknown
        }
    }
}

/// FLARM aircraft type (`AcftType`, one hex digit).
public enum FLARMAircraftType: UInt8, CaseIterable, Codable, Sendable {
    case unknown = 0x0
    case glider = 0x1
    case towPlane = 0x2
    case helicopter = 0x3
    case skydiver = 0x4
    case dropPlane = 0x5
    case hangGlider = 0x6
    case paraglider = 0x7
    case pistonAircraft = 0x8
    case jetOrTurboprop = 0x9
    case reservedA = 0xA
    case balloon = 0xB
    case airship = 0xC
    case unmanned = 0xD
    case reservedE = 0xE
    case staticObstacle = 0xF

    public var trafficCategory: TrafficAircraftCategory {
        switch self {
        case .unknown, .reservedA, .reservedE: .unknown
        case .glider: .glider
        case .towPlane: .towPlane
        case .helicopter: .rotorcraft
        case .skydiver: .parachutist
        case .dropPlane: .dropPlane
        case .hangGlider: .hangGlider
        case .paraglider: .paraglider
        case .pistonAircraft: .pistonAircraft
        case .jetOrTurboprop: .jetOrTurboprop
        case .balloon: .balloon
        case .airship: .airship
        case .unmanned: .unmanned
        case .staticObstacle: .obstacle
        }
    }

    /// Closest FLARM type for an app-level category (simulator / encoder).
    public init(trafficCategory: TrafficAircraftCategory) {
        switch trafficCategory {
        case .unknown, .spaceVehicle, .surfaceVehicle: self = .unknown
        case .glider: self = .glider
        case .towPlane: self = .towPlane
        case .rotorcraft: self = .helicopter
        case .parachutist: self = .skydiver
        case .dropPlane: self = .dropPlane
        case .hangGlider: self = .hangGlider
        case .paraglider, .ultralight: self = .paraglider
        case .light, .pistonAircraft: self = .pistonAircraft
        case .small, .large, .heavy, .highPerformance, .jetOrTurboprop: self = .jetOrTurboprop
        case .balloon, .lighterThanAir: self = .balloon
        case .airship: self = .airship
        case .unmanned: self = .unmanned
        case .obstacle: self = .staticObstacle
        }
    }
}

/// Where a FLARM device received a target from (PFLAA `Source`, newer firmware only).
public enum FLARMTargetSource: Hashable, Sendable {
    case flarm, adsb, adsr, tisb, modeS
    case other(Int)

    public init(code: Int) {
        switch code {
        case 0: self = .flarm
        case 1: self = .adsb
        case 3: self = .adsr
        case 4: self = .tisb
        case 6: self = .modeS
        default: self = .other(code)
        }
    }

    public var code: Int {
        switch self {
        case .flarm: 0
        case .adsb: 1
        case .adsr: 3
        case .tisb: 4
        case .modeS: 6
        case .other(let c): c
        }
    }

    public var trafficSource: TrafficSource {
        switch self {
        case .flarm: .flarm
        case .adsb: .adsb
        case .adsr: .adsr
        case .tisb: .tisb
        case .modeS: .modeS
        case .other: .unknown
        }
    }
}

/// `$PFLAU` — FLARM operating status and the most important target/alarm (sent ~1 Hz).
public struct FLARMStatus: Hashable, Sendable {
    /// GPS state reported by FLARM.
    public enum GPSStatus: Int, Hashable, Sendable {
        case noFix = 0, onGround = 1, airborne = 2
    }

    /// Number of devices with unique IDs currently received.
    public var receivedDeviceCount: Int
    /// The device is transmitting (TX = 1).
    public var isTransmitting: Bool
    public var gpsStatus: GPSStatus
    /// Supply voltage OK (Power = 1).
    public var powerOK: Bool
    public var alarmLevel: FLARMAlarmLevel
    /// Bearing to the most important target relative to own ground track, degrees,
    /// −180…180, positive clockwise. Nil when unknown (e.g. bearingless Mode-S target).
    public var relativeBearingDegrees: Double?
    public var alarmType: FLARMAlarmType
    /// Vertical separation of the target, metres, positive when above.
    public var relativeVerticalMeters: Double?
    /// Horizontal distance to the target, metres.
    public var relativeDistanceMeters: Double?
    /// 24-bit ID of the target (hex in the sentence).
    public var targetID: UInt32?

    public init(receivedDeviceCount: Int = 0, isTransmitting: Bool = true, gpsStatus: GPSStatus = .airborne,
                powerOK: Bool = true, alarmLevel: FLARMAlarmLevel = .none, relativeBearingDegrees: Double? = nil,
                alarmType: FLARMAlarmType = .noAlarm, relativeVerticalMeters: Double? = nil,
                relativeDistanceMeters: Double? = nil, targetID: UInt32? = nil) {
        self.receivedDeviceCount = receivedDeviceCount
        self.isTransmitting = isTransmitting
        self.gpsStatus = gpsStatus
        self.powerOK = powerOK
        self.alarmLevel = alarmLevel
        self.relativeBearingDegrees = relativeBearingDegrees
        self.alarmType = alarmType
        self.relativeVerticalMeters = relativeVerticalMeters
        self.relativeDistanceMeters = relativeDistanceMeters
        self.targetID = targetID.map { $0 & 0xFF_FFFF }
    }

    public init?(_ s: NMEASentence) {
        guard s.address == "PFLAU", s.fields.count >= 9 else { return nil }
        self.init(receivedDeviceCount: max(0, s.int(0) ?? 0),
                  isTransmitting: s.int(1) == 1,
                  gpsStatus: s.int(2).flatMap(GPSStatus.init(rawValue:)) ?? .noFix,
                  powerOK: s.int(3) == 1,
                  alarmLevel: s.int(4).flatMap(FLARMAlarmLevel.init(rawValue:)) ?? .none,
                  relativeBearingDegrees: s.double(5).map { Geodesy.angleDifference(0, $0) },
                  alarmType: s.field(6).flatMap { UInt8($0, radix: 16) }.map(FLARMAlarmType.init(code:)) ?? .noAlarm,
                  relativeVerticalMeters: s.double(7),
                  relativeDistanceMeters: s.double(8).map { max(0, $0) },
                  targetID: s.hex(9))
    }

    /// True while FLARM signals a collision, obstacle or Alert Zone alarm.
    public var hasAlarm: Bool { alarmLevel != .none }

    /// Clock position (1…12) of the target relative to own track, when the bearing is known.
    public var clockPosition: Int? { relativeBearingDegrees.map(TrafficMath.clockPosition(relativeBearing:)) }

    /// The sentence line with checksum.
    public var sentence: String {
        NMEASentence.line(address: "PFLAU", fields: [
            "\(max(0, min(99, receivedDeviceCount)))",
            isTransmitting ? "1" : "0",
            "\(gpsStatus.rawValue)",
            powerOK ? "1" : "0",
            "\(alarmLevel.rawValue)",
            relativeBearingDegrees.map { "\(TrafficMath.clampedInt($0, -180, 180))" } ?? "",
            String(alarmType.code, radix: 16, uppercase: true),
            relativeVerticalMeters.map { "\(TrafficMath.clampedInt($0, -32768, 32767))" } ?? "",
            relativeDistanceMeters.map { "\(TrafficMath.clampedInt($0, 0, 2_147_483_647))" } ?? "",
            targetID.map { String(format: "%06X", $0) } ?? "",
        ])
    }
}

/// `$PFLAA` — one target in range, relative to own position (sent for each target ~1 Hz).
public struct FLARMTrafficReport: Hashable, Sendable {
    public var alarmLevel: FLARMAlarmLevel
    /// Metres north of ownship (negative = south). For a bearingless (non-directional)
    /// target this field carries the estimated distance instead and `relativeEastMeters` is nil.
    public var relativeNorthMeters: Double?
    /// Metres east of ownship (negative = west). Nil for bearingless targets.
    public var relativeEastMeters: Double?
    /// Metres above ownship (negative = below).
    public var relativeVerticalMeters: Double?
    public var idType: FLARMIDType
    /// 24-bit target ID.
    public var id: UInt32?
    /// Track over ground, degrees true. Nil in stealth/no-track mode.
    public var trackTrue: Double?
    /// Turn rate, degrees per second, positive clockwise (FLARM currently leaves it empty).
    public var turnRateDegreesPerSecond: Double?
    /// Ground speed, metres per second.
    public var groundSpeedMetersPerSecond: Double?
    /// Climb rate, metres per second, positive up.
    public var climbRateMetersPerSecond: Double?
    public var aircraftType: FLARMAircraftType
    /// No-tracking flag (newer firmware), when present.
    public var noTrack: Bool?
    /// Receive path of the target (newer firmware), when present.
    public var source: FLARMTargetSource?
    /// Received signal strength, dBm (newer firmware), when present.
    public var rssiDBm: Double?

    public init(alarmLevel: FLARMAlarmLevel = .none, relativeNorthMeters: Double?, relativeEastMeters: Double?,
                relativeVerticalMeters: Double?, idType: FLARMIDType = .flarm, id: UInt32?, trackTrue: Double? = nil,
                turnRateDegreesPerSecond: Double? = nil, groundSpeedMetersPerSecond: Double? = nil,
                climbRateMetersPerSecond: Double? = nil, aircraftType: FLARMAircraftType = .unknown,
                noTrack: Bool? = nil, source: FLARMTargetSource? = nil, rssiDBm: Double? = nil) {
        self.alarmLevel = alarmLevel
        self.relativeNorthMeters = relativeNorthMeters
        self.relativeEastMeters = relativeEastMeters
        self.relativeVerticalMeters = relativeVerticalMeters
        self.idType = idType
        self.id = id.map { $0 & 0xFF_FFFF }
        self.trackTrue = trackTrue.map(Geodesy.normalize)
        self.turnRateDegreesPerSecond = turnRateDegreesPerSecond
        self.groundSpeedMetersPerSecond = groundSpeedMetersPerSecond.map { max(0, $0) }
        self.climbRateMetersPerSecond = climbRateMetersPerSecond
        self.aircraftType = aircraftType
        self.noTrack = noTrack
        self.source = source
        self.rssiDBm = rssiDBm
    }

    public init?(_ s: NMEASentence) {
        guard s.address == "PFLAA", s.fields.count >= 6 else { return nil }
        self.init(alarmLevel: s.int(0).flatMap(FLARMAlarmLevel.init(rawValue:)) ?? .none,
                  relativeNorthMeters: s.double(1),
                  relativeEastMeters: s.double(2),
                  relativeVerticalMeters: s.double(3),
                  idType: FLARMIDType(code: s.int(4) ?? 2),
                  id: s.hex(5),
                  trackTrue: s.double(6),
                  turnRateDegreesPerSecond: s.double(7),
                  groundSpeedMetersPerSecond: s.double(8),
                  climbRateMetersPerSecond: s.double(9),
                  aircraftType: s.field(10).flatMap { UInt8($0, radix: 16) }.flatMap(FLARMAircraftType.init(rawValue:)) ?? .unknown,
                  noTrack: s.int(11).map { $0 == 1 },
                  source: s.int(12).map(FLARMTargetSource.init(code:)),
                  rssiDBm: s.double(13))
    }

    /// True for a non-directional target (no relative east component).
    public var isBearingless: Bool { relativeEastMeters == nil }

    /// Horizontal distance, NM (for bearingless targets: FLARM's estimate).
    public var distanceNM: Double? {
        guard let n = relativeNorthMeters else { return nil }
        let e = relativeEastMeters ?? 0
        return (n * n + e * e).squareRoot() / UnitConversion.metersPerNM
    }

    /// True bearing from ownship to the target, degrees; nil when bearingless.
    public var bearingTrue: Double? {
        guard let n = relativeNorthMeters, let e = relativeEastMeters, n != 0 || e != 0 else { return nil }
        return Geodesy.normalize(Geodesy.deg(atan2(e, n)))
    }

    /// Stable identity, nil when the ID field was empty.
    public var targetID: TrafficTargetID? {
        id.map { TrafficTargetID(kind: idType.addressKind, address: $0) }
    }

    /// Where the target is when ownship is at `ownship`; nil for bearingless targets.
    public func coordinate(relativeTo ownship: Coordinate) -> Coordinate? {
        guard let n = relativeNorthMeters, let e = relativeEastMeters else { return nil }
        let distance = (n * n + e * e).squareRoot() / UnitConversion.metersPerNM
        guard distance > 0 else { return ownship }
        return Geodesy.destination(from: ownship, bearing: Geodesy.deg(atan2(e, n)), distanceNM: distance)
    }

    /// Converts to an absolute `TrafficTarget` using the ownship state at reception.
    /// Returns nil for bearingless targets or when the ID is missing.
    public func trafficTarget(ownship: TrafficOwnship, receivedAt: Date) -> TrafficTarget? {
        guard let targetID, let position = coordinate(relativeTo: ownship.predictedCoordinate(at: receivedAt, maximumSeconds: 5)) else {
            return nil
        }
        let relativeFt = relativeVerticalMeters.map(UnitConversion.metersToFeet)
        let geometric: Double? = {
            guard let own = ownship.geometricAltitudeFt, let rel = relativeFt else { return nil }
            return own + rel
        }()
        return TrafficTarget(id: targetID, source: source?.trafficSource ?? .flarm, coordinate: position,
                             geometricAltitudeFt: geometric, reportedRelativeAltitudeFt: relativeFt,
                             trackTrue: trackTrue, groundSpeedKt: groundSpeedMetersPerSecond.map(UnitConversion.mpsToKt),
                             verticalSpeedFpm: climbRateMetersPerSecond.map(UnitConversion.mpsToFpm),
                             turnRateDegreesPerSecond: turnRateDegreesPerSecond, category: aircraftType.trafficCategory,
                             deviceAlertLevel: alarmLevel.trafficAlertLevel, lastUpdate: receivedAt)
    }

    /// Converts a bearingless report to a `TrafficBearinglessTarget`; nil when the report has
    /// a bearing or no ID.
    public func bearinglessTarget(receivedAt: Date) -> TrafficBearinglessTarget? {
        guard isBearingless, let targetID else { return nil }
        return TrafficBearinglessTarget(id: targetID, source: source?.trafficSource ?? .modeS,
                                        estimatedDistanceNM: relativeNorthMeters.map { abs($0) / UnitConversion.metersPerNM },
                                        reportedRelativeAltitudeFt: relativeVerticalMeters.map(UnitConversion.metersToFeet),
                                        deviceAlertLevel: alarmLevel.trafficAlertLevel, lastUpdate: receivedAt)
    }

    /// The sentence line with checksum (optional trailing fields only when set).
    public var sentence: String {
        func int(_ v: Double?, _ lo: Int, _ hi: Int) -> String { v.map { "\(TrafficMath.clampedInt($0, lo, hi))" } ?? "" }
        func oneDecimal(_ v: Double?) -> String {
            guard let v, v.isFinite else { return "" }
            return String(format: "%.1f", max(-999, min(999, v)))
        }
        var fields = [
            "\(alarmLevel.rawValue)",
            int(relativeNorthMeters, -2_147_483_647, 2_147_483_647),
            int(relativeEastMeters, -2_147_483_647, 2_147_483_647),
            int(relativeVerticalMeters, -32768, 32767),
            "\(idType.code)",
            id.map { String(format: "%06X", $0) } ?? "",
            trackTrue.map { "\(TrafficMath.clampedInt($0, 0, 360) % 360)" } ?? "",
            int(turnRateDegreesPerSecond, -999, 999),
            int(groundSpeedMetersPerSecond, 0, 32767),
            oneDecimal(climbRateMetersPerSecond),
            String(aircraftType.rawValue, radix: 16, uppercase: true),
        ]
        if noTrack != nil || source != nil || rssiDBm != nil {
            fields.append(noTrack.map { $0 ? "1" : "0" } ?? "")
            if source != nil || rssiDBm != nil {
                fields.append(source.map { "\($0.code)" } ?? "")
                fields.append(int(rssiDBm, -999, 999))
            }
        }
        return NMEASentence.line(address: "PFLAA", fields: fields)
    }
}
