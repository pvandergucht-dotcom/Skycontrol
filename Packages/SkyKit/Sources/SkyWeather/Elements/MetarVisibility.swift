import Foundation
import SkyCore

/// The eight compass directions used for directional visibility (`1500SW`).
public enum MetarCompassPoint: String, Codable, Hashable, Sendable, CaseIterable {
    case north = "N", northEast = "NE", east = "E", southEast = "SE"
    case south = "S", southWest = "SW", west = "W", northWest = "NW"

    /// Central bearing of the direction, degrees true.
    public var degreesTrue: Double {
        switch self {
        case .north: 0
        case .northEast: 45
        case .east: 90
        case .southEast: 135
        case .south: 180
        case .southWest: 225
        case .west: 270
        case .northWest: 315
        }
    }

    /// "south-west".
    public var name: String {
        switch self {
        case .north: "north"
        case .northEast: "north-east"
        case .east: "east"
        case .southEast: "south-east"
        case .south: "south"
        case .southWest: "south-west"
        case .west: "west"
        case .northWest: "north-west"
        }
    }
}

/// A directional (minimum) visibility group such as `1500SW`.
public struct MetarDirectionalVisibility: Codable, Hashable, Sendable {
    /// Visibility in metres.
    public var metres: Double
    /// Direction of the minimum visibility, if given.
    public var direction: MetarCompassPoint?
    /// The group as it appeared in the report.
    public var code: String

    /// Creates a value from already-decoded components.
    public init(metres: Double, direction: MetarCompassPoint? = nil, code: String = "") {
        self.metres = metres
        self.direction = direction
        self.code = code
    }

    /// Parses `1500SW`, `0800N`… (four digits followed by a compass point).
    public init?(code: String) {
        let s = code.uppercased()
        guard s.count >= 5, s.count <= 6, let v = s.wxInt(0, 4) else { return nil }
        guard let dir = MetarCompassPoint(rawValue: String(s.dropFirst(4))) else { return nil }
        self.init(metres: Double(v), direction: dir, code: s)
    }

    /// "1500 m to the south-west".
    public var plainLanguage: String {
        let v = MetarVisibility.formatMetres(metres, atLeast: false, lessThan: false)
        if let d = direction { return "\(v) to the \(d.name)" }
        return v
    }
}

/// Prevailing visibility from a METAR/TAF group: `9999`, `4000`, `0800`, `9999NDV`, `////`,
/// or the US statute-mile forms `10SM`, `1 1/2SM`, `M1/4SM`, `P6SM`.
///
/// `9999` means 10 km or more and is stored as 10 000 m with `isAtLeast == true`.
/// CAVOK is a property of `WeatherConditions`, not of this type.
public struct MetarVisibility: Codable, Hashable, Sendable, CustomStringConvertible {
    /// Unit the visibility was reported in.
    public enum ReportedUnit: String, Codable, Hashable, Sendable {
        case metres, statuteMiles, kilometres
    }

    /// Visibility in metres; nil when not observed (`////`).
    public var metres: Double?
    /// "or more" (`9999`, `P6SM`).
    public var isAtLeast: Bool
    /// "less than" (`M1/4SM`, and `0000`, i.e. below 50 m).
    public var isLessThan: Bool
    /// `NDV` — automatic station cannot report directional variations.
    public var noDirectionalVariation: Bool
    /// Unit as reported.
    public var reportedUnit: ReportedUnit
    /// Original value in statute miles for US-style reports.
    public var statuteMiles: Double?
    /// Minimum (directional) visibility reported alongside, e.g. `1500SW`.
    public var minimum: MetarDirectionalVisibility?
    /// The group as it appeared in the report.
    public var code: String

    /// Creates a value from already-decoded components.
    public init(metres: Double?, isAtLeast: Bool = false, isLessThan: Bool = false, noDirectionalVariation: Bool = false,
                reportedUnit: ReportedUnit = .metres, statuteMiles: Double? = nil,
                minimum: MetarDirectionalVisibility? = nil, code: String = "") {
        self.metres = metres
        self.isAtLeast = isAtLeast
        self.isLessThan = isLessThan
        self.noDirectionalVariation = noDirectionalVariation
        self.reportedUnit = reportedUnit
        self.statuteMiles = statuteMiles
        self.minimum = minimum
        self.code = code
    }

    /// 10 km or more (what CAVOK implies).
    public static let tenKilometresOrMore = MetarVisibility(metres: 10_000, isAtLeast: true, code: "9999")

    /// Parses a visibility group (metric, kilometre or statute-mile form, including
    /// the two-part `1 1/2SM`). Directional groups (`1500SW`) are not prevailing
    /// visibility — use `MetarDirectionalVisibility(code:)` for those.
    public init?(code: String) {
        let s = code.uppercased().trimmingCharacters(in: .whitespaces)
        if let v = Self.parseMetric(s) { self = v; return }
        if let v = Self.parseKilometres(s) { self = v; return }
        if let v = Self.parseStatuteMiles(s) { self = v; return }
        return nil
    }

    /// `9999`, `0800`, `9999NDV`, `////`, `////NDV`.
    static func parseMetric(_ s: String) -> MetarVisibility? {
        var body = Substring(s)
        var ndv = false
        if body.hasSuffix("NDV") { ndv = true; body = body.dropLast(3) }
        guard body.count == 4 else { return nil }
        if body.wxIsSlashes {
            return MetarVisibility(metres: nil, noDirectionalVariation: ndv, code: s)
        }
        guard body.wxIsDigits, let v = Int(body) else { return nil }
        return MetarVisibility(metres: v == 9999 ? 10_000 : Double(v), isAtLeast: v == 9999, isLessThan: v == 0,
                               noDirectionalVariation: ndv, code: s)
    }

    /// `10KM`, `5KM` (used outside Europe/ICAO standard practice; accepted for leniency).
    static func parseKilometres(_ s: String) -> MetarVisibility? {
        guard s.hasSuffix("KM") else { return nil }
        let n = s.dropLast(2)
        guard (1...2).contains(n.count), n.wxIsDigits, let v = Int(n) else { return nil }
        return MetarVisibility(metres: Double(v) * 1000, isAtLeast: v >= 10, reportedUnit: .kilometres, code: s)
    }

    /// `10SM`, `P6SM`, `M1/4SM`, `1/2SM`, `1 1/2SM`.
    static func parseStatuteMiles(_ s: String) -> MetarVisibility? {
        guard s.hasSuffix("SM") else { return nil }
        var body = Substring(s.dropLast(2))
        var atLeast = false, lessThan = false
        if body.hasPrefix("P") { atLeast = true; body = body.dropFirst() }
        else if body.hasPrefix("M") { lessThan = true; body = body.dropFirst() }
        let parts = body.split(separator: " ")
        guard !parts.isEmpty, parts.count <= 2 else { return nil }
        var miles = 0.0
        for (i, part) in parts.enumerated() {
            if part.contains("/") {
                // A fraction must be the last part.
                guard i == parts.count - 1 else { return nil }
                let f = part.split(separator: "/", omittingEmptySubsequences: false)
                guard f.count == 2, f[0].wxIsDigits, f[1].wxIsDigits,
                      let num = Int(f[0]), let den = Int(f[1]), den > 0 else { return nil }
                miles += Double(num) / Double(den)
            } else {
                // A whole number must come first.
                guard i == 0, part.wxIsDigits, part.count <= 2, let w = Int(part) else { return nil }
                miles += Double(w)
            }
        }
        return MetarVisibility(metres: miles * UnitConversion.metersPerStatuteMile, isAtLeast: atLeast, isLessThan: lessThan,
                               reportedUnit: .statuteMiles, statuteMiles: miles, code: s)
    }

    /// "10 km or more", "8 km", "4000 m", "less than 50 m".
    static func formatMetres(_ m: Double, atLeast: Bool, lessThan: Bool) -> String {
        if m >= 9_999 || (atLeast && m >= 5_000) {
            let km = m >= 9_999 ? 10 : (m / 1000)
            return "\(wxNumber(km)) km" + (atLeast || m >= 9_999 ? " or more" : "")
        }
        if lessThan && m < 50 { return "less than 50 m" }
        let base = m >= 5_000 ? "\(wxNumber(m / 1000)) km" : "\(wxRoundedInt(m)) m"
        if atLeast { return base + " or more" }
        if lessThan { return "less than " + base }
        return base
    }

    /// Compact text, e.g. "10 km+", "4000 m", "1 1/2 SM".
    public var description: String {
        guard let m = metres else { return "not observed" }
        if reportedUnit == .statuteMiles, let sm = statuteMiles {
            return (isAtLeast ? "P" : isLessThan ? "M" : "") + "\(wxNumber(sm, maxDecimals: 2)) SM"
        }
        return Self.formatMetres(m, atLeast: isAtLeast, lessThan: isLessThan)
    }

    /// Plain English, e.g. "10 km or more", "4000 m, minimum 1500 m to the south-west".
    public var plainLanguage: String {
        var s: String
        if let m = metres {
            if reportedUnit == .statuteMiles, let sm = statuteMiles {
                let q = isAtLeast ? "more than " : isLessThan ? "less than " : ""
                s = q + "\(wxNumber(sm, maxDecimals: 2)) statute miles (about \(wxRoundedInt(m)) m)"
            } else {
                s = Self.formatMetres(m, atLeast: isAtLeast, lessThan: isLessThan)
            }
        } else {
            s = "Not observed"
        }
        if let min = minimum { s += ", minimum \(min.plainLanguage)" }
        if noDirectionalVariation { s += " (no directional variation available)" }
        return s
    }
}

/// A runway visual range group: `R25L/0600U`, `R07/P2000`, `R07/0400V0800D`, `R04/2000V3000FT`.
public struct MetarRunwayVisualRange: Codable, Hashable, Sendable {
    /// RVR tendency over the last 10 minutes.
    public enum Tendency: String, Codable, Hashable, Sendable, CaseIterable {
        case upward = "U", downward = "D", noChange = "N"

        /// "increasing", "decreasing", "no change".
        public var plainLanguage: String {
            switch self {
            case .upward: "increasing"
            case .downward: "decreasing"
            case .noChange: "no change"
            }
        }
    }

    /// Value qualifiers: `P` above the highest / `M` below the lowest assessable value.
    public enum Qualifier: String, Codable, Hashable, Sendable, CaseIterable {
        case above = "P", below = "M"
    }

    /// Runway designator, e.g. "25L".
    public var runway: String
    /// RVR (or the lower bound of a variable RVR) in metres; nil when not available.
    public var metres: Double?
    /// Qualifier of `metres` (`P`/`M`).
    public var qualifier: Qualifier?
    /// Upper bound of a variable RVR (`V0800`) in metres.
    public var variableMaximumMetres: Double?
    /// Qualifier of `variableMaximumMetres`.
    public var variableMaximumQualifier: Qualifier?
    /// Tendency (`U`/`D`/`N`), if reported.
    public var tendency: Tendency?
    /// True when the group was in feet (US practice); values are converted to metres.
    public var reportedInFeet: Bool
    /// The group as it appeared in the report.
    public var code: String

    /// Creates a value from already-decoded components.
    public init(runway: String, metres: Double?, qualifier: Qualifier? = nil, variableMaximumMetres: Double? = nil,
                variableMaximumQualifier: Qualifier? = nil, tendency: Tendency? = nil, reportedInFeet: Bool = false,
                code: String = "") {
        self.runway = runway
        self.metres = metres
        self.qualifier = qualifier
        self.variableMaximumMetres = variableMaximumMetres
        self.variableMaximumQualifier = variableMaximumQualifier
        self.tendency = tendency
        self.reportedInFeet = reportedInFeet
        self.code = code
    }

    /// Parses an RVR group. Returns nil for runway-state groups (`R25L/290045`) and other text.
    public init?(code: String) {
        let s = code.uppercased()
        guard s.hasPrefix("R"), let slash = s.firstIndex(of: "/") else { return nil }
        let runway = String(s[s.index(after: s.startIndex)..<slash])
        guard Self.isRunwayDesignator(runway) else { return nil }
        var value = Substring(s[s.index(after: slash)...])
        var feet = false
        var tendency: Tendency?
        if value.hasSuffix("FT") { feet = true; value = value.dropLast(2) }
        if let last = value.last, let t = Tendency(rawValue: String(last)), value.count > 1 {
            tendency = t
            value = value.dropLast()
        }
        if value.wxIsSlashes {
            // `////` = RVR not available, `/////` = value and tendency not available. Six slashes
            // (`R25L//////`) is a runway-state group with every element missing, not an RVR.
            if value.count == 5 { value = value.dropLast() }
            guard value.count == 4 else { return nil }
            self.init(runway: runway, metres: nil, tendency: tendency, reportedInFeet: feet, code: s)
            return
        }
        // Separator before the tendency in the US form `R04/2000V3000FT/U`.
        if value.hasSuffix("/") { value = value.dropLast() }
        if value.hasSuffix("FT") { feet = true; value = value.dropLast(2) }
        guard !value.isEmpty else { return nil }
        let parts = value.split(separator: "V", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        guard let low = Self.parseValue(parts[0], feet: feet) else { return nil }
        var high: (Double, Qualifier?)?
        if parts.count == 2 {
            guard let h = Self.parseValue(parts[1], feet: feet) else { return nil }
            high = h
        }
        self.init(runway: runway, metres: low.0, qualifier: low.1, variableMaximumMetres: high?.0,
                  variableMaximumQualifier: high?.1, tendency: tendency, reportedInFeet: feet, code: s)
    }

    static func isRunwayDesignator(_ s: String) -> Bool {
        guard s.count == 2 || s.count == 3, let n = s.wxInt(0, 2), n <= 88 else { return false }
        if s.count == 3 { return ["L", "C", "R"].contains(s.last ?? " ") }
        return true
    }

    private static func parseValue(_ s: Substring, feet: Bool) -> (Double, Qualifier?)? {
        var t = s
        var q: Qualifier?
        if let f = t.first, let qq = Qualifier(rawValue: String(f)) { q = qq; t = t.dropFirst() }
        guard (3...4).contains(t.count), t.wxIsDigits, let v = Int(t) else { return nil }
        let metres = feet ? UnitConversion.feetToMeters(Double(v)) : Double(v)
        return (metres, q)
    }

    /// Plain English, e.g. "RWY 25L: 600 m, increasing", "RWY 07: more than 2000 m".
    public var plainLanguage: String {
        func value(_ m: Double, _ q: Qualifier?) -> String {
            let n = "\(wxRoundedInt(m)) m"
            switch q {
            case .above: return "more than " + n
            case .below: return "less than " + n
            case nil: return n
            }
        }
        var s = "RWY \(runway): "
        if let m = metres {
            if let hi = variableMaximumMetres {
                s += "varying from \(value(m, qualifier)) to \(value(hi, variableMaximumQualifier))"
            } else {
                s += value(m, qualifier)
            }
        } else {
            s += "not available"
        }
        if let t = tendency { s += ", \(t.plainLanguage)" }
        return s
    }
}
