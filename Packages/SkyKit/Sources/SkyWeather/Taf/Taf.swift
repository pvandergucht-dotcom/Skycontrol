import Foundation
import SkyCore

/// The change indicator of a TAF change group.
public enum TafChangeIndicator: String, Codable, Hashable, Sendable, CaseIterable {
    /// `FMddhhmm` — conditions change completely and permanently at the time given.
    case from = "FM"
    /// `BECMG ddhh/ddhh` — a gradual, permanent change during the period.
    case becoming = "BECMG"
    /// `TEMPO ddhh/ddhh` — temporary fluctuations (each < 1 h, in total < half the period).
    case temporary = "TEMPO"
    /// `PROB30/PROB40 ddhh/ddhh` — probability of the alternative conditions.
    case probability = "PROB"
    /// `PROB30/PROB40 TEMPO ddhh/ddhh` — probability of temporary fluctuations.
    case probabilityTemporary = "PROB TEMPO"

    /// True for groups that describe possible variations rather than the prevailing forecast.
    public var isVariation: Bool { self == .temporary || self == .probability || self == .probabilityTemporary }

    /// "From", "Becoming", "Temporarily", "Probability", "Probability, temporarily".
    public var name: String {
        switch self {
        case .from: "From"
        case .becoming: "Becoming"
        case .temporary: "Temporarily"
        case .probability: "Probability"
        case .probabilityTemporary: "Probability, temporarily"
        }
    }
}

/// One TAF change group (`FM…`, `BECMG…`, `TEMPO…`, `PROB30 …`, `PROB40 TEMPO …`).
public struct TafChangeGroup: Codable, Hashable, Sendable, Identifiable {
    /// Index of the group within its TAF.
    public var id: Int
    /// Kind of change.
    public var indicator: TafChangeIndicator
    /// 30 or 40 for PROB groups.
    public var probabilityPercent: Int?
    /// Start of the period (FM time for `FM` groups).
    public var start: Date?
    /// End of the period. Nil for `FM` groups (they last until the next `FM` or the end of validity).
    public var end: Date?
    /// Only the elements given in the group.
    public var conditions: WeatherConditions
    /// The group as it appeared in the report.
    public var code: String

    /// Creates a value from already-decoded components.
    public init(id: Int, indicator: TafChangeIndicator, probabilityPercent: Int? = nil, start: Date? = nil,
                end: Date? = nil, conditions: WeatherConditions = .init(), code: String = "") {
        self.id = id
        self.indicator = indicator
        self.probabilityPercent = probabilityPercent
        self.start = start
        self.end = end
        self.conditions = conditions
        self.code = code
    }

    /// True when `date` falls in the group's period (start inclusive, end exclusive).
    public func covers(_ date: Date) -> Bool {
        guard let s = start, s <= date else { return false }
        if let e = end { return date < e }
        return true
    }

    /// "Temporarily", "Becoming", "From", "30 % probability", "40 % probability, temporarily".
    public var label: String {
        switch indicator {
        case .from, .becoming, .temporary: return indicator.name
        case .probability: return "\(probabilityPercent ?? 0) % probability"
        case .probabilityTemporary: return "\(probabilityPercent ?? 0) % probability, temporarily"
        }
    }

    /// "15 Dec 16:00 – 22:00 UTC" (just the start time for `FM` groups).
    public var periodDescription: String {
        if indicator == .from { return start.map { WeatherTime.display($0) } ?? "time unknown" }
        return WeatherTime.displayPeriod(start, end)
    }

    /// "Temporarily 15 Dec 16:00 – 22:00 UTC", "30 % probability 16 Dec 00:00 – 06:00 UTC".
    public var title: String { label + " " + periodDescription }

    /// Title and the decoded elements of the group.
    public var plainLanguage: String { title + ": " + conditions.plainLanguageSummary }
}

/// A forecast maximum (`TX`) or minimum (`TN`) temperature group, e.g. `TX10/1514Z`.
public struct TafTemperatureForecast: Codable, Hashable, Sendable {
    /// Maximum or minimum.
    public enum Kind: String, Codable, Hashable, Sendable, CaseIterable {
        case maximum = "TX", minimum = "TN"
    }

    /// Maximum (`TX`) or minimum (`TN`).
    public var kind: Kind
    /// Forecast temperature, °C.
    public var temperatureC: Double
    /// Time the extreme is expected.
    public var time: Date?
    /// The group as it appeared in the report.
    public var code: String

    /// Creates a value from already-decoded components.
    public init(kind: Kind, temperatureC: Double, time: Date? = nil, code: String = "") {
        self.kind = kind
        self.temperatureC = temperatureC
        self.time = time
        self.code = code
    }

    /// "Maximum 10 °C at 15 Dec 14:00 UTC".
    public var plainLanguage: String {
        var s = (kind == .maximum ? "Maximum " : "Minimum ") + "\(wxNumber(temperatureC)) °C"
        if let t = time { s += " at \(WeatherTime.display(t))" }
        return s
    }
}

/// A decoded TAF (terminal aerodrome forecast).
///
/// Parse with `Taf.parse(_:referenceDate:)`; query with `forecast(at:)`, `timeline(from:to:)`
/// and `worstFlightCategory(from:to:)`.
public struct Taf: Codable, Hashable, Sendable, Identifiable {
    /// Stable identity: station + raw text.
    public var id: String { station + "|" + raw }

    /// The forecast as received (whitespace-normalised, without the trailing `=`).
    public var raw: String
    /// ICAO location indicator.
    public var station: String
    /// `AMD` — amended forecast.
    public var isAmended: Bool
    /// `COR` — corrected forecast.
    public var isCorrected: Bool
    /// `CNL` — the forecast is cancelled.
    public var isCancelled: Bool
    /// `NIL` — forecast missing.
    public var isNil: Bool
    /// Issue time (UTC).
    public var issueTime: Date?
    /// Start of validity (inclusive).
    public var validFrom: Date?
    /// End of validity (exclusive).
    public var validUntil: Date?
    /// The base (initial) forecast conditions.
    public var base: WeatherConditions
    /// Change groups in report order.
    public var changeGroups: [TafChangeGroup]
    /// `TX`/`TN` groups.
    public var temperatureForecasts: [TafTemperatureForecast]
    /// Everything after `RMK`, raw.
    public var remarks: String?
    /// Groups the parser did not recognise.
    public var unparsedGroups: [String]

    /// Creates a value from already-decoded components.
    public init(raw: String = "", station: String, isAmended: Bool = false, isCorrected: Bool = false,
                isCancelled: Bool = false, isNil: Bool = false, issueTime: Date? = nil, validFrom: Date? = nil,
                validUntil: Date? = nil, base: WeatherConditions = .init(), changeGroups: [TafChangeGroup] = [],
                temperatureForecasts: [TafTemperatureForecast] = [], remarks: String? = nil,
                unparsedGroups: [String] = []) {
        self.raw = raw
        self.station = station
        self.isAmended = isAmended
        self.isCorrected = isCorrected
        self.isCancelled = isCancelled
        self.isNil = isNil
        self.issueTime = issueTime
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.base = base
        self.changeGroups = changeGroups
        self.temperatureForecasts = temperatureForecasts
        self.remarks = remarks
        self.unparsedGroups = unparsedGroups
    }

    /// True when `date` lies within the validity period (start inclusive, end exclusive).
    /// A TAF without a parsed validity is considered valid at any time.
    public func isValid(at date: Date) -> Bool {
        if isNil || isCancelled { return false }
        if let f = validFrom, date < f { return false }
        if let u = validUntil, date >= u { return false }
        return true
    }

    /// Validity length in hours (9, 24 or 30 in Europe).
    public var validityHours: Double? {
        guard let f = validFrom, let u = validUntil else { return nil }
        return u.timeIntervalSince(f) / 3600
    }

    /// True when the TAF has expired at `date`.
    public func isExpired(at date: Date = Date()) -> Bool {
        guard let u = validUntil else { return false }
        return date >= u
    }
}
