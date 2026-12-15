import Foundation
import SkyCore

extension Metar {
    /// Parses one METAR/SPECI. Accepts an optional `METAR`/`SPECI` prefix, line breaks and a
    /// trailing `=`.
    ///
    /// - Parameters:
    ///   - text: the report.
    ///   - referenceDate: a date close to, and not more than 12 h before, the observation
    ///     (normally "now"); the `DDHHMMZ` group only carries the day of month, so the month
    ///     and year are those of the most recent matching date not after `referenceDate` + 12 h
    ///     — this handles month and year roll-over, and an old report is never placed in the
    ///     future.
    /// - Returns: nil when no station identifier can be found, or when the text has neither an
    ///   observation time nor any recognisable weather element.
    public static func parse(_ text: String, referenceDate: Date = Date()) -> Metar? {
        var tokens = WeatherReportText.tokens(text)
        guard !tokens.isEmpty else { return nil }
        let raw = tokens.joined(separator: " ")

        var remarks: String?
        if let r = tokens.firstIndex(of: "RMK") {
            let rest = tokens[(r + 1)...].joined(separator: " ")
            remarks = rest.isEmpty ? nil : rest
            tokens = Array(tokens[..<r])
        }

        var i = 0
        var type = ReportType.metar
        var corrected = false
        while i < tokens.count {
            if let t = ReportType(rawValue: tokens[i]) { type = t; i += 1; continue }
            if tokens[i] == "COR" { corrected = true; i += 1; continue }
            break
        }
        guard i < tokens.count, WeatherReportText.isStationIdentifier(tokens[i]) else { return nil }
        var metar = Metar(raw: raw, reportType: type, station: tokens[i], isCorrected: corrected, remarks: remarks)
        i += 1

        if i < tokens.count, let dt = WeatherTime.parseDayHourMinute(tokens[i]) {
            metar.observationTime = WeatherTime.resolvePast(day: dt.day, hour: dt.hour, minute: dt.minute,
                                                             notAfter: referenceDate)
            i += 1
        }

        // Report modifiers.
        while i < tokens.count {
            let t = tokens[i]
            if t == "NIL" { metar.isNil = true; i += 1; continue }
            if t == "AUTO" { metar.isAutomatic = true; i += 1; continue }
            if t == "COR" || (t.count == 3 && t.hasPrefix("CC") && (t.last?.isLetter ?? false)) {
                metar.isCorrected = true; i += 1; continue
            }
            break
        }

        // Body.
        var recognised = 0
        while i < tokens.count {
            let t = tokens[i]
            if MetarTrend.Kind(rawValue: t) != nil { break }
            if WeatherConditions.consumeElement(tokens, at: &i, into: &metar.conditions) {
                recognised += 1
                continue
            }
            if metar.consumeBodyGroup(tokens, at: &i) {
                recognised += 1
                continue
            }
            metar.unparsedGroups.append(t)
            i += 1
        }

        // Trends.
        while i < tokens.count {
            let keyword = tokens[i]
            guard let kind = MetarTrend.Kind(rawValue: keyword) else {
                metar.unparsedGroups.append(keyword)
                i += 1
                continue
            }
            i += 1
            var trend = MetarTrend(kind: kind)
            var codes = [keyword]
            while i < tokens.count, MetarTrend.Kind(rawValue: tokens[i]) == nil {
                let t = tokens[i]
                if let (prefix, hour, minute) = parseTrendTime(t) {
                    let date = metar.observationTime.flatMap {
                        WeatherTime.resolve(hour: hour, minute: minute, onOrAfter: $0)
                    }
                    switch prefix {
                    case "FM": trend.from = date
                    case "TL": trend.until = date
                    default: trend.at = date
                    }
                    codes.append(t)
                    i += 1
                    continue
                }
                let start = i
                if WeatherConditions.consumeElement(tokens, at: &i, into: &trend.conditions) {
                    codes.append(contentsOf: tokens[start..<i])
                    continue
                }
                metar.unparsedGroups.append(t)
                codes.append(t)
                i += 1
            }
            trend.code = codes.joined(separator: " ")
            metar.trends.append(trend)
        }

        if metar.observationTime == nil && !metar.isNil && recognised == 0 { return nil }
        return metar
    }

    /// Parses every METAR/SPECI in a block of text (one per line, or separated by `=`;
    /// continuation lines are joined). Unparseable chunks are skipped.
    public static func parseAll(_ text: String, referenceDate: Date = Date()) -> [Metar] {
        WeatherReportText.splitReports(text, isReportStart: { tokens in
            guard let first = tokens.first else { return false }
            if first == "METAR" || first == "SPECI" { return true }
            return tokens.count >= 2 && WeatherReportText.isStationIdentifier(first)
                && WeatherTime.parseDayHourMinute(tokens[1]) != nil
        }).compactMap { parse($0, referenceDate: referenceDate) }
    }

    /// Body groups that only exist in METAR (not in TAF change groups).
    private mutating func consumeBodyGroup(_ tokens: [String], at i: inout Int) -> Bool {
        let t = tokens[i]

        // Temperature / dew point: 08/06, M02/M05, 12/, //, /////.
        if let (temp, dew) = Self.parseTemperature(t) {
            temperatureC = temp
            dewPointC = dew
            i += 1
            return true
        }
        // QNH.
        if let q = Self.parsePressure(t) {
            qnhHPa = q.hPa
            altimeterInHg = q.inHg
            i += 1
            return true
        }
        // Recent weather.
        if t.hasPrefix("RE"), t.count > 2 {
            let body = String(t.dropFirst(2))
            if let wx = MetarPresentWeather(code: body) {
                recentWeather.append(wx)
                i += 1
                return true
            }
        }
        // Wind shear: WS R25L / WS RWY25L / WS ALL RWY / WS TKOF RWY25 / WS LDG RWY25.
        if t == "WS" {
            var j = i + 1
            var parts = ["WS"]
            var runway: String?
            var all = false
            while j < tokens.count {
                let n = tokens[j]
                if n == "ALL" { all = true }
                else if n == "RWY" || n == "TKOF" || n == "LDG" {}
                else if n.hasPrefix("RWY"), MetarRunwayVisualRange.isRunwayDesignator(String(n.dropFirst(3))) {
                    runway = String(n.dropFirst(3))
                } else if n.hasPrefix("R"), MetarRunwayVisualRange.isRunwayDesignator(String(n.dropFirst())) {
                    runway = String(n.dropFirst())
                } else { break }
                parts.append(n)
                j += 1
            }
            windShear.append(MetarWindShear(runway: runway, allRunways: all, code: parts.joined(separator: " ")))
            i = j
            return true
        }
        // Runway state.
        if Self.isRunwayStateGroup(t) {
            runwayStateGroups.append(t)
            i += 1
            return true
        }
        // Sea state: W15/S3, W12/H75.
        if Self.isSeaStateGroup(t) {
            seaStateGroups.append(t)
            i += 1
            return true
        }
        return false
    }

    /// `08/06`, `M02/M05`, `-1/-3`, `12/`, `12///`, `/////`. Values are integers °C.
    static func parseTemperature(_ t: String) -> (Double?, Double?)? {
        if t.count >= 2, t.wxIsSlashes, t.count <= 5 { return (nil, nil) }
        let parts = t.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        func value(_ s: Substring) -> (ok: Bool, value: Double?) {
            if s.isEmpty || s.wxIsSlashes { return (true, nil) }
            var body = s
            var negative = false
            if body.hasPrefix("M") || body.hasPrefix("-") { negative = true; body = body.dropFirst() }
            guard (1...2).contains(body.count), body.wxIsDigits, let v = Int(body) else { return (false, nil) }
            return (true, negative ? -Double(v) : Double(v))
        }
        let a = value(parts[0]), b = value(parts[1])
        guard a.ok, b.ok, a.value != nil || b.value != nil else { return nil }
        return (a.value, b.value)
    }

    /// `Q1008`, `Q0998`, `Q////`, `A2992`, `A////`.
    static func parsePressure(_ t: String) -> (hPa: Double?, inHg: Double?)? {
        guard t.count == 5, let first = t.first, first == "Q" || first == "A" else { return nil }
        let body = t.dropFirst()
        if body.wxIsSlashes { return (nil, nil) }
        guard body.wxIsDigits, let v = Int(body) else { return nil }
        if first == "Q" {
            guard (850...1100).contains(v) else { return nil }
            return (Double(v), nil)
        }
        let inHg = Double(v) / 100
        guard (25...32.5).contains(inHg) else { return nil }
        return ((UnitConversion.inHgToHPa(inHg) * 10).rounded() / 10, inHg)
    }

    /// `R25L/290045`, `R25/CLRD62`, `R/SNOCLO`, `SNOCLO`, `R88/////`, old `88290045`.
    static func isRunwayStateGroup(_ t: String) -> Bool {
        if t == "SNOCLO" || t == "R/SNOCLO" { return true }
        if t.count == 8, t.wxIsDigits { return true }
        guard t.hasPrefix("R"), let slash = t.firstIndex(of: "/") else { return false }
        let runway = String(t[t.index(after: t.startIndex)..<slash])
        guard MetarRunwayVisualRange.isRunwayDesignator(runway) else { return false }
        let state = t[t.index(after: slash)...]
        if state.count == 6 && state.allSatisfy({ $0.isNumber || $0 == "/" }) { return true }
        if state.hasPrefix("CLRD") && state.count == 6 { return true }
        return false
    }

    /// `W15/S3`, `WM01/S2`, `W12/H75`.
    static func isSeaStateGroup(_ t: String) -> Bool {
        guard t.hasPrefix("W"), t.count >= 6 else { return false }
        let parts = t.dropFirst().split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        var temp = parts[0]
        if temp.hasPrefix("M") { temp = temp.dropFirst() }
        guard temp.count == 2, temp.wxIsDigits || temp.wxIsSlashes else { return false }
        let s = parts[1]
        guard let f = s.first, f == "S" || f == "H" else { return false }
        let rest = s.dropFirst()
        return !rest.isEmpty && rest.count <= 3 && (rest.wxIsDigits || rest.wxIsSlashes)
    }

    /// `FM1100`, `TL1230`, `AT1300`.
    private static func parseTrendTime(_ t: String) -> (String, Int, Int)? {
        guard t.count == 6 else { return nil }
        let prefix = String(t.prefix(2))
        guard prefix == "FM" || prefix == "TL" || prefix == "AT",
              let h = t.wxInt(2, 2), let m = t.wxInt(4, 2), h <= 24, m <= 59 else { return nil }
        return (prefix, h, m)
    }
}

/// Shared text normalisation for METAR and TAF.
enum WeatherReportText {
    /// Upper-cases, removes the end-of-message `=`, splits on whitespace and drops a leading
    /// bulletin header such as `2026/12/15 10:20` (NOAA / aviationweather.gov text files).
    static func tokens(_ text: String) -> [String] {
        var s = text.uppercased()
        if let eq = s.firstIndex(of: "=") { s = String(s[..<eq]) }
        let all = s.split(whereSeparator: { $0.isWhitespace || $0 == "\u{0}" }).map(String.init)
        return Array(all.drop(while: isBulletinHeaderToken))
    }

    /// `2026/12/15` or `10:20` — the date/time line that precedes reports in NOAA text files.
    static func isBulletinHeaderToken(_ t: String) -> Bool {
        let date = t.split(separator: "/", omittingEmptySubsequences: false)
        if date.count == 3, date[0].count == 4, date[1].count == 2, date[2].count == 2,
           date.allSatisfy(\.wxIsDigits) { return true }
        let time = t.split(separator: ":", omittingEmptySubsequences: false)
        return time.count == 2 && time[0].count == 2 && time[1].count == 2 && time.allSatisfy(\.wxIsDigits)
    }

    /// ICAO location indicator: 4 characters, a letter followed by letters/digits
    /// (excluding the report keywords).
    static func isStationIdentifier(_ t: String) -> Bool {
        guard t.count == 4, let f = t.first, f.isASCII, f.isLetter else { return false }
        guard t.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        return !["AUTO", "TEMPO", "BECMG", "NOSIG", "CAVOK", "PROB", "SPECI", "METAR"].contains(t)
    }

    /// Splits a text block into individual reports: at `=` and at lines that start a new report.
    static func splitReports(_ text: String, isReportStart: ([String]) -> Bool) -> [String] {
        var reports: [String] = []
        for chunk in text.uppercased().split(separator: "=") {
            var current: [String] = []
            for line in chunk.split(whereSeparator: \.isNewline) {
                let lineTokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
                guard !lineTokens.isEmpty else { continue }
                if isReportStart(lineTokens), !current.isEmpty {
                    reports.append(current.joined(separator: " "))
                    current = []
                }
                current.append(contentsOf: lineTokens)
            }
            if !current.isEmpty { reports.append(current.joined(separator: " ")) }
        }
        return reports
    }
}
