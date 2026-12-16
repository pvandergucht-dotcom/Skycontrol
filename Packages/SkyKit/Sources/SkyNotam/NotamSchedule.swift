import Foundation
import SkyCore

/// Best-effort interpretation of NOTAM item D (the activity schedule inside B–C).
///
/// Understood forms (UTC times): `H24`, `DAILY 0700-1500`, `DLY 0700-1500`,
/// `0600-1800`, `MON-FRI 0800-1600`, `MON WED FRI 0800-1200 1300-1700`,
/// `MON-FRI 0700-1100 AND 1300-1700`, `MON-FRI 0700-1100, SAT 0900-1200`,
/// `DAILY 0800-1600 EXC SUN`, `DAILY 0800-1200 EXC SUN, SAT 1300-1500`,
/// `0800-1600 MON-FRI` (days after the times), `08:00-16:00`, `SR-SS`,
/// `SR MINUS30-SS PLUS30`, `HJ`, `HN`, `DEC 15 16 0800-1200`, `DEC 15-17 0800-1200`,
/// `DEC 15 0800-1200 17 0900-1100`, `DEC 30-JAN 02 0900-1500`,
/// `DEC 15 0800-DEC 17 1600` (one continuous period) and ranges crossing
/// midnight (`2200-0600`, starting on the listed day).
///
/// Anything else — including ambiguous exception lists such as
/// `DAILY 0800-1200 EXC SUN SAT 1300-1500` — leaves `isInterpreted == false`;
/// callers must then treat the NOTAM as possibly active during its whole B–C validity.
public struct NotamSchedule: Codable, Hashable, Sendable {
    /// ISO weekday (Monday = 1).
    public enum Weekday: Int, Codable, Sendable, CaseIterable, Comparable {
        case monday = 1, tuesday, wednesday, thursday, friday, saturday, sunday

        /// "MON".
        public var abbreviation: String { ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"][rawValue - 1] }
        /// "Mon".
        public var displayName: String { ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][rawValue - 1] }

        public static func < (a: Weekday, b: Weekday) -> Bool { a.rawValue < b.rawValue }

        init?(token: String) {
            guard token.count >= 3, let i = ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"].firstIndex(of: String(token.prefix(3))) else { return nil }
            let full = ["MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY", "SUNDAY"][i]
            guard token.count == 3 || token == full else { return nil }
            self.init(rawValue: i + 1)
        }
    }

    /// A calendar day without year (schedules repeat within the B–C window).
    public struct MonthDay: Codable, Hashable, Sendable, Comparable {
        public var month: Int
        public var day: Int
        public init(month: Int, day: Int) {
            self.month = month
            self.day = day
        }
        public static func < (a: MonthDay, b: MonthDay) -> Bool { (a.month, a.day) < (b.month, b.day) }
        /// "15 Dec".
        public var displayText: String { "\(day) \(NotamUTC.monthDisplayNames[notamSafe: month - 1] ?? "?")" }

        /// The following calendar day (31 Dec → 1 Jan; 29 Feb accepted).
        var next: MonthDay {
            let lengths = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
            if day >= (lengths[notamSafe: month - 1] ?? 31) { return MonthDay(month: month % 12 + 1, day: 1) }
            return MonthDay(month: month, day: day + 1)
        }
    }

    /// A time of day: UTC clock time, or relative to sunrise/sunset at the NOTAM position.
    public enum TimeOfDay: Codable, Hashable, Sendable {
        /// Minutes after 00:00 UTC (0…1440).
        case utc(minutes: Int)
        case sunrise(offsetMinutes: Int)
        case sunset(offsetMinutes: Int)

        /// "08:00", "SR", "SS-30".
        public var displayText: String {
            switch self {
            case .utc(let m): return String(format: "%02d:%02d", m / 60, m % 60)
            case .sunrise(let o): return o == 0 ? "SR" : "SR\(o > 0 ? "+" : "")\(o)"
            case .sunset(let o): return o == 0 ? "SS" : "SS\(o > 0 ? "+" : "")\(o)"
            }
        }

        func resolve(on day: Date, at coordinate: Coordinate) -> Date? {
            switch self {
            case .utc(let m): return day.addingTimeInterval(TimeInterval(m * 60))
            case .sunrise(let o):
                return SunCalculator.sunTimes(on: day, at: coordinate).sunrise?.addingTimeInterval(TimeInterval(o * 60))
            case .sunset(let o):
                return SunCalculator.sunTimes(on: day, at: coordinate).sunset?.addingTimeInterval(TimeInterval(o * 60))
            }
        }
    }

    /// A daily period; an end before the start runs past midnight into the next day.
    public struct TimeRange: Codable, Hashable, Sendable {
        public var start: TimeOfDay
        public var end: TimeOfDay
        public init(start: TimeOfDay, end: TimeOfDay) {
            self.start = start
            self.end = end
        }
        public static let wholeDay = TimeRange(start: .utc(minutes: 0), end: .utc(minutes: 1440))
        /// "08:00–16:00".
        public var displayText: String { self == .wholeDay ? "H24" : "\(start.displayText)–\(end.displayText)" }
    }

    /// Days selected by weekday and/or calendar date, with their time ranges.
    public struct Rule: Codable, Hashable, Sendable {
        /// Empty = every weekday.
        public var weekdays: Set<Weekday>
        /// Empty = any date.
        public var dates: Set<MonthDay>
        public var excludedWeekdays: Set<Weekday>
        public var excludedDates: Set<MonthDay>
        public var ranges: [TimeRange]

        public init(weekdays: Set<Weekday> = [], dates: Set<MonthDay> = [], excludedWeekdays: Set<Weekday> = [],
                    excludedDates: Set<MonthDay> = [], ranges: [TimeRange]) {
            self.weekdays = weekdays
            self.dates = dates
            self.excludedWeekdays = excludedWeekdays
            self.excludedDates = excludedDates
            self.ranges = ranges
        }

        /// Whether the rule applies on the UTC day starting at `day`.
        public func applies(on day: Date) -> Bool {
            let c = NotamUTC.components(day)
            let wd = Weekday(rawValue: NotamUTC.isoWeekday(day)) ?? .monday
            let md = MonthDay(month: c.month ?? 0, day: c.day ?? 0)
            if !weekdays.isEmpty && !weekdays.contains(wd) { return false }
            if !dates.isEmpty && !dates.contains(md) { return false }
            return !excludedWeekdays.contains(wd) && !excludedDates.contains(md)
        }

        /// "Mon–Fri 08:00–16:00", "Daily 07:00–15:00 except Sun".
        public var displayText: String {
            var parts: [String] = []
            if weekdays.isEmpty && dates.isEmpty { parts.append("Daily") }
            if !dates.isEmpty { parts.append(NotamSchedule.datesText(dates)) }
            if !weekdays.isEmpty { parts.append(NotamSchedule.weekdaysText(weekdays)) }
            parts.append(ranges.map(\.displayText).joined(separator: ", "))
            var excl: [String] = []
            if !excludedWeekdays.isEmpty { excl.append(NotamSchedule.weekdaysText(excludedWeekdays)) }
            if !excludedDates.isEmpty { excl.append(NotamSchedule.datesText(excludedDates)) }
            if !excl.isEmpty { parts.append("except " + excl.joined(separator: ", ")) }
            return parts.joined(separator: " ")
        }
    }

    /// One continuous period, e.g. `DEC 15 0800-DEC 17 1600`.
    public struct Span: Codable, Hashable, Sendable {
        public var start: MonthDay
        public var startMinutes: Int
        public var end: MonthDay
        public var endMinutes: Int
        public init(start: MonthDay, startMinutes: Int, end: MonthDay, endMinutes: Int) {
            self.start = start
            self.startMinutes = startMinutes
            self.end = end
            self.endMinutes = endMinutes
        }
        /// "15 Dec 08:00 – 17 Dec 16:00".
        public var displayText: String {
            "\(start.displayText) \(TimeOfDay.utc(minutes: startMinutes).displayText) – \(end.displayText) \(TimeOfDay.utc(minutes: endMinutes).displayText)"
        }
    }

    /// Item D as published.
    public var text: String
    /// Day selections with their daily periods.
    public var rules: [Rule]
    /// Continuous multi-day periods.
    public var spans: [Span]
    /// False when the text could not be understood ("schedule not interpreted").
    public var isInterpreted: Bool
    /// Why interpretation failed (for display / debugging).
    public var interpretationNote: String?

    /// Default position for SR/SS when the NOTAM has none (Brussels).
    public static let defaultSunReference = Coordinate(latitude: 50.85, longitude: 4.35)

    public init(text: String) {
        self.text = NotamTextUtil.collapseSpaces(text)
        var parser = ScheduleParser(text: self.text)
        if let (rules, spans) = parser.run() {
            self.rules = rules
            self.spans = spans
            self.isInterpreted = true
            self.interpretationNote = nil
        } else {
            self.rules = []
            self.spans = []
            self.isInterpreted = false
            self.interpretationNote = parser.failure ?? "Schedule not interpreted"
        }
    }

    /// Readable schedule ("Mon–Fri 08:00–16:00 UTC"), or the raw text marked as not interpreted.
    public var displayText: String {
        guard isInterpreted else { return "\(text) (schedule not interpreted)" }
        let parts = rules.map(\.displayText) + spans.map(\.displayText)
        return parts.joined(separator: "; ") + " UTC"
    }

    /// Active periods intersected with `interval`, merged and sorted. Empty when
    /// the schedule is not interpreted (check `isInterpreted`). Day rules are
    /// evaluated for at most ~10 years from the start of `interval`.
    /// - Parameter coordinate: position for sunrise/sunset (defaults to Brussels).
    public func activePeriods(in interval: DateInterval, at coordinate: Coordinate? = nil) -> [DateInterval] {
        guard isInterpreted else { return [] }
        let coord = coordinate ?? Self.defaultSunReference
        var out: [DateInterval] = []
        func add(_ s: Date, _ e: Date) {
            let cs = max(s, interval.start), ce = min(e, interval.end)
            if ce > cs, let i = NotamUTC.interval(cs, ce) { out.append(i) }
        }
        var day = NotamUTC.startOfDay(interval.start).addingTimeInterval(-86_400)
        var guardCount = 0
        while day < interval.end && guardCount < 4000 {
            for rule in rules where rule.applies(on: day) {
                for r in rule.ranges {
                    guard let s = r.start.resolve(on: day, at: coord), var e = r.end.resolve(on: day, at: coord) else { continue }
                    if e <= s {
                        guard let next = r.end.resolve(on: day.addingTimeInterval(86_400), at: coord) else { continue }
                        e = next
                    }
                    add(s, e)
                }
            }
            day = day.addingTimeInterval(86_400)
            guardCount += 1
        }
        if !spans.isEmpty {
            let y0 = NotamUTC.components(interval.start).year ?? 2000
            let y1 = NotamUTC.components(interval.end).year ?? y0
            for span in spans {
                for year in (y0 - 1)...max(y0 - 1, y1) {
                    let endYear = span.end < span.start ? year + 1 : year
                    guard let s = NotamUTC.date(year: year, month: span.start.month, day: span.start.day)?
                        .addingTimeInterval(TimeInterval(span.startMinutes * 60)),
                        let e = NotamUTC.date(year: endYear, month: span.end.month, day: span.end.day)?
                        .addingTimeInterval(TimeInterval(span.endMinutes * 60)) else { continue }
                    add(s, e)
                }
            }
        }
        return NotamUTC.merge(out)
    }

    /// Whether the schedule is active at `date`; nil when not interpreted.
    public func isActive(at date: Date, coordinate: Coordinate? = nil) -> Bool? {
        guard isInterpreted else { return nil }
        guard let window = NotamUTC.interval(date.addingTimeInterval(-2 * 86_400), date.addingTimeInterval(60)) else { return nil }
        return activePeriods(in: window, at: coordinate).contains { $0.start <= date && date < $0.end }
    }

    // MARK: - Display helpers

    static func weekdaysText(_ days: Set<Weekday>) -> String {
        let sorted = days.sorted()
        var runs: [[Weekday]] = []
        for d in sorted {
            if let last = runs.last?.last, last.rawValue + 1 == d.rawValue { runs[runs.count - 1].append(d) } else { runs.append([d]) }
        }
        return runs.map { run in
            guard let f = run.first, let l = run.last else { return "" }
            return run.count >= 3 ? "\(f.displayName)–\(l.displayName)" : run.map(\.displayName).joined(separator: ", ")
        }.joined(separator: ", ")
    }

    static func datesText(_ dates: Set<MonthDay>) -> String {
        let sorted = dates.sorted()
        var runs: [[MonthDay]] = []
        for d in sorted {
            if let last = runs.last?.last, last.next == d { runs[runs.count - 1].append(d) } else { runs.append([d]) }
        }
        return runs.map { run in
            guard let f = run.first, let l = run.last else { return "" }
            if run.count >= 3 {
                return f.month == l.month ? "\(f.day)–\(l.displayText)" : "\(f.displayText)–\(l.displayText)"
            }
            return run.map(\.displayText).joined(separator: ", ")
        }.joined(separator: ", ")
    }
}

// MARK: - Tokeniser / parser

extension NotamSchedule.Rule {
    /// No day selection and no exceptions ("0800-1600" on its own).
    var isUnrestricted: Bool { weekdays.isEmpty && dates.isEmpty && excludedWeekdays.isEmpty && excludedDates.isEmpty }
}

struct ScheduleParser {
    var tokens: [String]
    var i = 0
    var failure: String?

    var rules: [NotamSchedule.Rule] = []
    var spans: [NotamSchedule.Span] = []
    var weekdays = Set<NotamSchedule.Weekday>()
    var dates = Set<NotamSchedule.MonthDay>()
    var exclWeekdays = Set<NotamSchedule.Weekday>()
    var exclDates = Set<NotamSchedule.MonthDay>()
    var explicitDaily = false
    var month: Int?
    var exclusionMode = false
    var lastWasRanges = false
    /// Index of an unrestricted rule whose times came first ("0800-1600 MON-FRI"):
    /// day selectors that follow it without times of their own belong to it.
    var trailingTarget: Int?

    init(text: String) {
        var s = text.uppercased()
        // "," and ";" separate groups ("MON-FRI 0800-1600, SAT 0900-1200") and are kept as "," tokens.
        for (from, to) in [(",", " , "), (";", " , "), ("–", " - "), ("—", " - "), ("-", " - "), ("&", " AND "), (".", " ")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        var toks: [String] = []
        for raw in s.split(whereSeparator: { $0.isWhitespace }) {
            var t = String(raw)
            let isClock: (Substring) -> Bool = { part in !part.isEmpty && part.allSatisfy { ch in ch.isNotamDigit || ch == ":" } }
            // "0800Z" / "0800UTC" → "0800".
            if t.count > 3, t.hasSuffix("UTC"), isClock(t.dropLast(3)) { t = String(t.dropLast(3)) }
            if t.count > 1, t.hasSuffix("Z"), isClock(t.dropLast()) { t = String(t.dropLast()) }
            // "08:00" → "0800".
            if t.count == 5, Array(t)[2] == ":", isClock(Substring(t)) { t = t.replacingOccurrences(of: ":", with: "") }
            // "MINUS30" → "MINUS", "30"; "PLUS15" → "PLUS", "15".
            var split = false
            for p in ["MINUS", "PLUS"] where t.hasPrefix(p) && t.count > p.count {
                toks.append(p)
                toks.append(String(t.dropFirst(p.count)))
                split = true
            }
            if !split { toks.append(t) }
        }
        tokens = toks
    }

    var hasPendingSelector: Bool { explicitDaily || !weekdays.isEmpty || !dates.isEmpty }

    mutating func run() -> ([NotamSchedule.Rule], [NotamSchedule.Span])? {
        guard !tokens.isEmpty else { failure = "Empty schedule"; return nil }
        while i < tokens.count {
            let t = tokens[i]
            if ["DAILY", "DLY"].contains(t) {
                // "0800-1600 DAILY": a trailing DAILY only repeats what the bare times say.
                let repeatsBareTimes = lastWasRanges && !hasPendingSelector && !exclusionMode && rules.last?.isUnrestricted == true
                if !repeatsBareTimes { explicitDaily = true; exclusionMode = false; lastWasRanges = false }
                i += 1
            } else if t == "," {
                // A comma after an exception list ends it when a new day group with times follows:
                // "DAILY 0800-1200 EXC SUN, SAT 1300-1500".
                if exclusionTargetsLastRule && selectorsThenTime(from: i + 1) { exclusionMode = false }
                i += 1
            } else if ["EVERY", "DAY", "DAYS", "AND", "UTC", "HR", "HRS", "ON", "ONLY"].contains(t) {
                i += 1
            } else if ["EXC", "EXCEPT"].contains(t) {
                exclusionMode = true; i += 1
            } else if NotamSchedule.Weekday(token: t) != nil {
                guard parseWeekdays() else { return nil }
            } else if let m = Self.month(t) {
                month = m; i += 1
            } else if t.count <= 2, t.allSatisfy(\.isNotamDigit) {
                guard parseDates() else { return nil }
            } else if isTimeStart(t) {
                guard parseRanges() else { return nil }
            } else {
                failure = "Unrecognised term \"\(t)\""
                return nil
            }
        }
        if hasPendingSelector {
            if let t = trailingTarget, !explicitDaily, rules.indices.contains(t) {
                // "0800-1600 MON-FRI": the days qualify the times written before them.
                rules[t].weekdays = weekdays
                rules[t].dates = dates
                rules[t].excludedWeekdays.formUnion(exclWeekdays)
                rules[t].excludedDates.formUnion(exclDates)
            } else {
                // Days listed without times: active the whole day.
                appendRule([.wholeDay])
            }
        }
        guard !rules.isEmpty || !spans.isEmpty else { failure = "No times found"; return nil }
        return (rules, spans)
    }

    static func month(_ t: String) -> Int? {
        guard let idx = NotamUTC.monthAbbreviations.firstIndex(of: String(t.prefix(3))) else { return nil }
        let full = ["JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE", "JULY", "AUGUST", "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER"][idx]
        return t.count == 3 || t == full ? idx + 1 : nil
    }

    func isTimeStart(_ t: String) -> Bool {
        ["SR", "SS", "H24", "HJ", "HN"].contains(t) || (t.count == 4 && t.allSatisfy(\.isNotamDigit))
    }

    func isDaySelector(_ t: String) -> Bool {
        NotamSchedule.Weekday(token: t) != nil || Self.month(t) != nil || (t.count <= 2 && t.allSatisfy(\.isNotamDigit))
    }

    /// True when the tokens from `k` are day selectors (weekdays, months, day numbers,
    /// "-", "AND") directly followed by a time — i.e. a new day group with its own times.
    func selectorsThenTime(from k: Int) -> Bool {
        var j = k
        while j < tokens.count {
            let t = tokens[j]
            if isTimeStart(t) { return true }
            guard t == "-" || t == "AND" || isDaySelector(t) else { return false }
            j += 1
        }
        return false
    }

    /// Exclusions go to the selector being built, or to the last rule when they follow its times.
    var exclusionTargetsLastRule: Bool { exclusionMode && !hasPendingSelector && lastWasRanges && !rules.isEmpty }

    /// Selectors that follow a rule's times without times of their own may qualify that rule.
    mutating func noteTrailingSelector() {
        if lastWasRanges, !hasPendingSelector, let last = rules.last, last.isUnrestricted { trailingTarget = rules.count - 1 }
        lastWasRanges = false
    }

    /// After an exception that follows a rule's times, days directly followed by times are
    /// ambiguous ("DAILY 0800-1200 EXC SUN SAT 1300-1500": is SAT excluded or a new group?).
    /// Refusing to interpret keeps the NOTAM "possibly active" instead of guessing.
    mutating func rejectAmbiguousException() -> Bool {
        guard selectorsThenTime(from: i) else { return true }
        failure = "Ambiguous exception list (use a comma before a new day group)"
        return false
    }

    mutating func parseWeekdays() -> Bool {
        guard let first = NotamSchedule.Weekday(token: tokens[i]) else { return false }
        var days: [NotamSchedule.Weekday] = [first]
        i += 1
        if i + 1 < tokens.count, tokens[i] == "-", let last = NotamSchedule.Weekday(token: tokens[i + 1]) {
            days = []
            var d = first.rawValue
            for _ in 0..<7 {
                if let wd = NotamSchedule.Weekday(rawValue: d) { days.append(wd) }
                if d == last.rawValue { break }
                d = d % 7 + 1
            }
            i += 2
        }
        if exclusionTargetsLastRule {
            rules[rules.count - 1].excludedWeekdays.formUnion(days)
            return rejectAmbiguousException()
        } else if exclusionMode {
            exclWeekdays.formUnion(days)
        } else {
            noteTrailingSelector()
            weekdays.formUnion(days)
        }
        return true
    }

    mutating func parseDates() -> Bool {
        guard let m = month else { failure = "Day number without a month"; return false }
        guard let d1 = Int(tokens[i]), (1...31).contains(d1) else { failure = "Invalid day \(tokens[i])"; return false }
        let startDay = NotamSchedule.MonthDay(month: m, day: d1)
        i += 1
        // Continuous span: "DEC 15 0800-DEC 17 1600" is handled in parseRanges; here only date ranges.
        var endDay = startDay
        if i + 1 < tokens.count, tokens[i] == "-" {
            let n = tokens[i + 1]
            if n.count <= 2, n.allSatisfy(\.isNotamDigit), let d2 = Int(n), (1...31).contains(d2) {
                endDay = NotamSchedule.MonthDay(month: m, day: d2)
                i += 2
            } else if let m2 = Self.month(n), i + 2 < tokens.count, let d2 = Int(tokens[i + 2]), tokens[i + 2].count <= 2, (1...31).contains(d2) {
                endDay = NotamSchedule.MonthDay(month: m2, day: d2)
                month = m2
                i += 3
            }
        }
        var days: [NotamSchedule.MonthDay] = [startDay]
        var cur = startDay
        var count = 0
        while cur != endDay && count < 370 { cur = cur.next; days.append(cur); count += 1 }
        if exclusionTargetsLastRule {
            rules[rules.count - 1].excludedDates.formUnion(days)
            return rejectAmbiguousException()
        } else if exclusionMode {
            exclDates.formUnion(days)
        } else {
            noteTrailingSelector()
            dates.formUnion(days)
        }
        return true
    }

    mutating func parseTimePoint() -> NotamSchedule.TimeOfDay? {
        guard i < tokens.count else { return nil }
        let t = tokens[i]
        if t.count == 4, t.allSatisfy(\.isNotamDigit), let v = Int(t) {
            let h = v / 100, m = v % 100
            guard h <= 24, m <= 59, !(h == 24 && m != 0) else { return nil }
            i += 1
            return .utc(minutes: h * 60 + m)
        }
        if t == "SR" || t == "SS" {
            i += 1
            var offset = 0
            if i + 1 < tokens.count, tokens[i] == "MINUS" || tokens[i] == "PLUS", let o = Int(tokens[i + 1]), o <= 600 {
                offset = tokens[i] == "MINUS" ? -o : o
                i += 2
            }
            return t == "SR" ? .sunrise(offsetMinutes: offset) : .sunset(offsetMinutes: offset)
        }
        return nil
    }

    mutating func parseRanges() -> Bool {
        var ranges: [NotamSchedule.TimeRange] = []
        while i < tokens.count {
            let t = tokens[i]
            // "0700-1100 AND 1300-1700", "0700-1100, 1300-1700": more periods of the same days.
            if t == "," || t == "AND", !ranges.isEmpty, i + 1 < tokens.count, isTimeStart(tokens[i + 1]) { i += 1; continue }
            if t == "H24" { ranges.append(.wholeDay); i += 1; continue }
            if t == "HJ" { ranges.append(.init(start: .sunrise(offsetMinutes: 0), end: .sunset(offsetMinutes: 0))); i += 1; continue }
            if t == "HN" { ranges.append(.init(start: .sunset(offsetMinutes: 0), end: .sunrise(offsetMinutes: 0))); i += 1; continue }
            guard isTimeStart(t) else { break }
            guard let start = parseTimePoint() else { failure = "Invalid time \(t)"; return false }
            guard i < tokens.count, tokens[i] == "-" else { failure = "Time without end"; return false }
            i += 1
            // Continuous span across dates: "DEC 15 0800-DEC 17 1600" / "15 0800-17 1600".
            if i < tokens.count, Self.month(tokens[i]) != nil || (tokens[i].count <= 2 && tokens[i].allSatisfy(\.isNotamDigit)) {
                return parseSpan(start: start)
            }
            guard let end = parseTimePoint() else { failure = "Invalid end time"; return false }
            ranges.append(.init(start: start, end: end))
        }
        guard !ranges.isEmpty else { failure = "No time range"; return false }
        appendRule(ranges)
        return true
    }

    mutating func parseSpan(start: NotamSchedule.TimeOfDay) -> Bool {
        guard case .utc(let startMinutes) = start, dates.count == 1, let startDay = dates.first, weekdays.isEmpty else {
            failure = "Unsupported continuous period"; return false
        }
        var m = month ?? startDay.month
        if let mm = Self.month(tokens[i]) { m = mm; i += 1 }
        guard i < tokens.count, tokens[i].count <= 2, let d = Int(tokens[i]), (1...31).contains(d) else {
            failure = "Invalid end date"; return false
        }
        i += 1
        guard let endPoint = parseTimePoint(), case .utc(let endMinutes) = endPoint else { failure = "Invalid end time"; return false }
        month = m
        spans.append(.init(start: startDay, startMinutes: startMinutes, end: .init(month: m, day: d), endMinutes: endMinutes))
        dates = []; weekdays = []; explicitDaily = false; exclWeekdays = []; exclDates = []
        exclusionMode = false; lastWasRanges = true; trailingTarget = nil
        return true
    }

    mutating func appendRule(_ ranges: [NotamSchedule.TimeRange]) {
        rules.append(.init(weekdays: weekdays, dates: dates, excludedWeekdays: exclWeekdays, excludedDates: exclDates, ranges: ranges))
        weekdays = []; dates = []; exclWeekdays = []; exclDates = []; explicitDaily = false
        exclusionMode = false; lastWasRanges = true; trailingTarget = nil
    }
}
