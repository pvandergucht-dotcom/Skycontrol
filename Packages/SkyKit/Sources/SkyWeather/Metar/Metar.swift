import Foundation
import SkyCore

/// A wind-shear group: `WS R25L`, `WS RWY25L`, `WS ALL RWY`.
public struct MetarWindShear: Codable, Hashable, Sendable {
    /// Runway designator, if a single runway is concerned.
    public var runway: String?
    /// `WS ALL RWY`.
    public var allRunways: Bool
    /// The group as it appeared in the report.
    public var code: String

    /// Creates a value from already-decoded components.
    public init(runway: String? = nil, allRunways: Bool = false, code: String = "") {
        self.runway = runway
        self.allRunways = allRunways
        self.code = code
    }

    /// "Wind shear reported on runway 25L".
    public var plainLanguage: String {
        if allRunways { return "Wind shear reported on all runways" }
        if let r = runway { return "Wind shear reported on runway \(r)" }
        return "Wind shear reported"
    }
}

/// A METAR trend (landing forecast for the next 2 hours): `NOSIG`, `BECMG …`, `TEMPO …`.
public struct MetarTrend: Codable, Hashable, Sendable {
    /// Trend type.
    public enum Kind: String, Codable, Hashable, Sendable, CaseIterable {
        case noSignificantChange = "NOSIG", becoming = "BECMG", temporary = "TEMPO"

        /// "No significant change", "Becoming", "Temporarily".
        public var name: String {
            switch self {
            case .noSignificantChange: "No significant change"
            case .becoming: "Becoming"
            case .temporary: "Temporarily"
            }
        }
    }

    /// Trend type.
    public var kind: Kind
    /// `FMhhmm`.
    public var from: Date?
    /// `TLhhmm`.
    public var until: Date?
    /// `AThhmm`.
    public var at: Date?
    /// Only the elements that change.
    public var conditions: WeatherConditions
    /// The trend as it appeared in the report.
    public var code: String

    /// Creates a value from already-decoded components.
    public init(kind: Kind, from: Date? = nil, until: Date? = nil, at: Date? = nil,
                conditions: WeatherConditions = .init(), code: String = "") {
        self.kind = kind
        self.from = from
        self.until = until
        self.at = at
        self.conditions = conditions
        self.code = code
    }

    /// Plain English, e.g. "Temporarily: visibility 4000 m, moderate rain, broken at 1200 ft".
    public var plainLanguage: String {
        if kind == .noSignificantChange { return "No significant change expected in the next 2 hours" }
        var s = kind.name
        var times: [String] = []
        if let f = from { times.append("from \(WeatherTime.displayTime(f))") }
        if let u = until { times.append("until \(WeatherTime.displayTime(u))") }
        if let a = at { times.append("at \(WeatherTime.displayTime(a))") }
        if !times.isEmpty { s += " " + times.joined(separator: " ") }
        return s + ": " + conditions.plainLanguageSummary
    }
}

/// A decoded METAR or SPECI (aerodrome routine / special weather report).
///
/// Parse with `Metar.parse(_:referenceDate:)`. The parser is lenient: groups it does not
/// understand are kept in `unparsedGroups` instead of failing the whole report.
public struct Metar: Codable, Hashable, Sendable, Identifiable {
    /// Routine (`METAR`) or special (`SPECI`) report.
    public enum ReportType: String, Codable, Hashable, Sendable, CaseIterable {
        case metar = "METAR", speci = "SPECI"
    }

    /// Stable identity: station + raw text.
    public var id: String { station + "|" + raw }

    /// The report as received (whitespace-normalised, without the trailing `=`).
    public var raw: String
    /// METAR or SPECI.
    public var reportType: ReportType
    /// ICAO location indicator, e.g. "EBBR".
    public var station: String
    /// Observation time (UTC).
    public var observationTime: Date?
    /// `AUTO` — fully automatic observation.
    public var isAutomatic: Bool
    /// `COR` / `CCx` — corrected report.
    public var isCorrected: Bool
    /// `NIL` — report missing.
    public var isNil: Bool
    /// Wind, visibility, RVR, weather, cloud and colour state of the observation.
    public var conditions: WeatherConditions
    /// Air temperature, °C.
    public var temperatureC: Double?
    /// Dew point, °C.
    public var dewPointC: Double?
    /// QNH in hPa (converted from inches of mercury when reported as `Axxxx`).
    public var qnhHPa: Double?
    /// Altimeter setting in inHg when reported as `Axxxx` (US style).
    public var altimeterInHg: Double?
    /// Recent weather (`RERA`, `RETSRA`).
    public var recentWeather: [MetarPresentWeather]
    /// Wind-shear groups.
    public var windShear: [MetarWindShear]
    /// Runway state groups (`R25L/290045`, `R/SNOCLO`) kept raw.
    public var runwayStateGroups: [String]
    /// Sea state groups (`W15/S3`) kept raw.
    public var seaStateGroups: [String]
    /// Trend forecasts (`NOSIG`, `BECMG`, `TEMPO`), in report order.
    public var trends: [MetarTrend]
    /// Everything after `RMK`, raw.
    public var remarks: String?
    /// Groups the parser did not recognise.
    public var unparsedGroups: [String]

    /// Creates a value from already-decoded components.
    public init(raw: String = "", reportType: ReportType = .metar, station: String, observationTime: Date? = nil,
                isAutomatic: Bool = false, isCorrected: Bool = false, isNil: Bool = false,
                conditions: WeatherConditions = .init(), temperatureC: Double? = nil, dewPointC: Double? = nil,
                qnhHPa: Double? = nil, altimeterInHg: Double? = nil, recentWeather: [MetarPresentWeather] = [],
                windShear: [MetarWindShear] = [], runwayStateGroups: [String] = [], seaStateGroups: [String] = [],
                trends: [MetarTrend] = [], remarks: String? = nil, unparsedGroups: [String] = []) {
        self.raw = raw
        self.reportType = reportType
        self.station = station
        self.observationTime = observationTime
        self.isAutomatic = isAutomatic
        self.isCorrected = isCorrected
        self.isNil = isNil
        self.conditions = conditions
        self.temperatureC = temperatureC
        self.dewPointC = dewPointC
        self.qnhHPa = qnhHPa
        self.altimeterInHg = altimeterInHg
        self.recentWeather = recentWeather
        self.windShear = windShear
        self.runwayStateGroups = runwayStateGroups
        self.seaStateGroups = seaStateGroups
        self.trends = trends
        self.remarks = remarks
        self.unparsedGroups = unparsedGroups
    }

    // MARK: - Convenience accessors

    /// Surface wind (true).
    public var wind: MetarWind? { conditions.wind }
    /// Prevailing visibility group (nil with CAVOK).
    public var visibility: MetarVisibility? { conditions.visibility }
    /// `CAVOK` reported.
    public var isCAVOK: Bool { conditions.isCAVOK }
    /// Present weather groups.
    public var weather: [MetarPresentWeather] { conditions.weather }
    /// Cloud groups.
    public var clouds: [MetarCloudLayer] { conditions.clouds }
    /// RVR groups.
    public var runwayVisualRanges: [MetarRunwayVisualRange] { conditions.runwayVisualRanges }

    /// Lowest BKN/OVC/VV in ft above aerodrome level; nil when there is no ceiling.
    public var ceilingFt: Double? { conditions.ceilingFt }
    /// Prevailing visibility in metres (10 000 for CAVOK / 9999).
    public var visibilityMetres: Double? { conditions.prevailingVisibilityMetres }
    /// FAA flight category (VFR/MVFR/IFR/LIFR); nil when the visibility is missing.
    public var flightCategory: WeatherFlightCategory? { conditions.flightCategory }
    /// NATO colour code appended by military aerodromes, if any.
    public var reportedNATOColour: NATOColourCode? { conditions.natoColour }
    /// NATO colour state computed from cloud and visibility (approximate).
    public var computedNATOColour: NATOColourState? { conditions.computedNATOColour }

    /// Temperature minus dew point, °C.
    public var temperatureDewPointSpreadC: Double? {
        guard let t = temperatureC, let d = dewPointC else { return nil }
        return t - d
    }

    /// Relative humidity in percent (Magnus formula).
    public var relativeHumidityPercent: Double? {
        guard let t = temperatureC, let d = dewPointC else { return nil }
        func es(_ x: Double) -> Double { exp(17.625 * x / (243.04 + x)) }
        return min(100, max(0, 100 * es(d) / es(t)))
    }

    /// Estimated base of convective cloud from the temperature/dew-point spread (ft AGL).
    public var estimatedConvectiveCloudBaseFtAGL: Double? {
        guard let t = temperatureC, let d = dewPointC else { return nil }
        return Atmosphere.estimatedCloudBaseFtAGL(temperatureC: t, dewPointC: d)
    }

    /// Pressure altitude of an aerodrome at `elevationFt` with this report's QNH.
    public func pressureAltitudeFt(elevationFt: Double) -> Double? {
        guard let q = qnhHPa else { return nil }
        return Atmosphere.pressureAltitudeFt(elevationFt: elevationFt, qnhHPa: q)
    }

    /// Density altitude of an aerodrome at `elevationFt` with this report's QNH and temperature.
    public func densityAltitudeFt(elevationFt: Double) -> Double? {
        guard let pa = pressureAltitudeFt(elevationFt: elevationFt), let t = temperatureC else { return nil }
        return Atmosphere.densityAltitudeFt(pressureAltitudeFt: pa, oatC: t)
    }

    /// Pressure altitude at `airport` (its elevation and this report's QNH).
    public func pressureAltitudeFt(at airport: Airport) -> Double? {
        pressureAltitudeFt(elevationFt: airport.elevationFt)
    }

    /// Density altitude at `airport` (its elevation, this report's QNH and temperature).
    public func densityAltitudeFt(at airport: Airport) -> Double? {
        densityAltitudeFt(elevationFt: airport.elevationFt)
    }

    /// Age of the observation at `date`, seconds.
    public func age(at date: Date = Date()) -> TimeInterval? {
        observationTime.map { date.timeIntervalSince($0) }
    }

    /// True when the observation is older than `maximumAge` (default 90 min) at `date`, its
    /// time is unknown, or it lies more than 1 h in the future (an inconsistent time stamp
    /// cannot be trusted as current).
    public func isOutdated(at date: Date = Date(), maximumAge: TimeInterval = 90 * 60) -> Bool {
        guard let a = age(at: date) else { return true }
        return a > maximumAge || a < -3600
    }

    /// True when a thunderstorm (also in the vicinity) or CB/TCU cloud is reported. Other
    /// hazards (freezing precipitation, squalls…) are in `conditions.hasHazardousWeather`.
    public var hasSignificantConvection: Bool {
        conditions.hasThunderstorm || conditions.hasConvectiveCloud
    }
}
