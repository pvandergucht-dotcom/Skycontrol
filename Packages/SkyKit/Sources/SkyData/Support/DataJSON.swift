import Foundation

/// A lenient JSON value used to read external API responses whose field names and
/// types are not guaranteed (aviationweather.gov SIGMETs, autorouter NOTAM rows,
/// Open-Meteo elevation, RainViewer). Every accessor returns nil instead of throwing.
enum DataJSON: Sendable, Hashable, Decodable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([DataJSON])
    case object([String: DataJSON])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }
        if let b = try? container.decode(Bool.self) { self = .bool(b); return }
        if let d = try? container.decode(Double.self) { self = .number(d); return }
        if let s = try? container.decode(String.self) { self = .string(s); return }
        if let a = try? container.decode([DataJSON].self) { self = .array(a); return }
        if let o = try? container.decode([String: DataJSON].self) { self = .object(o); return }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
    }

    /// Parses `data`; throws only when the bytes are not JSON at all.
    static func parse(_ data: Data) throws -> DataJSON {
        try JSONDecoder().decode(DataJSON.self, from: data)
    }

    subscript(key: String) -> DataJSON? {
        guard case .object(let o) = self else { return nil }
        return o[key]
    }

    /// The first present, non-null value among `keys` (case-sensitive, then case-insensitive).
    func first(_ keys: String...) -> DataJSON? { first(keys) }

    func first(_ keys: [String]) -> DataJSON? {
        guard case .object(let o) = self else { return nil }
        for k in keys { if let v = o[k], !v.isNull { return v } }
        let lowered = Dictionary(o.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        for k in keys { if let v = lowered[k.lowercased()], !v.isNull { return v } }
        return nil
    }

    var isNull: Bool { if case .null = self { return true }; return false }

    var object: [String: DataJSON]? { if case .object(let o) = self { return o }; return nil }

    var array: [DataJSON]? { if case .array(let a) = self { return a }; return nil }

    /// Numbers, and strings holding a number (`"12.5"`).
    var double: Double? {
        switch self {
        case .number(let d): return d.isFinite ? d : nil
        case .string(let s):
            let t = s.trimmingCharacters(in: .whitespaces)
            guard let d = Double(t), d.isFinite else { return nil }
            return d
        default: return nil
        }
    }

    /// Whole numbers within `Int` range (rounded); nil for anything else.
    var int: Int? {
        guard let d = double, abs(d) < 9.0e15 else { return nil }
        return Int(d.rounded())
    }

    /// Strings, and numbers/bools rendered as text.
    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let d):
            if d == d.rounded(), abs(d) < 9.0e15 { return String(Int(d)) }
            return String(d)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    /// Non-empty trimmed text.
    var text: String? {
        guard let s = string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }

    /// Booleans, 0/1, and "true"/"false"/"yes"/"no"/"Y"/"N".
    var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let d): return d != 0
        case .string(let s):
            switch s.trimmingCharacters(in: .whitespaces).lowercased() {
            case "true", "yes", "y", "1": return true
            case "false", "no", "n", "0": return false
            default: return nil
            }
        default: return nil
        }
    }
}
