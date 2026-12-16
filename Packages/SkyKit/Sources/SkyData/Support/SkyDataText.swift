import Foundation

/// Text helpers shared by the repository search, file naming and caches.
enum SkyDataText {
    /// Lower-cases and removes diacritics: "Liège" → "liege", "Bütgenbach" → "butgenbach",
    /// "Straße" → "strasse", "Œuvre" → "oeuvre". Letters are kept; everything else is kept as is.
    ///
    /// Implemented with Unicode scalar names (stdlib only) so it behaves identically on Linux
    /// and Apple platforms: a precomposed letter named "LATIN SMALL LETTER E WITH GRAVE"
    /// folds to its base letter, and combining marks (decomposed input) are dropped.
    static func fold(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.isASCII {
                out.append(contentsOf: String(scalar).lowercased().unicodeScalars)
                continue
            }
            let category = scalar.properties.generalCategory
            if category == .nonspacingMark || category == .enclosingMark || category == .spacingMark { continue }
            if let base = latinBase(of: scalar) {
                out.append(contentsOf: base.unicodeScalars)
            } else {
                out.append(contentsOf: String(scalar).lowercased().unicodeScalars)
            }
        }
        return String(out)
    }

    /// Splits folded text into alphanumeric words: "Mont-de-l'Enclus" → ["mont", "de", "l", "enclus"].
    static func words(_ text: String) -> [String] {
        fold(text).split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
    }

    /// Folded letters and digits only: "Sint-Truiden" → "sinttruiden".
    static func compact(_ text: String) -> String {
        String(fold(text).filter { $0.isLetter || $0.isNumber })
    }

    private static func latinBase(of scalar: Unicode.Scalar) -> String? {
        guard let name = scalar.properties.name else { return nil }
        let prefixes = ["LATIN SMALL LETTER ", "LATIN CAPITAL LETTER ", "LATIN SMALL LIGATURE ", "LATIN CAPITAL LIGATURE "]
        guard let prefix = prefixes.first(where: { name.hasPrefix($0) }) else { return nil }
        var rest = Substring(name.dropFirst(prefix.count))
        if let with = rest.range(of: " WITH ") { rest = rest[..<with.lowerBound] }
        switch rest {
        case "SHARP S": return "ss"
        case "DOTLESS I": return "i"
        case "DOTLESS J": return "j"
        default:
            guard (1...2).contains(rest.count), rest.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
            return rest.lowercased()
        }
    }

    /// 64-bit FNV-1a hash rendered as 16 hex digits. Stable across launches and platforms
    /// (unlike `Hasher`), used for cache and file names.
    static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: max(0, 16 - hex.count)) + hex
    }

    /// A file-system-safe name for an identifier. Characters outside `[A-Za-z0-9._-]`
    /// are replaced by `_`; when anything was replaced (or the name is too long) a stable
    /// hash is appended so different identifiers never share a file.
    static func safeFileName(_ identifier: String, maximumLength: Int = 80) -> String {
        let allowed = identifier.unicodeScalars.map { s -> Character in
            let c = Character(s)
            return (s.isASCII && (c.isLetter || c.isNumber || c == "-" || c == "_" || c == ".")) ? c : "_"
        }
        var name = String(allowed)
        while name.hasPrefix(".") { name = "_" + name.dropFirst() }
        if name.isEmpty || name != identifier || name.count > maximumLength {
            name = String(name.prefix(maximumLength - 17)) + "-" + stableHash(identifier)
        }
        return name
    }

    /// CSV field quoting (RFC 4180): quotes fields that contain the delimiter, quotes or line breaks.
    static func csvField(_ value: String, delimiter: Character = ",") -> String {
        guard value.contains(delimiter) || value.contains("\"") || value.contains("\n") || value.contains("\r") else {
            return value
        }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

/// Date helpers (UTC, POSIX) shared by the services.
enum SkyDataTime {
    static let utcCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? c.timeZone
        return c
    }()

    /// Reads epoch seconds (or milliseconds when the value is implausibly large for seconds)
    /// and ISO-8601-like strings (`2026-12-16T12:00:00Z`, `2026-12-16 12:00`, with optional
    /// fraction and `±hh:mm` offset). Returns nil for anything else.
    static func date(from value: DataJSON?) -> Date? {
        guard let value else { return nil }
        if case .number(let d) = value { return epoch(d) }
        guard let s = value.text else { return nil }
        if let d = Double(s) { return epoch(d) }
        return parseISO8601(s)
    }

    static func epoch(_ value: Double) -> Date? {
        guard value.isFinite, value > 0 else { return nil }
        // Seconds until year ~5138; anything larger is taken as milliseconds.
        return Date(timeIntervalSince1970: value > 1.0e11 ? value / 1000 : value)
    }

    /// Hand-written ISO-8601 reader (Linux and Apple identical; no formatter state).
    static func parseISO8601(_ text: String) -> Date? {
        let s = Array(text.trimmingCharacters(in: .whitespaces).uppercased())
        var i = 0
        func number(_ digits: Int) -> Int? {
            guard i + digits <= s.count else { return nil }
            var v = 0
            for k in 0..<digits {
                guard let d = s[i + k].wholeNumberValue, s[i + k].isASCII else { return nil }
                v = v * 10 + d
            }
            i += digits
            return v
        }
        func skip(_ c: Character) -> Bool {
            if i < s.count, s[i] == c { i += 1; return true }
            return false
        }
        guard let year = number(4), skip("-"), let month = number(2), skip("-"), let day = number(2) else { return nil }
        var hour = 0, minute = 0, second = 0.0
        if i < s.count, s[i] == "T" || s[i] == " " {
            i += 1
            guard let h = number(2), skip(":"), let m = number(2) else { return nil }
            hour = h; minute = m
            if skip(":") {
                guard let sec = number(2) else { return nil }
                second = Double(sec)
                if skip(".") || skip(",") {
                    var fraction = "0."
                    while i < s.count, let d = s[i].wholeNumberValue, s[i].isASCII { fraction.append(String(d)); i += 1 }
                    second += Double(fraction) ?? 0
                }
            }
        }
        var offset = 0
        if i < s.count {
            if s[i] == "Z" { i += 1 } else if s[i] == "+" || s[i] == "-" {
                let sign = s[i] == "-" ? -1 : 1
                i += 1
                guard let oh = number(2) else { return nil }
                _ = skip(":")
                let om = number(2) ?? 0
                offset = sign * (oh * 3600 + om * 60)
            }
        }
        guard i == s.count, (1...12).contains(month), (1...31).contains(day), hour <= 24, minute < 60, second < 61 else { return nil }
        var comps = DateComponents()
        comps.year = year; comps.month = month; comps.day = day
        comps.hour = hour; comps.minute = minute; comps.second = 0
        guard let base = utcCalendar.date(from: comps) else { return nil }
        return base.addingTimeInterval(second - Double(offset))
    }

    /// `dd/MM/yyyy` in UTC.
    static func dayString(_ date: Date) -> String {
        let c = utcCalendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%02d/%02d/%04d", c.day ?? 1, c.month ?? 1, c.year ?? 1970)
    }

    /// `HH:mm` in UTC.
    static func timeString(_ date: Date) -> String {
        let c = utcCalendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// `H:MM` from seconds (rounded to the minute); empty for zero when `blankZero`.
    static func hoursMinutes(_ seconds: TimeInterval, blankZero: Bool = false) -> String {
        guard seconds.isFinite else { return blankZero ? "" : "0:00" }
        let minutes = Int((max(0, seconds) / 60).rounded())
        if minutes == 0 && blankZero { return "" }
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }
}
