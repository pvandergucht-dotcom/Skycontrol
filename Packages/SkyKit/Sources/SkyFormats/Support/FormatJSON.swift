import Foundation

/// A decoded JSON value with lenient accessors, used by the GeoJSON and openAIP readers.
/// Accessors convert between closely related shapes ("118.700" ↔ 118.7, 0/1 ↔ false/true)
/// because real-world feeds are not always consistent.
enum FormatJSON: Sendable, Hashable, Decodable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([FormatJSON])
    case object([String: FormatJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let d = try? c.decode(Double.self) { self = .number(d); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([FormatJSON].self) { self = .array(a); return }
        if let o = try? c.decode([String: FormatJSON].self) { self = .object(o); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value")
    }

    /// Parses JSON bytes (UTF-8, BOM tolerated).
    static func parse(_ data: Data) throws -> FormatJSON {
        var d = data
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { d = d.dropFirst(3) }
        return try JSONDecoder().decode(FormatJSON.self, from: Data(d))
    }

    subscript(key: String) -> FormatJSON? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    /// First present, non-null value among several candidate keys.
    func first(_ keys: String...) -> FormatJSON? {
        guard case .object(let o) = self else { return nil }
        for k in keys { if let v = o[k], v != .null { return v } }
        // Case-insensitive fallback.
        let lowered = Set(keys.map { $0.lowercased() })
        for (k, v) in o where lowered.contains(k.lowercased()) && v != .null { return v }
        return nil
    }

    subscript(index: Int) -> FormatJSON? {
        if case .array(let a) = self, a.indices.contains(index) { return a[index] }
        return nil
    }

    var double: Double? {
        switch self {
        case .number(let d): return d.isFinite ? d : nil
        case .string(let s): return FormatText.double(s)
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }

    var int: Int? {
        guard let d = double, d.rounded() == d, abs(d) < 1e15 else { return nil }
        return Int(d)
    }

    /// String value; numbers are rendered without trailing zeros.
    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let d): return FormatText.number(d, maxDecimals: 6)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    /// Non-empty trimmed string.
    var text: String? { FormatText.nonEmpty(string) }

    var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let d): return d != 0
        case .string(let s):
            switch s.lowercased() {
            case "true", "yes", "y", "1": return true
            case "false", "no", "n", "0": return false
            default: return nil
            }
        default: return nil
        }
    }

    var array: [FormatJSON]? {
        if case .array(let a) = self { return a }
        return nil
    }

    var object: [String: FormatJSON]? {
        if case .object(let o) = self { return o }
        return nil
    }

    var isNull: Bool { self == .null }
}

/// JSON output with ordered keys and stable number formatting.
enum FormatJSONOut: Sendable {
    case null
    case bool(Bool)
    case number(Double, decimals: Int)
    case int(Int)
    case string(String)
    case array([FormatJSONOut])
    case object([(String, FormatJSONOut)])

    static func num(_ v: Double, _ decimals: Int = 6) -> FormatJSONOut { .number(v, decimals: decimals) }

    static func optionalString(_ s: String?) -> FormatJSONOut { s.map { .string($0) } ?? .null }

    static func optionalNumber(_ v: Double?, _ decimals: Int = 6) -> FormatJSONOut {
        v.map { .number($0, decimals: decimals) } ?? .null
    }

    /// Renders the value. `pretty` uses two-space indentation but keeps number
    /// arrays (coordinates) on one line so files stay readable.
    func render(pretty: Bool) -> String {
        var out = ""
        write(into: &out, pretty: pretty, level: 0)
        return out
    }

    private var isScalarArray: Bool {
        guard case .array(let items) = self else { return false }
        return items.allSatisfy {
            switch $0 {
            case .number, .int, .null, .bool: return true
            case .array: return $0.isScalarArray
            default: return false
            }
        }
    }

    private func write(into out: inout String, pretty: Bool, level: Int) {
        let nl = pretty ? "\n" : ""
        let ind = pretty ? String(repeating: "  ", count: level + 1) : ""
        let indClose = pretty ? String(repeating: "  ", count: level) : ""
        switch self {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .number(let v, let decimals): out += v.isFinite ? FormatText.number(v, maxDecimals: decimals) : "null"
        case .int(let i): out += String(i)
        case .string(let s): out += Self.quote(s)
        case .array(let items):
            if items.isEmpty { out += "[]"; return }
            if !pretty || isScalarArray {
                out += "["
                for (i, item) in items.enumerated() {
                    if i > 0 { out += pretty ? ", " : "," }
                    // Only scalars / scalar arrays reach here when pretty, so no newlines are emitted.
                    item.write(into: &out, pretty: pretty, level: 0)
                }
                out += "]"
                return
            }
            out += "[" + nl
            for (i, item) in items.enumerated() {
                out += ind
                item.write(into: &out, pretty: pretty, level: level + 1)
                out += (i < items.count - 1 ? "," : "") + nl
            }
            out += indClose + "]"
        case .object(let pairs):
            if pairs.isEmpty { out += "{}"; return }
            out += "{" + nl
            for (i, pair) in pairs.enumerated() {
                out += ind + Self.quote(pair.0) + (pretty ? ": " : ":")
                pair.1.write(into: &out, pretty: pretty, level: level + 1)
                out += (i < pairs.count - 1 ? "," : "") + nl
            }
            out += indClose + "}"
        }
    }

    static func quote(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if scalar.value < 0x20 {
                    let hex = String(scalar.value, radix: 16)
                    out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }
}
