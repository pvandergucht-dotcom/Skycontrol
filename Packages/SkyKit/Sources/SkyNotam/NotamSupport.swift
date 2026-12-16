import Foundation
import SkyCore

// Internal helpers shared by the SkyNotam files. Nothing here is public, so
// none of these names can collide with other SkyKit modules in the app.

/// UTC calendar arithmetic and deterministic (locale-independent) formatting.
enum NotamUTC {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        if let utc = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) { c.timeZone = utc }
        return c
    }()

    static let monthAbbreviations = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
    static let monthDisplayNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// A validated UTC date. Returns nil for impossible values (month 13, 30 Feb,
    /// 25:00 …). `hour == 24, minute == 0` is accepted and means the end of the day.
    static func date(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day), (0...24).contains(hour), (0...59).contains(minute) else { return nil }
        if hour == 24 && minute != 0 { return nil }
        let comps = DateComponents(year: year, month: month, day: day, hour: 0, minute: 0)
        guard let midnight = calendar.date(from: comps) else { return nil }
        let check = calendar.dateComponents([.year, .month, .day], from: midnight)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return midnight.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
    }

    static func startOfDay(_ date: Date) -> Date { calendar.startOfDay(for: date) }

    static func components(_ date: Date) -> DateComponents {
        calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: date)
    }

    /// ISO weekday: 1 = Monday … 7 = Sunday.
    static func isoWeekday(_ date: Date) -> Int {
        let w = calendar.component(.weekday, from: date) // 1 = Sunday
        return w == 1 ? 7 : w - 1
    }

    /// `15 Dec 2026 08:00`.
    static func format(_ date: Date, includeYear: Bool = true) -> String {
        let c = components(date)
        let month = monthDisplayNames[notamSafe: (c.month ?? 1) - 1] ?? "?"
        let time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        if includeYear { return "\(c.day ?? 0) \(month) \(c.year ?? 0) \(time)" }
        return "\(c.day ?? 0) \(month) \(time)"
    }

    /// `08:00`.
    static func formatTime(_ date: Date) -> String {
        let c = components(date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    static func sameDay(_ a: Date, _ b: Date) -> Bool { startOfDay(a) == startOfDay(b) }

    /// Safe `DateInterval` construction (Foundation traps when end < start).
    static func interval(_ start: Date, _ end: Date) -> DateInterval? {
        guard end >= start else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// Sorts and merges overlapping or touching intervals.
    static func merge(_ intervals: [DateInterval]) -> [DateInterval] {
        let sorted = intervals.sorted { $0.start < $1.start }
        var out: [DateInterval] = []
        for i in sorted {
            if let last = out.last, i.start <= last.end {
                if i.end > last.end, let m = interval(last.start, i.end) { out[out.count - 1] = m }
            } else {
                out.append(i)
            }
        }
        return out
    }

    /// "2 h 05 min", "3 d 4 h", "12 min".
    static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int((abs(seconds) / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return minutes % 60 == 0 ? "\(hours) h" : String(format: "%d h %02d min", hours, minutes % 60) }
        let days = hours / 24
        return hours % 24 == 0 ? "\(days) d" : "\(days) d \(hours % 24) h"
    }
}

extension Array {
    /// Bounds-checked subscript.
    subscript(notamSafe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

extension Character {
    var isNotamDigit: Bool { ("0"..."9").contains(self) }
    var isNotamLetter: Bool { ("A"..."Z").contains(self) || ("a"..."z").contains(self) }
    var isNotamAlphanumeric: Bool { isNotamDigit || isNotamLetter }
    var isNotamSpace: Bool { self == " " || self == "\t" || self == "\n" || self == "\r" || self == "\r\n" || self == "\u{00A0}" }
}

enum NotamTextUtil {
    /// Collapses runs of horizontal whitespace to one space and trims each line;
    /// keeps line breaks between non-empty lines and drops blank lines.
    static func normalizeLines(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { collapseSpaces(String($0)) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    /// Collapses all whitespace (including line breaks) to single spaces and trims.
    static func collapseSpaces(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        var pendingSpace = false
        for ch in text {
            if ch.isNotamSpace || ch.isWhitespace {
                pendingSpace = !out.isEmpty
            } else {
                if pendingSpace { out.append(" "); pendingSpace = false }
                out.append(ch)
            }
        }
        return out
    }

    /// Parses an unsigned integer made only of ASCII digits.
    static func int(_ chars: ArraySlice<Character>) -> Int? {
        guard !chars.isEmpty, chars.count <= 9, chars.allSatisfy(\.isNotamDigit) else { return nil }
        return Int(String(chars))
    }

    /// A decimal number with `.` or `,` as separator.
    static func double(_ text: String) -> Double? {
        let t = text.replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty, t.allSatisfy({ $0.isNotamDigit || $0 == "." }), t.filter({ $0 == "." }).count <= 1,
              t.first != ".", t.last != "." else { return nil }
        return Double(t)
    }

    /// A number in an altitude or height ("1500", "1,500", "1.500", "152.4").
    ///
    /// Altitudes and heights are whole feet or metres in practice, so a `,` or `.`
    /// followed by groups of exactly three digits is a thousands separator
    /// ("2,500FT" is 2500 ft, never 2.5 ft); anything else is a decimal separator.
    static func altitudeNumber(_ text: String) -> Double? {
        for separator: Character in [",", "."] where text.contains(separator) {
            let groups = text.split(separator: separator, omittingEmptySubsequences: false)
            let other: Character = separator == "," ? "." : ","
            guard groups.count >= 2, !text.contains(other),
                  let first = groups.first, (1...3).contains(first.count),
                  groups.allSatisfy({ $0.allSatisfy(\.isNotamDigit) }),
                  groups.dropFirst().allSatisfy({ $0.count == 3 }) else { continue }
            return Double(groups.joined())
        }
        return double(text)
    }

    /// Deterministic FNV-1a hash (Swift's `hashValue` is randomised per process).
    static func stableHash(_ text: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in text.utf8 { h ^= UInt64(b); h = h &* 0x0000_0100_0000_01B3 }
        return String(h, radix: 16, uppercase: true)
    }

    /// ICAO nationality prefix → ISO country code, for the most relevant states.
    static func countryCode(forLocation location: String?) -> String? {
        guard let l = location?.uppercased(), l.count >= 2 else { return nil }
        let table: [String: String] = [
            "EB": "BE", "EL": "LU", "EH": "NL", "LF": "FR", "ED": "DE", "ET": "DE", "EG": "GB", "EI": "IE",
            "LS": "CH", "LO": "AT", "EK": "DK", "LE": "ES", "LI": "IT", "EP": "PL", "LK": "CZ",
        ]
        return table[String(l.prefix(2))]
    }
}
