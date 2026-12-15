import Foundation

extension Taf {
    /// Plain-language decode as labelled lines: header, base forecast, each change group and
    /// the temperature forecasts.
    public var decodedLines: [WeatherDecodedLine] {
        var b = WeatherDecodeBuilder()
        var type = "TAF (aerodrome forecast)"
        if isAmended { type += ", amended" }
        if isCorrected { type += ", corrected" }
        b.add(.reportType, "Report", type)
        b.add(.station, "Station", station)
        if let t = issueTime { b.add(.time, "Issued", WeatherTime.display(t)) }
        if validFrom != nil || validUntil != nil {
            var s = WeatherTime.displayPeriod(validFrom, validUntil)
            if let h = validityHours { s += " (\(wxNumber(h)) h)" }
            b.add(.validity, "Valid", s)
        }
        if isNil {
            b.add(.status, "Status", "Forecast missing (NIL)")
            return b.lines
        }
        if isCancelled {
            b.add(.status, "Status", "Forecast cancelled (CNL)")
            return b.lines
        }
        b.addConditions(base)
        if let cat = base.flightCategory {
            b.add(.flightCategory, "Flight category", "\(cat.abbreviation) — \(cat.name) (initial conditions)")
        }
        for g in changeGroups {
            b.add(.changeGroup, g.label, g.periodDescription + ": " + g.conditions.plainLanguageSummary)
        }
        for tf in temperatureForecasts {
            b.add(.temperatureForecast, tf.kind == .maximum ? "Maximum temperature" : "Minimum temperature",
                  tf.plainLanguage)
        }
        if let r = remarks { b.add(.remarks, "Remarks", r) }
        if !unparsedGroups.isEmpty { b.add(.unparsed, "Not decoded", unparsedGroups.joined(separator: " ")) }
        return b.lines
    }
}
