import Foundation
import SkyCore

/// A NOTAM number such as `A1234/26`: series letter, sequence number and two-digit year.
public struct NotamIdentifier: Codable, Hashable, Sendable, Comparable, CustomStringConvertible {
    /// Series letter, e.g. "A", "B", "C" (EBBU uses several series).
    public var series: String
    /// Sequence number within the series and year.
    public var number: Int
    /// Two-digit year (26 for 2026).
    public var year: Int

    public init(series: String, number: Int, year: Int) {
        self.series = series.uppercased()
        self.number = number
        self.year = year
    }

    /// Parses `A1234/26`, `a1234/26`, `A 1234/26`, `A12/26`. Returns nil for anything else.
    public init?(_ text: String) {
        let chars = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
        guard let (id, end) = NotamIdentifier.scan(chars, at: 0), end == chars.count else { return nil }
        self = id
    }

    /// "A1234/26".
    public var description: String {
        "\(series)\(String(format: "%04d", number))/\(String(format: "%02d", year))"
    }

    public static func < (lhs: NotamIdentifier, rhs: NotamIdentifier) -> Bool {
        (lhs.year, lhs.series, lhs.number) < (rhs.year, rhs.series, rhs.number)
    }

    /// Scans an identifier starting exactly at `index` of an UPPERCASED character array.
    /// Returns the identifier and the index just after it.
    static func scan(_ c: [Character], at index: Int) -> (NotamIdentifier, Int)? {
        var i = index
        guard let s = c[notamSafe: i], ("A"..."Z").contains(s) else { return nil }
        i += 1
        if c[notamSafe: i] == " " { i += 1 }
        let numStart = i
        while let d = c[notamSafe: i], d.isNotamDigit, i - numStart < 5 { i += 1 }
        guard i > numStart, i - numStart <= 4, let number = NotamTextUtil.int(c[numStart..<i]) else { return nil }
        while c[notamSafe: i] == " " { i += 1 }
        guard c[notamSafe: i] == "/" else { return nil }
        i += 1
        while c[notamSafe: i] == " " { i += 1 }
        let yStart = i
        while let d = c[notamSafe: i], d.isNotamDigit, i - yStart < 3 { i += 1 }
        guard i - yStart == 2, let year = NotamTextUtil.int(c[yStart..<i]) else { return nil }
        if let next = c[notamSafe: i], next.isNotamAlphanumeric { return nil }
        return (NotamIdentifier(series: String(s), number: number, year: year), i)
    }
}

/// NOTAM type from the header: new, replacing an earlier one, or cancelling one.
public enum NotamKind: String, Codable, Sendable, CaseIterable {
    case new = "NOTAMN"
    case replace = "NOTAMR"
    case cancel = "NOTAMC"

    /// "New", "Replacement", "Cancellation".
    public var displayName: String {
        switch self {
        case .new: "New"
        case .replace: "Replacement"
        case .cancel: "Cancellation"
        }
    }
}

/// Q-line traffic field: which flight rules the NOTAM concerns.
public enum NotamTraffic: String, Codable, Sendable, CaseIterable {
    case ifr = "I"
    case vfr = "V"
    case ifrAndVfr = "IV"
    /// Checklist NOTAM (`K`).
    case checklist = "K"

    /// True for `V` and `IV`.
    public var affectsVFR: Bool { self == .vfr || self == .ifrAndVfr }
    /// True for `I` and `IV`.
    public var affectsIFR: Bool { self == .ifr || self == .ifrAndVfr }

    /// "IFR", "VFR", "IFR/VFR", "Checklist".
    public var displayName: String {
        switch self {
        case .ifr: "IFR"
        case .vfr: "VFR"
        case .ifrAndVfr: "IFR/VFR"
        case .checklist: "Checklist"
        }
    }

    /// Lenient parse: "IV", "VI", "I", "V", "K".
    public init?(code: String) {
        let s = Set(code.uppercased().filter { !$0.isWhitespace })
        if s == ["I", "V"] { self = .ifrAndVfr } else if s == ["I"] { self = .ifr } else if s == ["V"] { self = .vfr } else if s == ["K"] { self = .checklist } else { return nil }
    }
}

/// Q-line purpose letters (N, B, O, M, K).
public struct NotamPurpose: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// `N` — selected for the immediate attention of aircraft operators.
    public static let immediateAttention = NotamPurpose(rawValue: 1 << 0)
    /// `B` — selected for entry in pre-flight information bulletins.
    public static let bulletin = NotamPurpose(rawValue: 1 << 1)
    /// `O` — concerns flight operations.
    public static let operational = NotamPurpose(rawValue: 1 << 2)
    /// `M` — miscellaneous, not normally briefed but available on request.
    public static let miscellaneous = NotamPurpose(rawValue: 1 << 3)
    /// `K` — checklist.
    public static let checklist = NotamPurpose(rawValue: 1 << 4)

    private static let letterTable: [(Character, NotamPurpose)] = [
        ("N", .immediateAttention), ("B", .bulletin), ("O", .operational), ("M", .miscellaneous), ("K", .checklist),
    ]

    /// Parses letters such as "NBO"; returns nil if any letter is not a purpose letter.
    public init?(letters: String) {
        var p = NotamPurpose()
        let l = letters.uppercased().filter { !$0.isWhitespace }
        guard !l.isEmpty else { return nil }
        for ch in l {
            guard let entry = Self.letterTable.first(where: { $0.0 == ch }) else { return nil }
            p.insert(entry.1)
        }
        self = p
    }

    /// Canonical letters, e.g. "NBO".
    public var letters: String { String(Self.letterTable.filter { contains($0.1) }.map(\.0)) }
}

/// Q-line scope letters (A aerodrome, E en-route, W navigation warning, K checklist).
public struct NotamScope: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// `A` — aerodrome.
    public static let aerodrome = NotamScope(rawValue: 1 << 0)
    /// `E` — en-route information.
    public static let enRoute = NotamScope(rawValue: 1 << 1)
    /// `W` — navigation warning.
    public static let navigationWarning = NotamScope(rawValue: 1 << 2)
    /// `K` — checklist.
    public static let checklist = NotamScope(rawValue: 1 << 3)

    private static let letterTable: [(Character, NotamScope)] = [
        ("A", .aerodrome), ("E", .enRoute), ("W", .navigationWarning), ("K", .checklist),
    ]

    /// Parses letters such as "AE", "AW", "W"; returns nil if any letter is not a scope letter.
    public init?(letters: String) {
        var s = NotamScope()
        let l = letters.uppercased().filter { !$0.isWhitespace }
        guard !l.isEmpty else { return nil }
        for ch in l {
            guard let entry = Self.letterTable.first(where: { $0.0 == ch }) else { return nil }
            s.insert(entry.1)
        }
        self = s
    }

    /// Canonical letters, e.g. "AE".
    public var letters: String { String(Self.letterTable.filter { contains($0.1) }.map(\.0)) }
}

/// The decoded Q-line: `Q) EBBU/QWPLW/IV/BO/W/000/095/5059N00508E002`.
public struct NotamQLine: Codable, Hashable, Sendable {
    /// FIR of the NOTAM, e.g. "EBBU" (Brussels FIR).
    public var fir: String?
    /// The five-letter NOTAM code, e.g. "QRTCA".
    public var code: String?
    public var traffic: NotamTraffic?
    public var purpose: NotamPurpose
    public var scope: NotamScope
    /// Lower limit as a flight level (000 = surface).
    public var lowerFL: Int?
    /// Upper limit as a flight level (999 = unlimited).
    public var upperFL: Int?
    /// Approximate centre of influence (minute precision).
    public var center: Coordinate?
    /// Radius of influence in NM (999 = whole FIR / not specific).
    public var radiusNM: Double?
    /// The Q-line text as received (after the `Q)` marker).
    public var raw: String

    public init(fir: String? = nil, code: String? = nil, traffic: NotamTraffic? = nil, purpose: NotamPurpose = [],
                scope: NotamScope = [], lowerFL: Int? = nil, upperFL: Int? = nil, center: Coordinate? = nil,
                radiusNM: Double? = nil, raw: String = "") {
        self.fir = fir
        self.code = code
        self.traffic = traffic
        self.purpose = purpose
        self.scope = scope
        self.lowerFL = lowerFL
        self.upperFL = upperFL
        self.center = center
        self.radiusNM = radiusNM
        self.raw = raw
    }

    /// Second and third letters of the code ("RT" in "QRTCA").
    public var subjectCode: String? {
        guard let c = code, c.count >= 3 else { return nil }
        return String(Array(c)[1...2])
    }

    /// Fourth and fifth letters of the code ("CA" in "QRTCA").
    public var conditionCode: String? {
        guard let c = code, c.count >= 5 else { return nil }
        return String(Array(c)[3...4])
    }

    /// True when the radius is missing or 999 NM (a FIR-wide or non-specific NOTAM).
    public var isFIRWide: Bool { center == nil || (radiusNM ?? 999) >= 999 }

    /// Vertical band from the Q-line flight levels (000 → GND, 999 → UNL).
    public var verticalBand: VerticalBand? {
        guard lowerFL != nil || upperFL != nil else { return nil }
        return VerticalBand(lower: Self.limit(forFL: lowerFL ?? 0), upper: Self.limit(forFL: upperFL ?? 999))
    }

    static func limit(forFL fl: Int) -> VerticalLimit {
        if fl <= 0 { return .ground }
        if fl >= 999 { return .unlimited }
        return .flightLevel(Double(fl))
    }

    /// Re-encoded canonical Q-line, e.g. `EBBU/QRTCA/IV/BO/W/000/045/5054N00429E005`.
    public var canonicalText: String {
        let coord = center.map { CoordinateFormat.icaoMinutes($0) } ?? ""
        let radius = radiusNM.map { String(format: "%03d", Int($0.rounded())) } ?? ""
        return [fir ?? "", code ?? "", traffic?.rawValue ?? "", purpose.letters, scope.letters,
                lowerFL.map { String(format: "%03d", $0) } ?? "", upperFL.map { String(format: "%03d", $0) } ?? "",
                coord + radius].joined(separator: "/")
    }
}

/// Something the parser could not read cleanly. The NOTAM is still returned.
public struct NotamParseIssue: Codable, Hashable, Sendable, CustomStringConvertible {
    /// The kind of problem.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case missingHeader, invalidReference, missingQLine, incompleteQLine, missingLocation
        case missingStart, invalidStart, missingEnd, invalidEnd, endBeforeStart, missingText, unrecognisedLimit
    }

    public var kind: Kind
    /// Human-readable explanation including the offending text.
    public var detail: String

    public init(_ kind: Kind, _ detail: String) {
        self.kind = kind
        self.detail = detail
    }

    public var description: String { detail }
}

/// One ICAO-format NOTAM (header, Q-line and items A–G).
///
/// Time fields are UTC. Values are kept as published; decoded and derived
/// information (Q-code text, readable text, geometry, schedule, category) is
/// provided by computed properties and the other SkyNotam types.
public struct Notam: Identifiable, Codable, Hashable, Sendable {
    /// NOTAM number, e.g. `A1234/26`. Nil when the header was missing.
    public var identifier: NotamIdentifier?
    public var kind: NotamKind
    /// For NOTAMR / NOTAMC: the NOTAM being replaced or cancelled.
    public var referencedIdentifier: NotamIdentifier?
    public var qLine: NotamQLine?
    /// Item A: ICAO location indicators (aerodromes or FIRs). May hold several.
    public var locations: [String]
    /// Item B: start of validity (UTC).
    public var validFrom: Date?
    /// Item C: end of validity (UTC). Nil when permanent or not given.
    public var validUntil: Date?
    /// Item C was `PERM`.
    public var isPermanent: Bool
    /// Item C ended with `EST` (estimated — the NOTAM stays in force until replaced or cancelled).
    public var isEndEstimated: Bool
    /// Item D: schedule text, e.g. "MON-FRI 0800-1600".
    public var schedule: String?
    /// Item E: the NOTAM text (uppercase, whitespace normalised, line breaks kept).
    public var text: String
    /// Item F: lower limit text, e.g. "GND".
    public var lowerLimitText: String?
    /// Item G: upper limit text, e.g. "FL095".
    public var upperLimitText: String?
    /// The NOTAM exactly as it was given to the parser.
    public var raw: String
    /// Problems found while parsing (empty for a clean NOTAM).
    public var parseIssues: [NotamParseIssue]

    public init(identifier: NotamIdentifier? = nil, kind: NotamKind = .new, referencedIdentifier: NotamIdentifier? = nil,
                qLine: NotamQLine? = nil, locations: [String] = [], validFrom: Date? = nil, validUntil: Date? = nil,
                isPermanent: Bool = false, isEndEstimated: Bool = false, schedule: String? = nil, text: String = "",
                lowerLimitText: String? = nil, upperLimitText: String? = nil, raw: String = "",
                parseIssues: [NotamParseIssue] = []) {
        self.identifier = identifier
        self.kind = kind
        self.referencedIdentifier = referencedIdentifier
        self.qLine = qLine
        self.locations = locations
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.isPermanent = isPermanent
        self.isEndEstimated = isEndEstimated
        self.schedule = schedule
        self.text = text
        self.lowerLimitText = lowerLimitText
        self.upperLimitText = upperLimitText
        self.raw = raw
        self.parseIssues = parseIssues
    }

    /// The FIR or first location that issued the NOTAM ("EBBU").
    public var issuer: String? { qLine?.fir ?? locations.first }

    /// Stable unique key: `"EBBU A1234/26"`, `"A1234/26"` without a FIR, or a
    /// hash of the raw text when there is no NOTAM number.
    public var id: String {
        if let identifier {
            if let issuer { return "\(issuer) \(identifier)" }
            return identifier.description
        }
        return "NOTAM-\(NotamTextUtil.stableHash(raw.isEmpty ? text : raw))"
    }

    /// "A1234/26" or "—" when unknown.
    public var identifierText: String { identifier?.description ?? "—" }

    /// "A1234/26 NOTAMR A1200/26".
    public var headerText: String {
        var s = "\(identifierText) \(kind.rawValue)"
        if let r = referencedIdentifier { s += " \(r)" }
        return s
    }

    /// Item A joined: "EBAW", "EBBR EBAW".
    public var locationsText: String { locations.joined(separator: " ") }

    /// True when `other` is the NOTAM this one replaces or cancels: same number
    /// from the same State.
    ///
    /// NOTAM numbers are allocated by the issuing NOTAM office, which may serve
    /// several FIRs (Brussels EBBU and EBUR), and a NOTAMC is sometimes passed on
    /// without its Q-line, so its issuer is then an aerodrome of item A. The ICAO
    /// nationality letters of the issuers (`EB`, `EH`, `LF` …) are therefore compared.
    public func references(_ other: Notam) -> Bool {
        guard kind != .new, let ref = referencedIdentifier, let otherID = other.identifier, ref == otherID else { return false }
        if let a = issuer, let b = other.issuer, a.count >= 2, b.count >= 2 { return a.prefix(2) == b.prefix(2) }
        return true
    }

    /// Reconstructed ICAO text with one item per line.
    public var formattedText: String {
        var lines = ["(\(headerText)"]
        if let q = qLine { lines.append("Q) \(q.raw.isEmpty ? q.canonicalText : q.raw)") }
        var abc = ""
        if !locations.isEmpty { abc += "A) \(locationsText) " }
        if let b = validFrom { abc += "B) \(Self.itemDate(b)) " }
        if isPermanent { abc += "C) PERM" } else if let c = validUntil { abc += "C) \(Self.itemDate(c))\(isEndEstimated ? " EST" : "")" }
        if !abc.isEmpty { lines.append(abc.trimmingCharacters(in: .whitespaces)) }
        if let d = schedule, !d.isEmpty { lines.append("D) \(d)") }
        lines.append("E) \(text)")
        var fg = ""
        if let f = lowerLimitText { fg += "F) \(f) " }
        if let g = upperLimitText { fg += "G) \(g)" }
        if !fg.isEmpty { lines.append(fg.trimmingCharacters(in: .whitespaces)) }
        lines[lines.count - 1] += ")"
        return lines.joined(separator: "\n")
    }

    /// `yyMMddHHmm` for a date (UTC).
    static func itemDate(_ date: Date) -> String {
        let c = NotamUTC.components(date)
        return String(format: "%02d%02d%02d%02d%02d", (c.year ?? 2000) % 100, c.month ?? 1, c.day ?? 1, c.hour ?? 0, c.minute ?? 0)
    }
}
