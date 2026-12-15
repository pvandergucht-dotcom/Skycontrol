import Foundation

/// The GDL 90 frame check sequence (FCS): a CRC-16-CCITT computed exactly as in the
/// Garmin *GDL 90 Data Interface Specification* (560-1058-00 Rev A, §2.2.3).
///
/// The specification's reference routine is table driven (polynomial 0x1021, initial
/// value 0) and folds each data byte in with
/// `crc = table[crc >> 8] ^ (crc << 8) ^ byte`. Note that this is **not** the textbook
/// CRC-16/XMODEM formulation (which indexes the table with `(crc >> 8) ^ byte`); both use
/// the same table but give different results. This implementation follows the GDL 90
/// document and reproduces its example heartbeat
/// (`7E 00 81 41 DB D0 08 02 B3 8B 7E` → FCS 0x8BB3, sent LSB first).
public enum GDL90CRC {
    /// Generator polynomial x¹⁶ + x¹² + x⁵ + 1.
    public static let polynomial: UInt16 = 0x1021

    /// The 256-entry lookup table, generated like the specification's `crcInit()`.
    public static let table: [UInt16] = (0..<256).map { index in
        var crc = UInt16(index) << 8
        for _ in 0..<8 {
            crc = (crc << 1) ^ ((crc & 0x8000) != 0 ? polynomial : 0)
        }
        return crc
    }

    /// The FCS of `bytes` (message ID and message data, before byte stuffing).
    public static func checksum<C: Sequence>(_ bytes: C) -> UInt16 where C.Element == UInt8 {
        var crc: UInt16 = 0
        for byte in bytes {
            crc = table[Int(crc >> 8)] ^ (crc << 8) ^ UInt16(byte)
        }
        return crc
    }
}

/// GDL 90 asynchronous HDLC-style framing: `0x7E | message | FCS (LSB, MSB) | 0x7E`,
/// with any 0x7D or 0x7E inside the message or FCS escaped as `0x7D, byte ^ 0x20`.
public enum GDL90Framing {
    /// Frame delimiter.
    public static let flagByte: UInt8 = 0x7E
    /// Control-escape byte that precedes a stuffed byte.
    public static let controlEscapeByte: UInt8 = 0x7D
    /// Value XOR-ed into a byte that follows `controlEscapeByte`.
    public static let escapeMask: UInt8 = 0x20

    /// Byte-stuffs `bytes` (escapes 0x7D and 0x7E).
    public static func escape<C: Sequence>(_ bytes: C) -> [UInt8] where C.Element == UInt8 {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.underestimatedCount + 4)
        for byte in bytes {
            if byte == flagByte || byte == controlEscapeByte {
                out.append(controlEscapeByte)
                out.append(byte ^ escapeMask)
            } else {
                out.append(byte)
            }
        }
        return out
    }

    /// Reverses byte stuffing. Returns nil when the input ends with a dangling escape byte.
    /// Any byte following 0x7D is accepted and XOR-ed with 0x20 (lenient decoding).
    public static func unescape<C: Sequence>(_ bytes: C) -> [UInt8]? where C.Element == UInt8 {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.underestimatedCount)
        var escaping = false
        for byte in bytes {
            if escaping {
                out.append(byte ^ escapeMask)
                escaping = false
            } else if byte == controlEscapeByte {
                escaping = true
            } else {
                out.append(byte)
            }
        }
        return escaping ? nil : out
    }

    /// Builds a complete frame (flags included) for a message whose first byte is the message ID.
    public static func frame(message: [UInt8]) -> [UInt8] {
        let crc = GDL90CRC.checksum(message)
        var body = message
        body.append(UInt8(truncatingIfNeeded: crc))
        body.append(UInt8(truncatingIfNeeded: crc >> 8))
        return [flagByte] + escape(body) + [flagByte]
    }

    /// Checks the FCS of an un-stuffed frame body (message + 2 FCS bytes, no flags) and
    /// returns the message bytes without the FCS, or nil when the body is too short or the
    /// FCS does not match.
    public static func verifiedMessage(fromBody body: [UInt8]) -> [UInt8]? {
        guard body.count >= 3 else { return nil }
        let message = Array(body[0..<(body.count - 2)])
        let transmitted = UInt16(body[body.count - 2]) | (UInt16(body[body.count - 1]) << 8)
        return GDL90CRC.checksum(message) == transmitted ? message : nil
    }

    /// Extracts the message (ID first, FCS removed) from one complete frame, with or
    /// without its surrounding flag bytes. Returns nil when the frame is malformed or the
    /// FCS is wrong.
    public static func message(fromFrame frame: [UInt8]) -> [UInt8]? {
        var slice = frame[...]
        while slice.first == flagByte { slice = slice.dropFirst() }
        while slice.last == flagByte { slice = slice.dropLast() }
        guard !slice.contains(flagByte), let body = unescape(slice) else { return nil }
        return verifiedMessage(fromBody: body)
    }
}

/// Splits a byte stream (UDP datagrams or arbitrary TCP/serial chunks) into GDL 90
/// messages. Handles several frames per chunk, frames split across chunks, shared
/// flags between consecutive frames (`7E … 7E 7E … 7E` as well as `7E … 7E … 7E`),
/// leading garbage, dangling escapes and FCS errors. Only messages with a valid FCS
/// are returned.
public struct GDL90FrameSplitter: Hashable, Sendable {
    /// Counters for a diagnostics screen.
    public struct Statistics: Hashable, Sendable {
        /// Frames with a valid FCS.
        public var validFrames = 0
        /// Frames whose FCS did not match.
        public var checksumErrors = 0
        /// Frames that were too short, too long or ended with a dangling escape.
        public var malformedFrames = 0
        /// Bytes received outside any frame (before the first flag) and thrown away.
        public var discardedBytes = 0
        public init() {}
    }

    /// Longest accepted frame body in bytes (stuffed). The largest standard message, the
    /// 436-byte Uplink Data message, needs at most ~880 stuffed bytes; anything longer is
    /// treated as corruption so a missing flag cannot grow the buffer without bound.
    public var maximumFrameLength: Int
    public private(set) var statistics = Statistics()

    private var buffer: [UInt8] = []
    private var insideFrame = false

    public init(maximumFrameLength: Int = 2048) {
        self.maximumFrameLength = max(16, maximumFrameLength)
    }

    /// True while a partial frame is buffered waiting for more bytes.
    public var hasPartialFrame: Bool { insideFrame && !buffer.isEmpty }

    /// Feeds bytes and returns every complete, FCS-valid message (message ID first, FCS
    /// removed) in arrival order. Incomplete trailing data is kept for the next call.
    public mutating func append<C: Sequence>(_ bytes: C) -> [[UInt8]] where C.Element == UInt8 {
        var messages: [[UInt8]] = []
        for byte in bytes {
            if byte == GDL90Framing.flagByte {
                if insideFrame, !buffer.isEmpty, let message = finishFrame() {
                    messages.append(message)
                }
                buffer.removeAll(keepingCapacity: true)
                insideFrame = true
            } else if insideFrame {
                if buffer.count >= maximumFrameLength {
                    statistics.malformedFrames += 1
                    statistics.discardedBytes += buffer.count + 1
                    buffer.removeAll(keepingCapacity: true)
                    insideFrame = false
                } else {
                    buffer.append(byte)
                }
            } else {
                statistics.discardedBytes += 1
            }
        }
        return messages
    }

    /// Splits one self-contained buffer (e.g. a single UDP datagram) without keeping state.
    public static func messages<C: Sequence>(in bytes: C) -> [[UInt8]] where C.Element == UInt8 {
        var splitter = GDL90FrameSplitter()
        return splitter.append(bytes)
    }

    /// Drops any partial frame (e.g. after a reconnect). Statistics are kept.
    public mutating func reset() {
        buffer.removeAll()
        insideFrame = false
    }

    /// Clears the statistics counters.
    public mutating func resetStatistics() { statistics = Statistics() }

    private mutating func finishFrame() -> [UInt8]? {
        guard let body = GDL90Framing.unescape(buffer), body.count >= 3 else {
            statistics.malformedFrames += 1
            return nil
        }
        guard let message = GDL90Framing.verifiedMessage(fromBody: body) else {
            statistics.checksumErrors += 1
            return nil
        }
        statistics.validFrames += 1
        return message
    }
}
