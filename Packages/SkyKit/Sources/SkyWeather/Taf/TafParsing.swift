import Foundation

extension Taf {
    /// Parses one TAF. Accepts `TAF`, `TAF AMD`, `TAF COR` prefixes (or none), line breaks,
    /// a trailing `=`, `NIL` and `CNL` forecasts.
    ///
    /// - Parameters:
    ///   - text: the forecast.
    ///   - referenceDate: a date close to, and not more than 12 h before, the issue time
    ///     (normally "now"). The issue time resolves to the most recent matching date not after
    ///     `referenceDate` + 12 h; validity and change-group times are then resolved next to it.
    /// - Returns: nil when no station identifier is found, or when the text carries neither
    ///   an issue time, a validity nor any recognisable weather element.
    public static func parse(_ text: String, referenceDate: Date = Date()) -> Taf? {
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
        var amended = false, corrected = false
        while i < tokens.count {
            switch tokens[i] {
            case "TAF": i += 1; continue
            case "AMD": amended = true; i += 1; continue
            case "COR": corrected = true; i += 1; continue
            default: break
            }
            break
        }
        guard i < tokens.count, WeatherReportText.isStationIdentifier(tokens[i]) else { return nil }
        var taf = Taf(raw: raw, station: tokens[i], isAmended: amended, isCorrected: corrected, remarks: remarks)
        i += 1

        var recognised = 0
        var oldFormat = false
        // Header: modifiers, issue time, validity, NIL / CNL.
        while i < tokens.count {
            let t = tokens[i]
            if t == "AMD" { taf.isAmended = true; i += 1; continue }
            if t == "COR" { taf.isCorrected = true; i += 1; continue }
            if t == "NIL" { taf.isNil = true; i += 1; continue }
            if t == "CNL" { taf.isCancelled = true; i += 1; continue }
            if taf.issueTime == nil, taf.validFrom == nil, t.hasSuffix("Z"),
               let dt = WeatherTime.parseDayHourMinute(t) {
                taf.issueTime = WeatherTime.resolvePast(day: dt.day, hour: dt.hour, minute: dt.minute,
                                                         notAfter: referenceDate)
                i += 1
                continue
            }
            if taf.validFrom == nil, let p = WeatherTime.parsePeriod(t) {
                let anchor = taf.issueTime ?? referenceDate
                taf.validFrom = WeatherTime.resolve(day: p.fromDay, hour: p.fromHour, minute: 0, near: anchor)
                taf.validUntil = WeatherTime.resolve(day: p.toDay, hour: p.toHour, minute: 0,
                                                     near: taf.validFrom ?? anchor)
                i += 1
                continue
            }
            // Old 6-digit validity "DDHHHH" (e.g. 151218) once the issue time is known.
            if taf.validFrom == nil, taf.issueTime != nil, t.count == 6, t.wxIsDigits,
               let d = t.wxInt(0, 2), let h1 = t.wxInt(2, 2), let h2 = t.wxInt(4, 2), h1 <= 24, h2 <= 24,
               let anchor = taf.issueTime {
                taf.validFrom = WeatherTime.resolve(day: d, hour: h1, minute: 0, near: anchor)
                if let f = taf.validFrom {
                    taf.validUntil = WeatherTime.resolve(hour: h2, minute: 0, onOrAfter: f.addingTimeInterval(3600), tolerance: 0)
                }
                oldFormat = true
                i += 1
                continue
            }
            break
        }

        // Base forecast and change groups.
        var groups: [TafChangeGroup] = []
        var current: TafChangeGroup?
        var currentCodes: [String] = []
        let periodAnchor = taf.validFrom ?? taf.issueTime ?? referenceDate

        func finishCurrent() {
            if var g = current {
                g.code = currentCodes.joined(separator: " ")
                groups.append(g)
            }
            current = nil
            currentCodes = []
        }

        while i < tokens.count {
            let t = tokens[i]

            // FMddhhmm / FMhhmm.
            if t.hasPrefix("FM"), let start = parseFromTime(t, anchor: periodAnchor, validFrom: taf.validFrom) {
                finishCurrent()
                current = TafChangeGroup(id: groups.count, indicator: .from, start: start)
                currentCodes = [t]
                recognised += 1
                i += 1
                continue
            }
            if t == "BECMG" || t == "TEMPO" || t == "INTER" || isProbability(t) {
                finishCurrent()
                var indicator: TafChangeIndicator = t == "BECMG" ? .becoming : .temporary
                var probability: Int?
                currentCodes = [t]
                i += 1
                if isProbability(t) {
                    probability = Int(t.dropFirst(4))
                    indicator = .probability
                    if i < tokens.count, tokens[i] == "TEMPO" || tokens[i] == "INTER" {
                        indicator = .probabilityTemporary
                        currentCodes.append(tokens[i])
                        i += 1
                    }
                }
                var group = TafChangeGroup(id: groups.count, indicator: indicator, probabilityPercent: probability)
                if i < tokens.count, let (s, e) = parseGroupPeriod(tokens[i], anchor: periodAnchor, validFrom: taf.validFrom,
                                                                    allowHourOnly: oldFormat) {
                    group.start = s
                    group.end = e
                    currentCodes.append(tokens[i])
                    i += 1
                }
                current = group
                recognised += 1
                continue
            }
            if let tf = parseTemperatureForecast(t, anchor: periodAnchor) {
                taf.temperatureForecasts.append(tf)
                recognised += 1
                if current != nil { currentCodes.append(t) }
                i += 1
                continue
            }
            let start = i
            if current != nil {
                var c = current?.conditions ?? WeatherConditions()
                if WeatherConditions.consumeElement(tokens, at: &i, into: &c) {
                    current?.conditions = c
                    currentCodes.append(contentsOf: tokens[start..<i])
                    recognised += 1
                    continue
                }
                currentCodes.append(t)
            } else {
                if WeatherConditions.consumeElement(tokens, at: &i, into: &taf.base) {
                    recognised += 1
                    continue
                }
            }
            taf.unparsedGroups.append(t)
            i += 1
        }
        finishCurrent()
        taf.changeGroups = groups

        if taf.issueTime == nil && taf.validFrom == nil && !taf.isNil && !taf.isCancelled && recognised == 0 {
            return nil
        }
        return taf
    }

    /// Parses every TAF in a block of text (separated by `=`, or by lines starting with `TAF`
    /// or a station + issue time; indented continuation lines are joined).
    public static func parseAll(_ text: String, referenceDate: Date = Date()) -> [Taf] {
        WeatherReportText.splitReports(text, isReportStart: { tokens in
            guard let first = tokens.first else { return false }
            if first == "TAF" { return true }
            return tokens.count >= 2 && WeatherReportText.isStationIdentifier(first)
                && tokens[1].hasSuffix("Z") && WeatherTime.parseDayHourMinute(tokens[1]) != nil
        }).compactMap { parse($0, referenceDate: referenceDate) }
    }

    private static func isProbability(_ t: String) -> Bool {
        t.count == 6 && t.hasPrefix("PROB") && t.dropFirst(4).wxIsDigits
    }

    /// `FM151200` (DDHHMM) or old-style `FM1200` (HHMM).
    private static func parseFromTime(_ t: String, anchor: Date, validFrom: Date?) -> Date? {
        let body = t.dropFirst(2)
        guard body.wxIsDigits else { return nil }
        if body.count == 6, let d = body.wxInt(0, 2), let h = body.wxInt(2, 2), let m = body.wxInt(4, 2) {
            return WeatherTime.resolve(day: d, hour: h, minute: m, near: anchor)
        }
        if body.count == 4, let h = body.wxInt(0, 2), let m = body.wxInt(2, 2) {
            return WeatherTime.resolve(hour: h, minute: m, onOrAfter: validFrom ?? anchor, tolerance: 0)
        }
        return nil
    }

    /// `1514/1516` or — only in old-format TAFs (pre-2008 `DDHHHH` validity) — `1416` (HHHH).
    private static func parseGroupPeriod(_ t: String, anchor: Date, validFrom: Date?,
                                         allowHourOnly: Bool) -> (Date?, Date?)? {
        if let p = WeatherTime.parsePeriod(t) {
            let s = WeatherTime.resolve(day: p.fromDay, hour: p.fromHour, minute: 0, near: anchor)
            let e = WeatherTime.resolve(day: p.toDay, hour: p.toHour, minute: 0, near: s ?? anchor)
            return (s, e)
        }
        if allowHourOnly, t.count == 4, t.wxIsDigits, let h1 = t.wxInt(0, 2), let h2 = t.wxInt(2, 2), h1 <= 24, h2 <= 24 {
            let s = WeatherTime.resolve(hour: h1, minute: 0, onOrAfter: validFrom ?? anchor, tolerance: 0)
            let e = s.flatMap { WeatherTime.resolve(hour: h2, minute: 0, onOrAfter: $0.addingTimeInterval(60), tolerance: 0) }
            return (s, e)
        }
        return nil
    }

    /// `TX10/1514Z`, `TNM02/1606Z`, old `TX10/14Z`.
    private static func parseTemperatureForecast(_ t: String, anchor: Date) -> TafTemperatureForecast? {
        guard t.count >= 7, let kind = TafTemperatureForecast.Kind(rawValue: String(t.prefix(2))) else { return nil }
        let parts = t.dropFirst(2).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        var tempPart = parts[0]
        var negative = false
        if tempPart.hasPrefix("M") || tempPart.hasPrefix("-") { negative = true; tempPart = tempPart.dropFirst() }
        guard (1...2).contains(tempPart.count), tempPart.wxIsDigits, let v = Int(tempPart) else { return nil }
        var timePart = parts[1]
        if timePart.hasSuffix("Z") { timePart = timePart.dropLast() }
        guard timePart.wxIsDigits else { return nil }
        var time: Date?
        if timePart.count == 4, let d = timePart.wxInt(0, 2), let h = timePart.wxInt(2, 2) {
            time = WeatherTime.resolve(day: d, hour: h, minute: 0, near: anchor)
        } else if timePart.count == 2, let h = timePart.wxInt(0, 2) {
            time = WeatherTime.resolve(hour: h, minute: 0, onOrAfter: anchor, tolerance: 0)
        } else {
            return nil
        }
        return TafTemperatureForecast(kind: kind, temperatureC: negative ? -Double(v) : Double(v), time: time, code: t)
    }
}
