import Foundation
import SkyCore

/// Attitude and air data from an external AHRS (ForeFlight GDL 90 extension).
public struct TrafficAttitude: Hashable, Sendable {
    /// Degrees, positive right wing down.
    public var rollDegrees: Double?
    /// Degrees, positive nose up.
    public var pitchDegrees: Double?
    /// Heading, degrees true (converted when the device sends magnetic and a position is known).
    public var headingTrue: Double?
    /// Heading, degrees magnetic (converted when the device sends true and a position is known).
    public var headingMagnetic: Double?
    public var indicatedAirspeedKt: Double?
    public var trueAirspeedKt: Double?
    public var timestamp: Date

    public init(rollDegrees: Double?, pitchDegrees: Double?, headingTrue: Double?, headingMagnetic: Double?,
                indicatedAirspeedKt: Double?, trueAirspeedKt: Double?, timestamp: Date) {
        self.rollDegrees = rollDegrees
        self.pitchDegrees = pitchDegrees
        self.headingTrue = headingTrue
        self.headingMagnetic = headingMagnetic
        self.indicatedAirspeedKt = indicatedAirspeedKt
        self.trueAirspeedKt = trueAirspeedKt
        self.timestamp = timestamp
    }
}

/// Something the feed decoder extracted from a receiver's data.
public enum TrafficFeedEvent: Hashable, Sendable {
    /// Ownship position from the receiver's GPS (GDL 90 ownship report or NMEA RMC/GGA),
    /// with the own 24-bit address when the receiver reports it.
    case ownshipFix(PositionFix, address: UInt32?)
    /// A positioned target (GDL 90 traffic report).
    case traffic(TrafficTarget)
    /// A target without position (GDL 90 report with no valid position).
    case bearinglessTraffic(TrafficBearinglessTarget)
    /// A FLARM PFLAA report (relative to ownship; `TrafficPicture` places it).
    case flarmTraffic(FLARMTrafficReport, receivedAt: Date)
    /// A FLARM PFLAU status / alarm.
    case flarmStatus(FLARMStatus, receivedAt: Date)
    /// External AHRS attitude.
    case attitude(TrafficAttitude)
    /// A GDL 90 heartbeat (device alive; GPS/UAT status).
    case gdl90Heartbeat(GDL90Heartbeat, receivedAt: Date)
    /// The receiver identified itself (ForeFlight ID message).
    case deviceIdentified(GDL90ForeFlightDeviceID)
    /// Height above terrain from the receiver, ft.
    case heightAboveTerrain(feet: Int, receivedAt: Date)
}

/// One decoder for everything a cockpit receiver sends: GDL 90 datagrams (UDP) and
/// NMEA/FLARM text streams (TCP). It turns bytes into `TrafficFeedEvent`s that
/// `TrafficPicture.apply(_:)` consumes, and builds ownship fixes from the receiver's GPS.
///
/// Geometric altitude: the GDL 90 specification defines the ownship geometric altitude as
/// height above the WGS-84 ellipsoid. With `.automatic` the datum declared in a ForeFlight
/// ID message is used, otherwise the ellipsoid is assumed and `geoidSeparationFt` is
/// subtracted to obtain MSL. The default separation (148 ft ≈ 45 m) is a typical value for
/// Belgium (EGM96 geoid ≈ 43–47 m there); it is an approximation.
public struct TrafficFeedDecoder: Sendable {
    public enum GeometricAltitudeDatum: Hashable, Sendable {
        /// Use the ForeFlight ID capability bit when received, else assume the ellipsoid.
        case automatic
        case ellipsoid
        case meanSeaLevel
    }

    /// NMEA counters for a diagnostics screen.
    public struct NMEAStatistics: Hashable, Sendable {
        public var sentences = 0
        public var checksumErrors = 0
        /// Lines that were not NMEA sentences.
        public var unparsedLines = 0
        /// Valid sentences of types the decoder does not use.
        public var unsupportedSentences = 0
        public init() {}
    }

    public struct Configuration: Sendable {
        public var geometricAltitudeDatum: GeometricAltitudeDatum = .automatic
        /// Geoid height above the ellipsoid used for HAE → MSL, ft.
        public var geoidSeparationFt: Double = 148
        /// Oldest Ownship Geometric Altitude message merged into an ownship fix, s.
        public var geometricAltitudeMaximumAge: TimeInterval = 3
        /// Drop GDL 90 ownship reports while the last heartbeat says the GPS position is invalid.
        public var requiresValidGPSInHeartbeat = true
        public var nmeaChecksumPolicy: NMEASentence.ChecksumPolicy = .validateIfPresent
        public var positionTracker = NMEAPositionTracker.Configuration()
        /// Model for magnetic ↔ true conversions (magnetic headings in reports and AHRS).
        public var magneticModel: any MagneticModel = MagneticVariation.defaultModel
        public init() {}
    }

    public var configuration: Configuration
    public private(set) var gdl90: GDL90Decoder
    public private(set) var lineBuffer: NMEALineBuffer
    public private(set) var positionTracker: NMEAPositionTracker
    public private(set) var nmeaStatistics = NMEAStatistics()
    /// The last GDL 90 heartbeat and its receive time.
    public private(set) var lastHeartbeat: GDL90Heartbeat?
    public private(set) var lastHeartbeatAt: Date?
    /// The receiver's ForeFlight identity, once received.
    public private(set) var deviceIdentity: GDL90ForeFlightDeviceID?
    /// The last ownship fix produced (from either protocol).
    public private(set) var lastOwnshipFix: PositionFix?
    /// The last FLARM status.
    public private(set) var lastFLARMStatus: FLARMStatus?

    private var geometricAltitudeFt: Double?
    private var geometricAltitudeVFOM: Int?
    private var geometricAltitudeAt: Date?

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        gdl90 = GDL90Decoder()
        lineBuffer = NMEALineBuffer()
        positionTracker = NMEAPositionTracker(configuration: configuration.positionTracker)
    }

    /// True when a GDL 90 heartbeat arrived within `seconds` (receiver connected).
    public func isGDL90Alive(at now: Date, within seconds: TimeInterval = 3) -> Bool {
        guard let t = lastHeartbeatAt else { return false }
        return now.timeIntervalSince(t) <= seconds
    }

    // MARK: - Ingest

    /// Decodes one UDP datagram (or stream chunk) of GDL 90 data.
    public mutating func ingestGDL90<C: Sequence>(_ bytes: C, receivedAt: Date) -> [TrafficFeedEvent] where C.Element == UInt8 {
        gdl90.decode(bytes).flatMap { process($0, receivedAt: receivedAt) }
    }

    /// Decodes a chunk of an NMEA/FLARM byte stream (partial lines are kept).
    public mutating func ingestNMEA<C: Sequence>(_ bytes: C, receivedAt: Date) -> [TrafficFeedEvent] where C.Element == UInt8 {
        lineBuffer.append(bytes).flatMap { ingestNMEALine($0, receivedAt: receivedAt) }
    }

    /// Decodes one NMEA line.
    public mutating func ingestNMEALine(_ line: String, receivedAt: Date) -> [TrafficFeedEvent] {
        guard let sentence = NMEASentence.parse(line) else {
            nmeaStatistics.unparsedLines += 1
            return []
        }
        guard sentence.isAcceptable(under: configuration.nmeaChecksumPolicy) else {
            nmeaStatistics.checksumErrors += 1
            return []
        }
        nmeaStatistics.sentences += 1
        return process(sentence, receivedAt: receivedAt)
    }

    /// Drops partial data and protocol state (after a reconnect). Counters are kept.
    public mutating func reset() {
        gdl90.reset()
        lineBuffer.reset()
        positionTracker.reset()
        lastHeartbeat = nil
        lastHeartbeatAt = nil
        geometricAltitudeFt = nil
        geometricAltitudeAt = nil
        geometricAltitudeVFOM = nil
    }

    // MARK: - GDL 90

    /// Turns one decoded GDL 90 message into events.
    public mutating func process(_ message: GDL90Message, receivedAt: Date) -> [TrafficFeedEvent] {
        switch message {
        case .heartbeat(let h):
            lastHeartbeat = h
            lastHeartbeatAt = receivedAt
            return [.gdl90Heartbeat(h, receivedAt: receivedAt)]
        case .ownshipReport(let report):
            guard let fix = ownshipFix(from: report, receivedAt: receivedAt) else { return [] }
            lastOwnshipFix = fix
            let address: UInt32? = report.address != 0 && report.addressType == .adsbICAO ? report.address : nil
            return [.ownshipFix(fix, address: address)]
        case .ownshipGeometricAltitude(let g):
            geometricAltitudeFt = Double(g.altitudeFt)
            geometricAltitudeVFOM = g.verticalFigureOfMeritMeters
            geometricAltitudeAt = receivedAt
            return []
        case .trafficReport(let report):
            if report.hasValidPosition {
                return [.traffic(report.trafficTarget(receivedAt: receivedAt, magneticModel: configuration.magneticModel))]
            }
            return [.bearinglessTraffic(report.bearinglessTarget(receivedAt: receivedAt))]
        case .heightAboveTerrain(let h):
            guard let ft = h.heightFt else { return [] }
            return [.heightAboveTerrain(feet: ft, receivedAt: receivedAt)]
        case .foreFlightDeviceID(let id):
            deviceIdentity = id
            return [.deviceIdentified(id)]
        case .foreFlightAHRS(let ahrs):
            return [.attitude(attitude(from: ahrs, receivedAt: receivedAt))]
        case .ignored, .unknown:
            return []
        }
    }

    /// MSL altitude from the last geometric altitude message, honouring the datum setting.
    public func geometricAltitudeMSLFt(at now: Date) -> Double? {
        guard let ft = geometricAltitudeFt, let at = geometricAltitudeAt,
              now.timeIntervalSince(at) <= configuration.geometricAltitudeMaximumAge else { return nil }
        let datum: GeometricAltitudeDatum
        switch configuration.geometricAltitudeDatum {
        case .automatic:
            datum = deviceIdentity?.geometricAltitudeDatum == .meanSeaLevel ? .meanSeaLevel : .ellipsoid
        case let d: datum = d
        }
        return datum == .ellipsoid ? ft - configuration.geoidSeparationFt : ft
    }

    private func ownshipFix(from report: GDL90TargetReport, receivedAt: Date) -> PositionFix? {
        guard report.hasValidPosition else { return nil }
        if configuration.requiresValidGPSInHeartbeat, let h = lastHeartbeat, !h.gpsPositionValid { return nil }
        var verticalAccuracy: Double?
        if let vfom = geometricAltitudeVFOM, geometricAltitudeMSLFt(at: receivedAt) != nil { verticalAccuracy = Double(vfom) }
        return PositionFix(timestamp: receivedAt, coordinate: report.coordinate,
                           altitudeFt: geometricAltitudeMSLFt(at: receivedAt),
                           pressureAltitudeFt: report.pressureAltitudeFt.map(Double.init),
                           groundSpeedKt: report.horizontalVelocityKt.map(Double.init),
                           trackTrue: report.trackTrue(magneticModel: configuration.magneticModel, date: receivedAt),
                           verticalSpeedFpm: report.verticalVelocityFpm.map(Double.init),
                           horizontalAccuracyM: Self.horizontalAccuracyBound(nacp: report.nacp),
                           verticalAccuracyM: verticalAccuracy, source: .externalGPS)
    }

    private func attitude(from ahrs: GDL90ForeFlightAHRS, receivedAt: Date) -> TrafficAttitude {
        var headingTrue: Double?, headingMagnetic: Double?
        if let h = ahrs.headingDegrees {
            if ahrs.headingIsMagnetic { headingMagnetic = h } else { headingTrue = h }
            if let position = lastOwnshipFix?.coordinate ?? positionTracker.lastFix?.coordinate {
                headingTrue = ahrs.headingTrue(at: position, date: receivedAt, model: configuration.magneticModel)
                headingMagnetic = ahrs.headingMagnetic(at: position, date: receivedAt, model: configuration.magneticModel)
            }
        }
        return TrafficAttitude(rollDegrees: ahrs.rollDegrees, pitchDegrees: ahrs.pitchDegrees, headingTrue: headingTrue,
                               headingMagnetic: headingMagnetic, indicatedAirspeedKt: ahrs.indicatedAirspeedKt.map(Double.init),
                               trueAirspeedKt: ahrs.trueAirspeedKt.map(Double.init), timestamp: receivedAt)
    }

    /// Upper bound of the 95 % horizontal position error for a NACp value, metres
    /// (DO-260B/DO-282B NACp table); nil for 0 (unknown) or reserved values.
    public static func horizontalAccuracyBound(nacp: UInt8) -> Double? {
        switch nacp {
        case 1: 18_520
        case 2: 7_408
        case 3: 3_704
        case 4: 1_852
        case 5: 926
        case 6: 555.6
        case 7: 185.2
        case 8: 92.6
        case 9: 30
        case 10: 10
        case 11: 3
        default: nil
        }
    }

    // MARK: - NMEA / FLARM

    /// Turns one NMEA sentence into events.
    public mutating func process(_ sentence: NMEASentence, receivedAt: Date) -> [TrafficFeedEvent] {
        switch sentence.sentenceType {
        case "RMC", "GGA", "PGRMZ":
            guard let fix = positionTracker.update(with: sentence, receivedAt: receivedAt) else { return [] }
            lastOwnshipFix = fix
            return [.ownshipFix(fix, address: nil)]
        case "PFLAU":
            guard let status = FLARMStatus(sentence) else { return [] }
            lastFLARMStatus = status
            return [.flarmStatus(status, receivedAt: receivedAt)]
        case "PFLAA":
            guard let report = FLARMTrafficReport(sentence) else { return [] }
            return [.flarmTraffic(report, receivedAt: receivedAt)]
        default:
            nmeaStatistics.unsupportedSentences += 1
            return []
        }
    }
}
