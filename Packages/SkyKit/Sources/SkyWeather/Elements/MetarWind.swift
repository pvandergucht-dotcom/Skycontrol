import Foundation
import SkyCore

/// Unit a METAR/TAF wind group was reported in. Speeds are always converted to knots.
public enum MetarWindUnit: String, Codable, Hashable, Sendable, CaseIterable {
    case knots = "KT"
    case metresPerSecond = "MPS"
    case kilometresPerHour = "KMH"

    /// Converts a value in this unit to knots.
    public func toKnots(_ value: Double) -> Double {
        switch self {
        case .knots: value
        case .metresPerSecond: UnitConversion.mpsToKt(value)
        case .kilometresPerHour: UnitConversion.kmhToKt(value)
        }
    }

    /// Display symbol ("kt", "m/s", "km/h").
    public var symbol: String {
        switch self {
        case .knots: "kt"
        case .metresPerSecond: "m/s"
        case .kilometresPerHour: "km/h"
        }
    }
}

/// A surface-wind group from a METAR, SPECI, trend or TAF — `24015G25KT`, `VRB02KT`,
/// `00000KT`, `27008MPS` — with the optional variable sector `210V270`.
///
/// METAR and TAF wind directions are degrees **true** (ATIS and tower winds are magnetic).
/// Speeds are stored in knots whatever unit was reported.
public struct MetarWind: Codable, Hashable, Sendable, CustomStringConvertible {
    /// Direction the wind blows from, degrees true, as reported (10…360; 0 when calm).
    /// `nil` for variable (`VRB`) wind.
    public var directionTrue: Double?
    /// Mean speed in knots.
    public var speedKt: Double
    /// Gust speed in knots.
    public var gustKt: Double?
    /// The speed was reported as "more than" (`P99KT`, `P49MPS`).
    public var speedIsAboveReported: Bool
    /// Start (anticlockwise extreme) of a variable sector `dddVddd`, degrees true.
    public var variableFromTrue: Double?
    /// End (clockwise extreme) of a variable sector `dddVddd`, degrees true.
    public var variableToTrue: Double?
    /// Unit the speed was reported in.
    public var reportedUnit: MetarWindUnit
    /// The group(s) as they appeared in the report.
    public var code: String

    /// Creates a wind from already-decoded values (speeds in knots).
    public init(directionTrue: Double?, speedKt: Double, gustKt: Double? = nil, speedIsAboveReported: Bool = false,
                variableFromTrue: Double? = nil, variableToTrue: Double? = nil,
                reportedUnit: MetarWindUnit = .knots, code: String = "") {
        self.directionTrue = directionTrue
        self.speedKt = max(0, speedKt)
        self.gustKt = gustKt
        self.speedIsAboveReported = speedIsAboveReported
        self.variableFromTrue = variableFromTrue
        self.variableToTrue = variableToTrue
        self.reportedUnit = reportedUnit
        self.code = code
    }

    /// Parses a wind group such as `24015G25KT`, `VRB03KT`, `00000KT`, `270P99KT`,
    /// `05008MPS` or `09020KMH`. Returns nil when the text is not a (complete) wind group.
    public init?(code: String) {
        let s = code.uppercased()
        let unit: MetarWindUnit
        let body: Substring
        if s.hasSuffix("KT") { unit = .knots; body = s.dropLast(2) }
        else if s.hasSuffix("MPS") { unit = .metresPerSecond; body = s.dropLast(3) }
        else if s.hasSuffix("KMH") { unit = .kilometresPerHour; body = s.dropLast(3) }
        else { return nil }
        guard body.count >= 5 else { return nil }
        let dirPart = body.prefix(3)
        var speedPart = body.dropFirst(3)
        let direction: Double?
        if dirPart == "VRB" {
            direction = nil
        } else if dirPart.wxIsDigits, let d = Int(dirPart), d <= 360 {
            direction = Double(d)
        } else {
            return nil
        }
        var gustPart: Substring?
        if let g = speedPart.firstIndex(of: "G") {
            gustPart = speedPart[speedPart.index(after: g)...]
            speedPart = speedPart[..<g]
        }
        guard let (speed, above) = Self.parseSpeed(speedPart) else { return nil }
        var gust: Double?
        if let gp = gustPart {
            guard let (g, _) = Self.parseSpeed(gp) else { return nil }
            gust = unit.toKnots(g)
        }
        self.init(directionTrue: direction, speedKt: unit.toKnots(speed), gustKt: gust, speedIsAboveReported: above,
                  reportedUnit: unit, code: s)
    }

    private static func parseSpeed(_ s: Substring) -> (Double, Bool)? {
        var t = s
        var above = false
        if t.hasPrefix("P") { above = true; t = t.dropFirst() }
        guard (2...3).contains(t.count), t.wxIsDigits, let v = Int(t) else { return nil }
        return (Double(v), above)
    }

    /// Parses a variable-sector group `dddVddd` (e.g. `210V270`).
    static func parseVariableSector(_ token: String) -> (from: Double, to: Double)? {
        guard token.count == 7 else { return nil }
        let chars = Array(token)
        guard chars[3] == "V" else { return nil }
        guard let a = token.wxInt(0, 3), let b = token.wxInt(4, 3), a <= 360, b <= 360 else { return nil }
        return (Double(a), Double(b))
    }

    /// True when reported as variable (`VRB`).
    public var isVariable: Bool { directionTrue == nil }

    /// True for calm wind (`00000KT`).
    public var isCalm: Bool { speedKt < 0.5 && (gustKt ?? 0) < 0.5 }

    /// True when a variable sector (`dddVddd`) was reported.
    public var hasVariableSector: Bool { variableFromTrue != nil && variableToTrue != nil }

    /// The highest speed in the report: the gust if any, otherwise the mean speed.
    public var maximumSpeedKt: Double { max(speedKt, gustKt ?? 0) }

    /// The wind as a SkyCore `Wind` (direction true). Calm wind gives `Wind.calm`;
    /// variable wind with a speed gives nil because its direction is unknown.
    public var wind: Wind? {
        if isCalm { return .calm }
        guard let d = directionTrue else { return nil }
        return Wind(directionTrue: d, speedKt: speedKt, gustKt: gustKt)
    }

    /// Compact form, e.g. `240/15G25`, `VRB/03`, `CALM`, with `V210-270` for a variable sector.
    public var description: String {
        if isCalm { return "CALM" }
        var s: String
        if let d = directionTrue {
            s = String(format: "%03d/%02d", Int(d.rounded()), Int(speedKt.rounded()))
        } else {
            s = String(format: "VRB/%02d", Int(speedKt.rounded()))
        }
        if let g = gustKt { s += String(format: "G%02d", Int(g.rounded())) }
        if let f = variableFromTrue, let t = variableToTrue {
            s += String(format: " V%03d-%03d", Int(f.rounded()), Int(t.rounded()))
        }
        return s
    }

    /// Plain English, e.g. "240° true at 15 kt, gusting 25 kt, varying between 210° and 270°".
    public var plainLanguage: String {
        if isCalm { return "Calm" }
        let speedText = (speedIsAboveReported ? "more than " : "") + "\(Int(speedKt.rounded())) kt"
        var s: String
        if let d = directionTrue {
            s = String(format: "%03d° true at ", Int(d.rounded())) + speedText
        } else {
            s = "Variable at " + speedText
        }
        if let g = gustKt { s += ", gusting \(Int(g.rounded())) kt" }
        if let f = variableFromTrue, let t = variableToTrue {
            s += String(format: ", varying between %03d° and %03d°", Int(f.rounded()), Int(t.rounded()))
        }
        if reportedUnit != .knots {
            s += " (reported in \(reportedUnit.symbol))"
        }
        return s
    }
}
