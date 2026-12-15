import Foundation
import SkyCore

/// One labelled line of a plain-language METAR/TAF decode, e.g.
/// `label: "Wind", value: "240° true at 15 kt, gusting 25 kt"`.
///
/// `kind` lets the app localise labels or pick icons; `label` is the English default.
public struct WeatherDecodedLine: Hashable, Sendable, Identifiable {
    /// What the line describes (for localisation and icons).
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        case reportType, station, time, validity, status
        case wind, visibility, runwayVisualRange, weather, clouds
        case temperature, pressure, recentWeather, windShear, runwayState, seaState
        case colourState, trend, changeGroup, temperatureForecast
        case flightCategory, ceiling, remarks, unparsed
    }

    /// Unique within one decode ("wind-3").
    public var id: String
    /// What the line describes.
    public var kind: Kind
    /// English label, e.g. "Wind".
    public var label: String
    /// English plain-language value, first letter capitalised.
    public var value: String

    /// Creates a value from already-decoded components.
    public init(id: String, kind: Kind, label: String, value: String) {
        self.id = id
        self.kind = kind
        self.label = label
        self.value = value
    }
}

/// Builds decode lines with unique ids.
struct WeatherDecodeBuilder {
    private(set) var lines: [WeatherDecodedLine] = []

    mutating func add(_ kind: WeatherDecodedLine.Kind, _ label: String, _ value: String) {
        guard !value.isEmpty else { return }
        lines.append(WeatherDecodedLine(id: "\(kind.rawValue)-\(lines.count)", kind: kind, label: label,
                                        value: value.wxCapitalisedFirst))
    }

    /// Adds the lines describing a set of conditions (wind … colour state).
    mutating func addConditions(_ c: WeatherConditions, labelPrefix: String = "") {
        if let w = c.wind { add(.wind, labelPrefix + "Wind", w.plainLanguage) }
        if c.isCAVOK {
            add(.visibility, labelPrefix + "Visibility",
                "CAVOK — visibility 10 km or more, no cloud below 5000 ft, no cumulonimbus or towering cumulus, no significant weather")
        } else if let v = c.visibility {
            add(.visibility, labelPrefix + "Visibility", v.plainLanguage)
        }
        for r in c.runwayVisualRanges { add(.runwayVisualRange, labelPrefix + "Runway visual range", r.plainLanguage) }
        if c.isNoSignificantWeather { add(.weather, labelPrefix + "Weather", "No significant weather") }
        if !c.weather.isEmpty {
            add(.weather, labelPrefix + "Weather", c.weather.map(\.plainLanguage).joined(separator: "; "))
        }
        if let sc = c.skyClear { add(.clouds, labelPrefix + "Clouds", sc.plainLanguage) }
        if !c.clouds.isEmpty {
            add(.clouds, labelPrefix + "Clouds", c.clouds.map(\.plainLanguage).joined(separator: "; "))
        }
        if let colour = c.natoColour { add(.colourState, labelPrefix + "Colour state", colour.plainLanguage) }
    }
}

extension Metar {
    /// Plain-language decode as labelled lines, in report order, followed by derived values
    /// (ceiling, flight category, computed NATO colour).
    public var decodedLines: [WeatherDecodedLine] {
        var b = WeatherDecodeBuilder()
        var type = reportType == .speci ? "SPECI (special report)" : "METAR (routine report)"
        if isAutomatic { type += ", automatic observation" }
        if isCorrected { type += ", corrected" }
        b.add(.reportType, "Report", type)
        b.add(.station, "Station", station)
        if let t = observationTime { b.add(.time, "Observed", WeatherTime.display(t)) }
        if isNil {
            b.add(.status, "Status", "Report missing (NIL)")
            return b.lines
        }
        b.addConditions(conditions)
        if temperatureC != nil || dewPointC != nil {
            var s = temperatureC.map { "\(wxNumber($0)) °C" } ?? "not reported"
            if let d = dewPointC { s += ", dew point \(wxNumber(d)) °C" }
            if let spread = temperatureDewPointSpreadC { s += " (spread \(wxNumber(spread)) °C)" }
            b.add(.temperature, "Temperature", s)
        }
        if let q = qnhHPa {
            var s = "QNH \(wxNumber(q)) hPa"
            if let inHg = altimeterInHg {
                s += String(format: " (reported as %.2f inHg)", inHg)
            } else {
                s += String(format: " (%.2f inHg)", UnitConversion.hPaToInHg(q))
            }
            b.add(.pressure, "Pressure", s)
        }
        if !recentWeather.isEmpty {
            b.add(.recentWeather, "Recent weather", recentWeather.map(\.plainLanguage).joined(separator: "; "))
        }
        for ws in windShear { b.add(.windShear, "Wind shear", ws.plainLanguage) }
        for rs in runwayStateGroups { b.add(.runwayState, "Runway state", rs + " (runway state group, not decoded)") }
        for ss in seaStateGroups { b.add(.seaState, "Sea state", ss) }
        for trend in trends { b.add(.trend, "Trend", trend.plainLanguage) }
        if let r = remarks { b.add(.remarks, "Remarks", r) }

        if let cat = flightCategory {
            if let c = ceilingFt {
                var s = "\(wxRoundedInt(c)) ft above aerodrome level"
                if conditions.hasCeilingOfUnknownHeight { s += " (another broken/overcast layer of unknown height)" }
                b.add(.ceiling, "Ceiling", s)
            } else if conditions.hasCeilingOfUnknownHeight {
                b.add(.ceiling, "Ceiling", "Broken/overcast cloud of unknown height")
            } else {
                b.add(.ceiling, "Ceiling", "No ceiling")
            }
            b.add(.flightCategory, "Flight category", "\(cat.abbreviation) — \(cat.name)")
            if let colour = computedNATOColour {
                b.add(.colourState, "Computed colour state",
                      "\(colour.rawValue) — \(colour.name) (approximate, from cloud and visibility)")
            }
        }
        if !unparsedGroups.isEmpty {
            b.add(.unparsed, "Not decoded", unparsedGroups.joined(separator: " "))
        }
        return b.lines
    }
}
