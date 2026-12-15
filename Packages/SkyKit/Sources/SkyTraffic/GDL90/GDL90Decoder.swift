import Foundation
import SkyCore

/// Why a GDL 90 message could not be decoded.
public enum GDL90DecodingError: Error, Hashable, Sendable {
    /// No bytes at all.
    case emptyMessage
    /// The message is shorter than its type requires.
    case truncated(messageID: UInt8, expectedLength: Int, actualLength: Int)
    /// A complete frame failed un-stuffing or its FCS did not match.
    case invalidFrame
}

/// Decodes GDL 90 data from a UDP socket (SkyEcho, Stratux, PilotAware-compatible and
/// other receivers usually broadcast on port 4000) or any byte stream.
///
/// Feed every datagram/chunk to `decode(_:)`; the decoder keeps partial frames between
/// calls and keeps counters for a diagnostics screen. Unsupported standard messages
/// (FIS-B uplink, pass-through reports) are returned as `.ignored` and vendor messages as
/// `.unknown`, never as errors.
public struct GDL90Decoder: Hashable, Sendable {
    /// Decoder counters (framing counters included).
    public struct Statistics: Hashable, Sendable {
        public var framing = GDL90FrameSplitter.Statistics()
        /// Messages decoded into a typed value.
        public var decodedMessages = 0
        /// Standard messages deliberately not decoded (uplink, basic/long reports, init).
        public var ignoredMessages = 0
        /// Unknown or vendor-specific message IDs.
        public var unknownMessages = 0
        /// Messages with a valid FCS but an impossible length.
        public var decodingErrors = 0
        public init() {}
    }

    private var splitter: GDL90FrameSplitter
    private var counters = Statistics()

    public init(maximumFrameLength: Int = 2048) {
        splitter = GDL90FrameSplitter(maximumFrameLength: maximumFrameLength)
    }

    public var statistics: Statistics {
        var s = counters
        s.framing = splitter.statistics
        return s
    }

    /// Decodes every complete message in `bytes`, keeping incomplete trailing data.
    public mutating func decode<C: Sequence>(_ bytes: C) -> [GDL90Message] where C.Element == UInt8 {
        var result: [GDL90Message] = []
        for message in splitter.append(bytes) {
            do {
                let decoded = try Self.decodeMessage(message)
                switch decoded {
                case .ignored: counters.ignoredMessages += 1
                case .unknown: counters.unknownMessages += 1
                default: counters.decodedMessages += 1
                }
                result.append(decoded)
            } catch {
                counters.decodingErrors += 1
            }
        }
        return result
    }

    /// Drops partial data (after a reconnect). Counters are kept.
    public mutating func reset() { splitter.reset() }

    /// Clears all counters.
    public mutating func resetStatistics() {
        counters = Statistics()
        splitter.resetStatistics()
    }

    /// Decodes all valid messages in one self-contained buffer (e.g. one UDP datagram).
    public static func messages<C: Sequence>(in bytes: C) -> [GDL90Message] where C.Element == UInt8 {
        var decoder = GDL90Decoder()
        return decoder.decode(bytes)
    }

    /// Decodes one complete frame (flags optional) after checking its FCS.
    public static func decodeFrame(_ frame: [UInt8]) throws(GDL90DecodingError) -> GDL90Message {
        guard let message = GDL90Framing.message(fromFrame: frame) else { throw .invalidFrame }
        return try decodeMessage(message)
    }

    /// Decodes one un-stuffed message (message ID first, FCS removed).
    public static func decodeMessage(_ bytes: [UInt8]) throws(GDL90DecodingError) -> GDL90Message {
        guard let id = bytes.first else { throw .emptyMessage }
        let r = GDL90ByteReader(bytes)
        func require(_ length: Int) throws(GDL90DecodingError) {
            if bytes.count < length { throw .truncated(messageID: id, expectedLength: length, actualLength: bytes.count) }
        }
        switch GDL90MessageID(rawValue: id) {
        case .heartbeat:
            try require(7)
            return .heartbeat(decodeHeartbeat(r))
        case .ownshipReport:
            try require(28)
            return .ownshipReport(decodeTargetReport(r))
        case .trafficReport:
            try require(28)
            return .trafficReport(decodeTargetReport(r))
        case .ownshipGeometricAltitude:
            try require(5)
            let metrics = r.uint16(at: 3)
            let vfom = Int(metrics & 0x7FFF)
            return .ownshipGeometricAltitude(GDL90OwnshipGeometricAltitude(
                altitudeFt: Int(r.int16(at: 1)) * 5,
                verticalWarning: metrics & 0x8000 != 0,
                verticalFigureOfMeritMeters: vfom == 0x7FFF ? nil : vfom))
        case .heightAboveTerrain:
            try require(3)
            let raw = r.uint16(at: 1)
            return .heightAboveTerrain(GDL90HeightAboveTerrain(heightFt: raw == 0x8000 ? nil : Int(Int16(bitPattern: raw))))
        case .foreFlightExtension:
            try require(2)
            switch r.byte(1) {
            case 0x00:
                try require(39)
                return .foreFlightDeviceID(decodeForeFlightID(r))
            case 0x01:
                try require(12)
                return .foreFlightAHRS(decodeForeFlightAHRS(r))
            default:
                return .unknown(messageID: id, bytes: bytes)
            }
        case .initialization, .uplinkData, .basicReport, .longReport:
            return .ignored(messageID: id, length: bytes.count)
        case nil:
            return .unknown(messageID: id, bytes: bytes)
        }
    }

    // MARK: - Message decoders

    private static func decodeHeartbeat(_ r: GDL90ByteReader) -> GDL90Heartbeat {
        let s1 = r.byte(1), s2 = r.byte(2)
        let timestamp = (UInt32(s2 & 0x80) << 9) | UInt32(r.byte(3)) | (UInt32(r.byte(4)) << 8)
        let uplinks = Int(r.byte(5) >> 3)
        let basicLong = (Int(r.byte(5) & 0x03) << 8) | Int(r.byte(6))
        return GDL90Heartbeat(gpsPositionValid: s1 & 0x80 != 0, maintenanceRequired: s1 & 0x40 != 0,
                              identActive: s1 & 0x20 != 0, ownshipAnonymousAddress: s1 & 0x10 != 0,
                              gpsBatteryLow: s1 & 0x08 != 0, ratcs: s1 & 0x04 != 0, uatInitialized: s1 & 0x01 != 0,
                              csaRequested: s2 & 0x40 != 0, csaNotAvailable: s2 & 0x20 != 0, utcOK: s2 & 0x01 != 0,
                              timestampSeconds: timestamp, uplinkMessageCount: uplinks,
                              basicAndLongMessageCount: basicLong)
    }

    private static func decodeTargetReport(_ r: GDL90ByteReader) -> GDL90TargetReport {
        let alertStatus = r.byte(1) >> 4
        let addressType = GDL90TargetReport.AddressType(code: r.byte(1) & 0x0F)
        let address = r.uint24(at: 2)
        let latitude = Double(GDL90ByteReader.signed24(r.uint24(at: 5))) * 180.0 / 8_388_608.0
        let longitude = Double(GDL90ByteReader.signed24(r.uint24(at: 8))) * 180.0 / 8_388_608.0
        let altitudeRaw = (Int(r.byte(11)) << 4) | Int(r.byte(12) >> 4)
        let misc = r.byte(12) & 0x0F
        let horizontalRaw = (Int(r.byte(14)) << 4) | Int(r.byte(15) >> 4)
        let verticalRaw = (Int(r.byte(15) & 0x0F) << 8) | Int(r.byte(16))
        let trackType = GDL90TargetReport.TrackType(rawValue: misc & 0x03) ?? .notValid
        let callsignBytes = (19..<27).map { r.byte($0) }
        let callsign = String(decoding: callsignBytes.filter { $0 >= 0x20 && $0 < 0x7F }, as: UTF8.self)
            .trimmingCharacters(in: .whitespaces)
        return GDL90TargetReport(
            trafficAlert: alertStatus == 1,
            addressType: addressType,
            address: address,
            latitude: latitude,
            longitude: longitude,
            pressureAltitudeFt: altitudeRaw == 0xFFF ? nil : altitudeRaw * 25 - 1000,
            trackType: trackType,
            isExtrapolated: misc & 0x04 != 0,
            isAirborne: misc & 0x08 != 0,
            nic: r.byte(13) >> 4,
            nacp: r.byte(13) & 0x0F,
            horizontalVelocityKt: horizontalRaw == 0xFFF ? nil : horizontalRaw,
            verticalVelocityFpm: decodeVerticalVelocity(verticalRaw),
            trackDegrees: trackType == .notValid ? nil : Double(r.byte(17)) * 360.0 / 256.0,
            emitterCategory: GDL90EmitterCategory(code: r.byte(18)),
            callsign: callsign,
            emergencyCode: TrafficEmergencyCode(code: r.byte(27) >> 4))
    }

    /// 12-bit signed × 64 ft/min; 0x800 = no data; 0x1FF…0x7FF and 0x801…0xE01 are reserved.
    private static func decodeVerticalVelocity(_ raw: Int) -> Int? {
        guard raw != 0x800 else { return nil }
        let signed = raw & 0x800 != 0 ? raw - 0x1000 : raw
        guard abs(signed) <= 0x1FE else { return nil }
        return signed * 64
    }

    private static func decodeForeFlightID(_ r: GDL90ByteReader) -> GDL90ForeFlightDeviceID {
        var serial: UInt64 = 0
        for i in 3..<11 { serial = (serial << 8) | UInt64(r.byte(i)) }
        return GDL90ForeFlightDeviceID(
            version: r.byte(2),
            serialNumber: serial == UInt64.max ? nil : serial,
            name: r.nulTerminatedString(from: 11, length: 8),
            longName: r.nulTerminatedString(from: 19, length: 16),
            capabilitiesMask: r.uint32(at: 35))
    }

    private static func decodeForeFlightAHRS(_ r: GDL90ByteReader) -> GDL90ForeFlightAHRS {
        let rollRaw = r.uint16(at: 2), pitchRaw = r.uint16(at: 4), headingRaw = r.uint16(at: 6)
        let iasRaw = r.uint16(at: 8), tasRaw = r.uint16(at: 10)
        var heading: Double?
        if headingRaw != 0xFFFF {
            let fifteen = Int(headingRaw & 0x7FFF)
            let signed = fifteen & 0x4000 != 0 ? fifteen - 0x8000 : fifteen
            heading = Double(signed) / 10
        }
        return GDL90ForeFlightAHRS(
            rollDegrees: rollRaw == 0x7FFF ? nil : Double(Int16(bitPattern: rollRaw)) / 10,
            pitchDegrees: pitchRaw == 0x7FFF ? nil : Double(Int16(bitPattern: pitchRaw)) / 10,
            headingDegrees: heading,
            headingIsMagnetic: headingRaw != 0xFFFF && headingRaw & 0x8000 != 0,
            indicatedAirspeedKt: iasRaw == 0xFFFF ? nil : Int(iasRaw),
            trueAirspeedKt: tasRaw == 0xFFFF ? nil : Int(tasRaw))
    }
}

/// Bounds-checked big-endian reads (out-of-range bytes read as 0, never trap).
struct GDL90ByteReader {
    let bytes: [UInt8]
    init(_ bytes: [UInt8]) { self.bytes = bytes }

    func byte(_ i: Int) -> UInt8 { bytes.indices.contains(i) ? bytes[i] : 0 }
    func uint16(at i: Int) -> UInt16 { (UInt16(byte(i)) << 8) | UInt16(byte(i + 1)) }
    func int16(at i: Int) -> Int16 { Int16(bitPattern: uint16(at: i)) }
    func uint24(at i: Int) -> UInt32 { (UInt32(byte(i)) << 16) | (UInt32(byte(i + 1)) << 8) | UInt32(byte(i + 2)) }
    func uint32(at i: Int) -> UInt32 { (UInt32(uint16(at: i)) << 16) | UInt32(uint16(at: i + 2)) }

    func nulTerminatedString(from start: Int, length: Int) -> String {
        var raw: [UInt8] = []
        for i in start..<(start + length) {
            let b = byte(i)
            if b == 0 { break }
            raw.append(b)
        }
        return String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func signed24(_ v: UInt32) -> Int32 {
        let masked = Int32(bitPattern: v & 0xFF_FFFF)
        return masked & 0x80_0000 != 0 ? masked - 0x100_0000 : masked
    }
}
