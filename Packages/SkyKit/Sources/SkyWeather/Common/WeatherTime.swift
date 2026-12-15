import Foundation

/// Internal helpers that turn the day/hour/minute groups of METAR and TAF
/// reports into absolute UTC dates, plus small display helpers.
enum WeatherTime {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        if let utc = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) { c.timeZone = utc }
        return c
    }()

    static let monthAbbreviations = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                     "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    static func daysInMonth(year: Int, month: Int) -> Int? {
        guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let range = calendar.range(of: .day, in: .month, for: first) else { return nil }
        return range.count
    }

    /// The UTC date with the given day of month, hour and minute that lies closest to
    /// `reference` (searching the previous, current and next month, so month and year
    /// roll-overs are handled). Hour 24 — used in TAF validity ends — means 00:00 of the
    /// following day. Returns nil for impossible values (day 31 in a 30-day month is
    /// simply skipped for that month).
    static func resolve(day: Int, hour: Int, minute: Int, near reference: Date) -> Date? {
        guard (1...31).contains(day), (0...24).contains(hour), (0...59).contains(minute) else { return nil }
        guard hour < 24 || minute == 0 else { return nil }
        let comps = calendar.dateComponents([.year, .month], from: reference)
        guard let year = comps.year, let month = comps.month else { return nil }
        var best: Date?
        for offset in -1...1 {
            var m = month + offset, y = year
            if m < 1 { m += 12; y -= 1 } else if m > 12 { m -= 12; y += 1 }
            guard let dim = daysInMonth(year: y, month: m), day <= dim,
                  let base = calendar.date(from: DateComponents(year: y, month: m, day: day,
                                                                hour: hour == 24 ? 0 : hour, minute: minute))
            else { continue }
            let date = hour == 24 ? base.addingTimeInterval(86_400) : base
            if let b = best {
                if abs(date.timeIntervalSince(reference)) < abs(b.timeIntervalSince(reference)) { best = date }
            } else {
                best = date
            }
        }
        return best
    }

    /// For times that cannot lie in the future — METAR observation and TAF issue times: the
    /// most recent matching date that is not later than `reference + tolerance` (default 12 h,
    /// to absorb clock skew and a reference taken a little before the report). Falls back to
    /// the closest date. Unlike `resolve(day:hour:minute:near:)`, a stale report stamped
    /// "16th" read on the 15th resolves to last month instead of tomorrow.
    static func resolvePast(day: Int, hour: Int, minute: Int, notAfter reference: Date,
                            tolerance: TimeInterval = 12 * 3600) -> Date? {
        guard (1...31).contains(day), (0...23).contains(hour), (0...59).contains(minute) else {
            return resolve(day: day, hour: hour, minute: minute, near: reference)
        }
        let comps = calendar.dateComponents([.year, .month], from: reference)
        guard let year = comps.year, let month = comps.month else { return nil }
        let limit = reference.addingTimeInterval(tolerance)
        var best: Date?
        for offset in -2...1 {
            var m = month + offset, y = year
            while m < 1 { m += 12; y -= 1 }
            while m > 12 { m -= 12; y += 1 }
            guard let dim = daysInMonth(year: y, month: m), day <= dim,
                  let date = calendar.date(from: DateComponents(year: y, month: m, day: day, hour: hour, minute: minute)),
                  date <= limit else { continue }
            if best.map({ date > $0 }) ?? true { best = date }
        }
        return best ?? resolve(day: day, hour: hour, minute: minute, near: reference)
    }

    /// The first occurrence of `hour:minute` UTC at or after `anchor − tolerance`
    /// (used for trend `FM`/`TL`/`AT` groups and old-style TAF hour groups).
    static func resolve(hour: Int, minute: Int, onOrAfter anchor: Date, tolerance: TimeInterval = 3600) -> Date? {
        guard (0...24).contains(hour), (0...59).contains(minute), hour < 24 || minute == 0 else { return nil }
        let start = calendar.startOfDay(for: anchor)
        var date = start.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
        if date < anchor.addingTimeInterval(-tolerance) { date = date.addingTimeInterval(86_400) }
        return date
    }

    /// Parses `DDHHMMZ` (the `Z` is optional). Returns nil for anything else.
    static func parseDayHourMinute(_ token: String) -> (day: Int, hour: Int, minute: Int)? {
        var s = Substring(token)
        if s.hasSuffix("Z") { s = s.dropLast() }
        guard s.count == 6, s.wxIsDigits else { return nil }
        guard let d = s.wxInt(0, 2), let h = s.wxInt(2, 2), let m = s.wxInt(4, 2) else { return nil }
        guard (1...31).contains(d), (0...24).contains(h), (0...59).contains(m) else { return nil }
        return (d, h, m)
    }

    /// Parses `DDHH/DDHH` (TAF validity and change-group periods).
    static func parsePeriod(_ token: String) -> (fromDay: Int, fromHour: Int, toDay: Int, toHour: Int)? {
        let parts = token.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 4, parts[1].count == 4,
              parts[0].wxIsDigits, parts[1].wxIsDigits,
              let d1 = parts[0].wxInt(0, 2), let h1 = parts[0].wxInt(2, 2),
              let d2 = parts[1].wxInt(0, 2), let h2 = parts[1].wxInt(2, 2),
              (1...31).contains(d1), (1...31).contains(d2), (0...24).contains(h1), (0...24).contains(h2)
        else { return nil }
        return (d1, h1, d2, h2)
    }

    /// "15 Dec 10:20 UTC".
    static func display(_ date: Date) -> String {
        let c = calendar.dateComponents([.day, .month, .hour, .minute], from: date)
        let month = c.month.flatMap { (1...12).contains($0) ? monthAbbreviations[$0 - 1] : nil } ?? ""
        return String(format: "%d ", c.day ?? 0) + month + String(format: " %02d:%02d UTC", c.hour ?? 0, c.minute ?? 0)
    }

    /// "10:20 UTC".
    static func displayTime(_ date: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d UTC", c.hour ?? 0, c.minute ?? 0)
    }

    /// "15 Dec 12:00 – 16 Dec 18:00 UTC" (the date is omitted for the end on the same day).
    static func displayPeriod(_ start: Date?, _ end: Date?) -> String {
        switch (start, end) {
        case let (s?, e?):
            let sameDay = calendar.isDate(s, inSameDayAs: e)
            let startText = display(s).replacingOccurrences(of: " UTC", with: "")
            let endText = sameDay ? displayTime(e) : display(e)
            return "\(startText) – \(endText)"
        case let (s?, nil): return "from \(display(s))"
        case let (nil, e?): return "until \(display(e))"
        case (nil, nil): return "time unknown"
        }
    }
}

// MARK: - Small string helpers (prefixed to avoid clashing with other modules' extensions)

extension StringProtocol {
    /// Non-empty and made of ASCII digits only.
    var wxIsDigits: Bool { !isEmpty && allSatisfy { $0.isASCII && $0.isNumber } }

    /// Integer value of `length` characters starting at `offset`, if they are all digits.
    func wxInt(_ offset: Int, _ length: Int) -> Int? {
        guard offset >= 0, length > 0, offset + length <= count else { return nil }
        let start = index(startIndex, offsetBy: offset)
        let end = index(start, offsetBy: length)
        let part = self[start..<end]
        guard part.wxIsDigits else { return nil }
        return Int(String(part))
    }

    /// Made of '/' characters only (missing / not observed data).
    var wxIsSlashes: Bool { !isEmpty && allSatisfy { $0 == "/" } }
}

extension String {
    /// First letter upper-cased ("light rain" → "Light rain").
    var wxCapitalisedFirst: String {
        guard let f = first else { return self }
        return f.uppercased() + dropFirst()
    }
}

/// Formats a number without decimals when integral ("8", "2.5").
func wxNumber(_ v: Double, maxDecimals: Int = 1) -> String {
    let r = v.rounded()
    if abs(v - r) < 1e-9 || maxDecimals <= 0 { return String(format: "%.0f", r) }
    let s = String(format: "%.\(maxDecimals)f", v)
    var trimmed = s
    while trimmed.contains("."), trimmed.hasSuffix("0") { trimmed.removeLast() }
    if trimmed.hasSuffix(".") { trimmed.removeLast() }
    return trimmed
}

/// Rounds to the nearest integer without ever trapping: 0 for NaN, clamped to the `Int`
/// range for ±∞ or huge values (used for display of user-supplied or computed values).
func wxRoundedInt(_ v: Double) -> Int {
    if v.isNaN { return 0 }
    let r = v.rounded()
    if r >= 9.223372036854775807e18 { return Int.max }
    if r <= -9.223372036854775807e18 { return Int.min }
    return Int(r)
}
