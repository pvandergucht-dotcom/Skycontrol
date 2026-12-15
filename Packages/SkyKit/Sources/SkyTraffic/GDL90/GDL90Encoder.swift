import Foundation
import SkyCore

/// Encodes GDL 90 messages and frames — the inverse of `GDL90Decoder`. Used by the tests
/// and by the app's simulator to inject synthetic ownship and traffic data. Values are
/// quantised to the message resolution and clamped to the representable range.
public enum GDL90Encoder {
    /// Message bytes (message ID first, no FCS, no stuffing).
    public static func messageBytes(_ message: GDL90Message) -> [UInt8] {
        switch message {
        case .heartbeat(let h): heartbeatBytes(h)
        case .ownshipReport(let r): targetReportBytes(r, messageID: .ownshipReport)
        case .trafficReport(let r): targetReportBytes(r, messageID: .trafficReport)
        case .ownshipGeometricAltitude(let g): geometricAltitudeBytes(g)
        case .heightAboveTerrain(let h): heightAboveTerrainBytes(h)
        case .foreFlightDeviceID(let d): foreFlightIDBytes(d)
        case .foreFlightAHRS(let a): foreFlightAHRSBytes(a)
        case .ignored(let id, let length): [id] + [UInt8](repeating: 0, count: max(0, length - 1))
        case .unknown(let id, let bytes): bytes.isEmpty ? [id] : bytes
        }
    }

    /// A complete frame: flag, stuffed message + FCS, flag.
    public static func frame(_ message: GDL90Message) -> [UInt8] {
        GDL90Framing.frame(message: messageBytes(message))
    }

    /// Several frames back to back, as a receiver puts them in one UDP datagram.
    public static func datagram(_ messages: [GDL90Message]) -> Data {
        Data(messages.flatMap(frame))
    }

    // MARK: - Individual messages

    public static func heartbeatBytes(_ h: GDL90Heartbeat) -> [UInt8] {
        var s1: UInt8 = 0
        if h.gpsPositionValid { s1 |= 0x80 }
        if h.maintenanceRequired { s1 |= 0x40 }
        if h.identActive { s1 |= 0x20 }
        if h.ownshipAnonymousAddress { s1 |= 0x10 }
        if h.gpsBatteryLow { s1 |= 0x08 }
        if h.ratcs { s1 |= 0x04 }
        if h.uatInitialized { s1 |= 0x01 }
        let ts = h.timestampSeconds & 0x1FFFF
        var s2: UInt8 = 0
        if ts & 0x10000 != 0 { s2 |= 0x80 }
        if h.csaRequested { s2 |= 0x40 }
        if h.csaNotAvailable { s2 |= 0x20 }
        if h.utcOK { s2 |= 0x01 }
        let uplinks = UInt8(clamping: max(0, min(31, h.uplinkMessageCount)))
        let basicLong = max(0, min(1023, h.basicAndLongMessageCount))
        return [GDL90MessageID.heartbeat.rawValue, s1, s2,
                UInt8(truncatingIfNeeded: ts), UInt8(truncatingIfNeeded: ts >> 8),
                (uplinks << 3) | UInt8(truncatingIfNeeded: basicLong >> 8), UInt8(truncatingIfNeeded: basicLong)]
    }

    public static func targetReportBytes(_ r: GDL90TargetReport, messageID: GDL90MessageID = .trafficReport) -> [UInt8] {
        var out: [UInt8] = [messageID.rawValue]
        out.append(((r.trafficAlert ? 1 : 0) << 4) | (r.addressType.code & 0x0F))
        appendUInt24(r.address, to: &out)
        appendUInt24(semicircles(r.latitude), to: &out)
        appendUInt24(semicircles(r.longitude), to: &out)
        let altitude: Int
        if let ft = r.pressureAltitudeFt {
            altitude = TrafficMath.clampedInt((Double(ft) + 1000) / 25, 0, 0xFFE)
        } else {
            altitude = 0xFFF
        }
        let trackType: GDL90TargetReport.TrackType = r.trackDegrees == nil ? .notValid : r.trackType
        var misc = trackType.rawValue
        if r.isExtrapolated { misc |= 0x04 }
        if r.isAirborne { misc |= 0x08 }
        out.append(UInt8(truncatingIfNeeded: altitude >> 4))
        out.append(UInt8(truncatingIfNeeded: (altitude & 0x0F) << 4) | misc)
        out.append(((r.nic & 0x0F) << 4) | (r.nacp & 0x0F))
        let horizontal = r.horizontalVelocityKt.map { clamp($0, 0, 0xFFE) } ?? 0xFFF
        let vertical: Int
        if let fpm = r.verticalVelocityFpm {
            vertical = TrafficMath.clampedInt(Double(fpm) / 64, -0x1FE, 0x1FE) & 0xFFF
        } else {
            vertical = 0x800
        }
        out.append(UInt8(truncatingIfNeeded: horizontal >> 4))
        out.append(UInt8(truncatingIfNeeded: (horizontal & 0x0F) << 4) | UInt8(truncatingIfNeeded: vertical >> 8))
        out.append(UInt8(truncatingIfNeeded: vertical))
        if let track = r.trackDegrees, track.isFinite, trackType != .notValid {
            out.append(UInt8(TrafficMath.clampedInt(Geodesy.normalize(track) * 256 / 360, 0, 256) % 256))
        } else {
            out.append(0)
        }
        out.append(r.emitterCategory.code)
        out.append(contentsOf: callsignBytes(r.callsign))
        out.append((r.emergencyCode.code & 0x0F) << 4)
        return out
    }

    public static func geometricAltitudeBytes(_ g: GDL90OwnshipGeometricAltitude) -> [UInt8] {
        let raw = Int16(TrafficMath.clampedInt(Double(g.altitudeFt) / 5, -32768, 32767))
        var metrics: UInt16 = g.verticalFigureOfMeritMeters.map { UInt16(clamp($0, 0, 0x7FFE)) } ?? 0x7FFF
        if g.verticalWarning { metrics |= 0x8000 }
        var out: [UInt8] = [GDL90MessageID.ownshipGeometricAltitude.rawValue]
        appendUInt16(UInt16(bitPattern: raw), to: &out)
        appendUInt16(metrics, to: &out)
        return out
    }

    public static func heightAboveTerrainBytes(_ h: GDL90HeightAboveTerrain) -> [UInt8] {
        var out: [UInt8] = [GDL90MessageID.heightAboveTerrain.rawValue]
        if let ft = h.heightFt {
            appendUInt16(UInt16(bitPattern: Int16(clamp(ft, -32767, 32767))), to: &out)
        } else {
            appendUInt16(0x8000, to: &out)
        }
        return out
    }

    public static func foreFlightIDBytes(_ d: GDL90ForeFlightDeviceID) -> [UInt8] {
        var out: [UInt8] = [GDL90MessageID.foreFlightExtension.rawValue, 0x00, d.version]
        let serial = d.serialNumber ?? UInt64.max
        for shift in stride(from: 56, through: 0, by: -8) { out.append(UInt8(truncatingIfNeeded: serial >> UInt64(shift))) }
        out.append(contentsOf: paddedUTF8(d.name, length: 8))
        out.append(contentsOf: paddedUTF8(d.longName, length: 16))
        appendUInt16(UInt16(truncatingIfNeeded: d.capabilitiesMask >> 16), to: &out)
        appendUInt16(UInt16(truncatingIfNeeded: d.capabilitiesMask), to: &out)
        return out
    }

    public static func foreFlightAHRSBytes(_ a: GDL90ForeFlightAHRS) -> [UInt8] {
        var out: [UInt8] = [GDL90MessageID.foreFlightExtension.rawValue, 0x01]
        func tenths(_ v: Double?, limit: Int) -> UInt16 {
            guard let v, v.isFinite else { return 0x7FFF }
            return UInt16(bitPattern: Int16(TrafficMath.clampedInt(v * 10, -limit, limit)))
        }
        appendUInt16(tenths(a.rollDegrees, limit: 1800), to: &out)
        appendUInt16(tenths(a.pitchDegrees, limit: 1800), to: &out)
        if let h = a.headingDegrees, h.isFinite {
            var raw = UInt16(TrafficMath.clampedInt(Geodesy.normalize(h) * 10, 0, 3600) % 3600)
            if a.headingIsMagnetic { raw |= 0x8000 }
            appendUInt16(raw, to: &out)
        } else {
            appendUInt16(0xFFFF, to: &out)
        }
        appendUInt16(a.indicatedAirspeedKt.map { UInt16(clamp($0, 0, 0xFFFE)) } ?? 0xFFFF, to: &out)
        appendUInt16(a.trueAirspeedKt.map { UInt16(clamp($0, 0, 0xFFFE)) } ?? 0xFFFF, to: &out)
        return out
    }

    // MARK: - Field helpers

    /// Degrees → 24-bit two's-complement semicircles (resolution 180/2²³).
    static func semicircles(_ degrees: Double) -> UInt32 {
        guard degrees.isFinite else { return 0 }
        let raw = TrafficMath.clampedInt(degrees * 8_388_608.0 / 180.0, -0x80_0000, 0x7F_FFFF)
        return UInt32(bitPattern: Int32(raw)) & 0xFF_FFFF
    }

    /// Eight characters, upper-case, only 0–9, A–Z and space (other characters are dropped),
    /// padded with spaces.
    static func callsignBytes(_ callsign: String) -> [UInt8] {
        let allowed = callsign.uppercased().unicodeScalars.compactMap { s -> UInt8? in
            let v = s.value
            if (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || v == 0x20 { return UInt8(v) }
            return nil
        }
        let trimmed = Array(allowed.prefix(8))
        return trimmed + [UInt8](repeating: 0x20, count: 8 - trimmed.count)
    }

    /// UTF-8 truncated at a character boundary to `length` bytes, NUL padded.
    static func paddedUTF8(_ text: String, length: Int) -> [UInt8] {
        var out: [UInt8] = []
        for scalar in text.unicodeScalars {
            let encoded = Array(String(scalar).utf8)
            if out.count + encoded.count > length { break }
            out.append(contentsOf: encoded)
        }
        return out + [UInt8](repeating: 0, count: length - out.count)
    }

    private static func appendUInt16(_ v: UInt16, to out: inout [UInt8]) {
        out.append(UInt8(truncatingIfNeeded: v >> 8))
        out.append(UInt8(truncatingIfNeeded: v))
    }

    private static func appendUInt24(_ v: UInt32, to out: inout [UInt8]) {
        out.append(UInt8(truncatingIfNeeded: v >> 16))
        out.append(UInt8(truncatingIfNeeded: v >> 8))
        out.append(UInt8(truncatingIfNeeded: v))
    }

    private static func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(hi, max(lo, v)) }
}

public extension GDL90Message {
    /// The complete encoded frame of this message.
    var encodedFrame: [UInt8] { GDL90Encoder.frame(self) }
}
