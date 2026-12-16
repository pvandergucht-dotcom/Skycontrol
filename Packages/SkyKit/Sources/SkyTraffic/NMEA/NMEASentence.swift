import Foundation

/// One NMEA 0183 sentence: `$<address>,<field>,…*hh`.
///
/// Parsing is lenient: leading garbage before the last `$`/`!` is skipped, trailing
/// CR/LF and whitespace are ignored, the checksum is optional (its status is recorded)
/// and fields are kept as raw strings.
public struct NMEASentence: Hashable, Sendable, CustomStringConvertible {
    /// Checksum state of a parsed sentence.
    public enum ChecksumStatus: Hashable, Sendable {
        /// The transmitted checksum matches.
        case valid
        /// The transmitted checksum does not match the computed one.
        case mismatch(computed: UInt8, transmitted: UInt8)
        /// No `*hh` suffix (allowed by NMEA for some sentences, common on simple devices).
        case missing
        /// A `*` was present but not followed by two hex digits.
        case unreadable
    }

    /// How strictly checksums are enforced by `init?(line:policy:)`.
    public enum ChecksumPolicy: Hashable, Sendable {
        /// Reject sentences without a valid checksum.
        case require
        /// Reject a wrong checksum, accept a missing one (default).
        case validateIfPresent
        /// Accept anything.
        case ignore
    }

    /// Address field: talker + sentence type ("GPRMC", "GNGGA") or a proprietary address
    /// starting with "P" ("PFLAU", "PGRMZ").
    public var address: String
    /// Data fields after the address (may be empty strings).
    public var fields: [String]
    public var checksumStatus: ChecksumStatus
    /// "$" for normal sentences, "!" for encapsulated ones (e.g. AIS).
    public var startDelimiter: Character

    public init(address: String, fields: [String], checksumStatus: ChecksumStatus = .valid, startDelimiter: Character = "$") {
        self.address = address
        self.fields = fields
        self.checksumStatus = checksumStatus
        self.startDelimiter = startDelimiter
    }

    /// Parses `line` and applies `policy`. Returns nil when the line is not a sentence or
    /// fails the checksum policy.
    public init?(line: String, policy: ChecksumPolicy = .validateIfPresent) {
        guard let parsed = NMEASentence.parse(line), parsed.isAcceptable(under: policy) else { return nil }
        self = parsed
    }

    /// Parses `line` without enforcing any checksum policy (see `checksumStatus`).
    public static func parse(_ line: String) -> NMEASentence? {
        guard let start = line.lastIndex(where: { $0 == "$" || $0 == "!" }) else { return nil }
        let delimiter = line[start]
        var rest = line[line.index(after: start)...]
        while let last = rest.last, last.isWhitespace || last == "\r" || last == "\n" { rest = rest.dropLast() }
        guard !rest.isEmpty else { return nil }

        var body = rest
        var status = ChecksumStatus.missing
        if let star = rest.lastIndex(of: "*") {
            body = rest[..<star]
            let hex = rest[rest.index(after: star)...].trimmingCharacters(in: .whitespaces)
            if hex.count == 2, let transmitted = UInt8(hex, radix: 16) {
                let computed = checksum(of: body)
                status = computed == transmitted ? .valid : .mismatch(computed: computed, transmitted: transmitted)
            } else {
                status = .unreadable
            }
        }
        let parts = body.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard let address = parts.first, (1...10).contains(address.count),
              address.allSatisfy({ ($0.isASCII && $0.isLetter && $0.isUppercase) || ($0.isASCII && $0.isNumber) })
        else { return nil }
        return NMEASentence(address: address, fields: Array(parts.dropFirst()), checksumStatus: status,
                            startDelimiter: delimiter)
    }

    /// XOR of all bytes between the start delimiter and `*`.
    public static func checksum<S: StringProtocol>(of body: S) -> UInt8 {
        body.utf8.reduce(0) { $0 ^ $1 }
    }

    /// Builds a sentence line with checksum, e.g. `$PFLAU,0,1,2,1,0,,0,,,*4C` (no CR/LF).
    public static func line(address: String, fields: [String], startDelimiter: Character = "$") -> String {
        let body = ([address] + fields).joined(separator: ",")
        return "\(startDelimiter)\(body)*\(String(format: "%02X", checksum(of: body)))"
    }

    /// The sentence re-encoded with a correct checksum (no CR/LF).
    public var line: String { Self.line(address: address, fields: fields, startDelimiter: startDelimiter) }

    public var description: String { line }

    /// True for proprietary sentences ("P" + manufacturer code, e.g. PFLAU, PGRMZ).
    public var isProprietary: Bool { address.hasPrefix("P") }

    /// Two-letter talker ("GP", "GN", "GL", "GA", "BD"…), nil for proprietary sentences.
    public var talkerID: String? {
        guard !isProprietary, address.count >= 5 else { return nil }
        return String(address.prefix(address.count - 3))
    }

    /// Sentence type: "RMC", "GGA" for standard sentences; the full address ("PFLAU") for
    /// proprietary ones.
    public var sentenceType: String {
        guard !isProprietary, address.count >= 5 else { return address }
        return String(address.suffix(3))
    }

    public func isAcceptable(under policy: ChecksumPolicy) -> Bool {
        switch (policy, checksumStatus) {
        case (.ignore, _): true
        case (_, .valid): true
        case (.validateIfPresent, .missing): true
        default: false
        }
    }

    /// The raw field at `index`, or nil when absent or empty.
    public func field(_ index: Int) -> String? {
        guard fields.indices.contains(index) else { return nil }
        let f = fields[index].trimmingCharacters(in: .whitespaces)
        return f.isEmpty ? nil : f
    }

    /// The field at `index` as a finite Double.
    public func double(_ index: Int) -> Double? {
        guard let f = field(index), let v = Double(f), v.isFinite else { return nil }
        return v
    }

    /// The field at `index` as an Int (decimal; a decimal fraction is truncated).
    public func int(_ index: Int) -> Int? {
        guard let f = field(index) else { return nil }
        if let v = Int(f) { return v }
        guard let d = Double(f), d.isFinite, abs(d) < 1e15 else { return nil }
        return Int(d)
    }

    /// The field at `index` parsed as hexadecimal.
    public func hex(_ index: Int) -> UInt32? {
        guard let f = field(index), f.count <= 8 else { return nil }
        return UInt32(f, radix: 16)
    }
}

/// Reassembles text lines from a TCP byte stream (FLARM/NMEA servers send arbitrary chunks).
/// Lines end with LF, CR or CR LF; empty lines are skipped; a line longer than
/// `maximumLineLength` is discarded up to its terminator so a stream without newlines
/// cannot grow the buffer without bound. Non-UTF-8 bytes become U+FFFD (the sentence
/// checksum then rejects the line).
public struct NMEALineBuffer: Hashable, Sendable {
    /// NMEA limits sentences to 82 characters; the default leaves room for vendor extensions.
    public var maximumLineLength: Int
    /// Bytes thrown away because a line was too long.
    public private(set) var discardedBytes = 0

    private var pending: [UInt8] = []
    private var discarding = false

    public init(maximumLineLength: Int = 512) {
        self.maximumLineLength = max(16, maximumLineLength)
    }

    /// True while an unterminated line is buffered.
    public var hasPartialLine: Bool { !pending.isEmpty }

    /// Appends bytes and returns the complete lines (without terminators).
    public mutating func append<C: Sequence>(_ bytes: C) -> [String] where C.Element == UInt8 {
        var lines: [String] = []
        for byte in bytes {
            if byte == 0x0A || byte == 0x0D {
                if discarding {
                    discarding = false
                } else if !pending.isEmpty {
                    lines.append(String(decoding: pending, as: UTF8.self))
                }
                pending.removeAll(keepingCapacity: true)
            } else if discarding {
                discardedBytes += 1
            } else if pending.count >= maximumLineLength {
                discardedBytes += pending.count + 1
                pending.removeAll(keepingCapacity: true)
                discarding = true
            } else {
                pending.append(byte)
            }
        }
        return lines
    }

    /// Appends text (convenience for tests and simulators).
    public mutating func append(_ text: String) -> [String] { append(Array(text.utf8)) }

    /// Returns and clears an unterminated trailing line (e.g. when the connection closes).
    public mutating func flush() -> String? {
        defer { pending.removeAll(); discarding = false }
        guard !pending.isEmpty, !discarding else { return nil }
        return String(decoding: pending, as: UTF8.self)
    }

    /// Drops buffered data (after a reconnect).
    public mutating func reset() {
        pending.removeAll()
        discarding = false
    }
}
