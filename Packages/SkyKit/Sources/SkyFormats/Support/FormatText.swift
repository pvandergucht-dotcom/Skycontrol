import Foundation
import SkyCore

/// Internal text helpers shared by every format: decoding, number and date
/// formatting, coordinate labels.
enum FormatText {
    // MARK: - Decoding

    /// Decodes file bytes to a string: UTF-8 (with or without BOM), UTF-16 with BOM,
    /// then Windows-1252 / ISO-8859-1 (common for European OpenAir files). Never fails.
    static func decode(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(3))
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            return String(decoding: data.dropFirst(3), as: UTF8.self)
        }
        if bytes.count >= 2, (bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF),
           let s = String(data: data, encoding: .utf16) {
            return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .windowsCP1252) { return s }
        if let s = String(data: data, encoding: .isoLatin1) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    /// Splits text into lines, accepting LF, CRLF and CR line endings.
    static func lines(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        var previousWasCR = false
        for ch in text.unicodeScalars {
            if ch == "\r" {
                out.append(current); current = ""; previousWasCR = true; continue
            }
            if ch == "\n" {
                if previousWasCR { previousWasCR = false; continue }
                out.append(current); current = ""; continue
            }
            previousWasCR = false
            current.unicodeScalars.append(ch)
        }
        out.append(current)
        if out.last == "" { out.removeLast() }
        return out
    }

    // MARK: - Numbers

    /// POSIX number formatting with at most `maxDecimals` decimals, trailing zeros removed.
    static func number(_ value: Double, maxDecimals: Int) -> String {
        guard value.isFinite else { return "0" }
        var s = String(format: "%.\(max(0, maxDecimals))f", value)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        if s == "-0" { s = "0" }
        return s
    }

    /// Lenient number parsing: trims, accepts a decimal comma and a leading '+'.
    static func double(_ text: String?) -> Double? {
        guard var s = text?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.hasPrefix("+") { s.removeFirst() }
        if !s.contains("."), s.filter({ $0 == "," }).count == 1 { s = s.replacingOccurrences(of: ",", with: ".") }
        guard let v = Double(s), v.isFinite else { return nil }
        return v
    }

    // MARK: - Coordinates

    /// Display name for an anonymous point: `50°54'N 004°29'E`.
    static func coordinateLabel(_ c: Coordinate) -> String {
        func dm(_ v: Double, width: Int) -> String {
            var d = Int(abs(v))
            var m = Int(((abs(v) - Double(d)) * 60).rounded())
            if m == 60 { m = 0; d += 1 }
            let deg = String(d)
            let padded = String(repeating: "0", count: max(0, width - deg.count)) + deg
            return padded + "°" + (m < 10 ? "0\(m)" : "\(m)") + "'"
        }
        return dm(c.latitude, width: 2) + (c.latitude >= 0 ? "N" : "S") + " "
            + dm(c.longitude, width: 3) + (c.longitude >= 0 ? "E" : "W")
    }

    /// `CoordinateFormat.parse`, refusing text with non-ASCII numeric characters ("½", "²",
    /// Arabic-Indic digits): SkyCore's compact-notation parser accepts any `isNumber` character
    /// and then force-unwraps `Double(…)`, which would crash on such input.
    static func parseCoordinate(_ text: String) -> Coordinate? {
        guard !text.contains(where: { $0.isNumber && !$0.isASCII }) else { return nil }
        return CoordinateFormat.parse(text)
    }

    /// True when both coordinates are within `toleranceNM` of each other.
    static func near(_ a: Coordinate, _ b: Coordinate, toleranceNM: Double) -> Bool {
        Geodesy.distanceNM(a, b) <= toleranceNM
    }

    // MARK: - ISO 8601 dates

    /// Parses ISO 8601 / RFC 3339 timestamps as used by GPX, KML, GeoJSON and FPL:
    /// `2026-12-15T10:20:30Z`, with optional fraction, `±hh:mm` / `±hhmm` offset,
    /// a space instead of `T`, or a bare date. A missing zone means UTC.
    static func parseISODate(_ text: String?) -> Date? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count >= 10 else { return nil }
        let chars = Array(raw)
        var i = 0
        func digits(_ n: Int) -> Int? {
            guard i + n <= chars.count else { return nil }
            var v = 0
            for k in 0..<n {
                guard let d = chars[i + k].wholeNumberValue, chars[i + k].isASCII else { return nil }
                v = v * 10 + d
            }
            i += n
            return v
        }
        func expect(_ c: Character) -> Bool {
            guard i < chars.count, chars[i] == c else { return false }
            i += 1
            return true
        }
        guard let year = digits(4), expect("-"), let month = digits(2), expect("-"), let day = digits(2),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        var hour = 0, minute = 0
        var second = 0.0
        var offsetSeconds = 0
        if i < chars.count, chars[i] == "T" || chars[i] == "t" || chars[i] == " " {
            i += 1
            guard let h = digits(2), expect(":"), let m = digits(2), h <= 24, m < 60 else { return nil }
            hour = h; minute = m
            if expect(":") {
                guard let s = digits(2), s <= 60 else { return nil }
                second = Double(s)
                if i < chars.count, chars[i] == "." || chars[i] == "," {
                    i += 1
                    var frac = "0."
                    while i < chars.count, let _ = chars[i].wholeNumberValue, chars[i].isASCII { frac.append(chars[i]); i += 1 }
                    second += Double(frac) ?? 0
                }
            }
            if i < chars.count {
                let c = chars[i]
                if c == "Z" || c == "z" {
                    i += 1
                } else if c == "+" || c == "-" {
                    i += 1
                    guard let oh = digits(2) else { return nil }
                    _ = expect(":")
                    let om = digits(2) ?? 0
                    offsetSeconds = (oh * 3600 + om * 60) * (c == "-" ? -1 : 1)
                }
            }
        }
        guard i == chars.count else { return nil }
        let days = daysFromCivil(year: year, month: month, day: day)
        guard civilFromDays(days) == (year, month, day) else { return nil } // e.g. 30 February
        let seconds = Double(days) * 86_400 + Double(hour * 3600 + minute * 60) + second - Double(offsetSeconds)
        return Date(timeIntervalSince1970: seconds)
    }

    /// `2026-12-15T10:20:30Z` (UTC), with milliseconds only when the date has a fraction.
    static func isoString(_ date: Date) -> String {
        let t = date.timeIntervalSince1970
        guard t.isFinite else { return "1970-01-01T00:00:00Z" }
        var whole = t.rounded(.down)
        var millis = Int(((t - whole) * 1000).rounded())
        if millis >= 1000 { millis -= 1000; whole += 1 }
        let total = Int(whole)
        let days = Int((Double(total) / 86_400).rounded(.down))
        let secOfDay = total - days * 86_400
        let (y, m, d) = civilFromDays(days)
        var s = pad(y, 4) + "-" + pad(m, 2) + "-" + pad(d, 2) + "T"
            + pad(secOfDay / 3600, 2) + ":" + pad((secOfDay % 3600) / 60, 2) + ":" + pad(secOfDay % 60, 2)
        if millis > 0 { s += "." + pad(millis, 3) }
        return s + "Z"
    }

    static func pad(_ v: Int, _ width: Int) -> String {
        let s = String(abs(v))
        return (v < 0 ? "-" : "") + String(repeating: "0", count: max(0, width - s.count)) + s
    }

    /// Days since 1970-01-01 of a proleptic Gregorian date (H. Hinnant's algorithm).
    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func civilFromDays(_ days: Int) -> (Int, Int, Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (m <= 2 ? y + 1 : y, m, d)
    }

    // MARK: - Identifiers

    /// Upper-case A–Z / 0–9 only (accents folded: "Liège" → "LIEGE").
    static func alphanumericUppercase(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return String(folded.uppercased().unicodeScalars.filter { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
            .map(Character.init))
    }

    /// Lower-case slug for generated ids: "Antwerpen CTR" → "antwerpen-ctr".
    static func slug(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        var out = ""
        var lastDash = false
        for scalar in folded.unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                out.unicodeScalars.append(scalar); lastDash = false
            } else if !lastDash, !out.isEmpty {
                out.append("-"); lastDash = true
            }
        }
        if out.hasSuffix("-") { out.removeLast() }
        return out
    }

    /// Trimmed text or nil when empty.
    static func nonEmpty(_ text: String?) -> String? {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}

/// Closes a ring (first == last) when it is open.
func closedRing(_ ring: [Coordinate]) -> [Coordinate] {
    guard let f = ring.first, let l = ring.last else { return ring }
    if f == l { return ring }
    return ring + [f]
}

/// Number of distinct vertices of a ring, ignoring the closing duplicate.
func distinctVertexCount(_ ring: [Coordinate]) -> Int {
    var seen = Set<Coordinate>()
    for c in ring { seen.insert(c) }
    return seen.count
}
