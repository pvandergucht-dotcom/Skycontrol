import Foundation

/// A UTC clock time in ATS-message notation (`HHMM`): the EOBT of item 13, the
/// actual departure time of a DEP message or the arrival time of an ARR message.
///
/// Values are stored exactly as given so a malformed time (for example parsed
/// from `2460`) can still be represented and reported by the validator. Use
/// `isValid` to check the 0000–2359 range.
public struct FPLTimeOfDay: Codable, Hashable, Sendable, Comparable, CustomStringConvertible {
    /// Hours, 0–23 for a valid time.
    public var hour: Int
    /// Minutes, 0–59 for a valid time.
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    /// The UTC time of `date`. Seconds are dropped (10:00:59 → 1000).
    public init(date: Date) {
        let c = FPLText.utc.dateComponents([.hour, .minute], from: date)
        self.init(hour: c.hour ?? 0, minute: c.minute ?? 0)
    }

    /// Parses `HHMM`; also tolerates `HH:MM`, `HHMMZ` and `HHMM UTC`.
    /// Returns nil unless exactly four digits remain. Out-of-range values are
    /// kept (check `isValid`).
    public init?(hhmm text: String) {
        var s = FPLText.collapse(text.uppercased())
        if s.hasSuffix("UTC") { s = String(s.dropLast(3)) }
        if s.hasSuffix("Z") { s = String(s.dropLast()) }
        s = s.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: " ", with: "")
        guard s.count == 4, FPLText.allDigits(s), let h = Int(s.prefix(2)), let m = Int(s.suffix(2)) else { return nil }
        self.init(hour: h, minute: m)
    }

    public static let midnight = FPLTimeOfDay(hour: 0, minute: 0)

    /// True for 0000–2359.
    public var isValid: Bool { (0...23).contains(hour) && (0...59).contains(minute) }

    /// `1000`. Out-of-range components are clamped to two digits each.
    public var hhmm: String {
        FPLText.pad(FPLText.clamp(hour, 0, 99), 2) + FPLText.pad(FPLText.clamp(minute, 0, 99), 2)
    }

    /// `10:00 UTC`.
    public var displayText: String {
        FPLText.pad(FPLText.clamp(hour, 0, 99), 2) + ":" + FPLText.pad(FPLText.clamp(minute, 0, 99), 2) + " UTC"
    }

    /// Minutes after 00:00 UTC.
    public var minutesSinceMidnight: Int {
        FPLText.clamp(hour, -10_000, 10_000) * 60 + FPLText.clamp(minute, -10_000, 10_000)
    }

    /// The time `minutes` later, wrapping around midnight.
    public func adding(minutes: Int) -> FPLTimeOfDay {
        let base = ((minutesSinceMidnight % 1440) + 1440) % 1440
        let delta = ((minutes % 1440) + 1440) % 1440
        let t = (base + delta) % 1440
        return FPLTimeOfDay(hour: t / 60, minute: t % 60)
    }

    /// The instant this time denotes on `day` (UTC); nil if either is invalid.
    public func date(on day: FPLDateOfFlight) -> Date? {
        guard isValid, let d = day.date else { return nil }
        return d.addingTimeInterval(TimeInterval(minutesSinceMidnight * 60))
    }

    public var description: String { hhmm }

    public static func < (lhs: FPLTimeOfDay, rhs: FPLTimeOfDay) -> Bool {
        lhs.minutesSinceMidnight < rhs.minutesSinceMidnight
    }
}

/// A duration in ATS-message notation (`HHMM` hours and minutes): total EET
/// (item 16), EET/ estimates (item 18) and fuel endurance (item 19 E/).
public struct FPLDuration: Codable, Hashable, Sendable, Comparable, CustomStringConvertible {
    /// How seconds are converted to whole minutes.
    public enum Rounding: String, Codable, CaseIterable, Sendable {
        /// Nearest minute — used for elapsed times (EET).
        case nearest
        /// Whole minutes only — conservative, used for fuel endurance.
        case down
        case up
    }

    public var totalMinutes: Int

    public init(totalMinutes: Int) { self.totalMinutes = totalMinutes }

    public init(hours: Int, minutes: Int) {
        self.totalMinutes = FPLText.clamp(hours, -100_000, 100_000) * 60 + FPLText.clamp(minutes, -100_000, 100_000)
    }

    /// Converts seconds. Negative or non-finite input gives zero.
    public init(seconds: TimeInterval, rounding: Rounding = .nearest) {
        guard seconds.isFinite, seconds > 0 else { self.totalMinutes = 0; return }
        let m = min(seconds, 1e9) / 60
        let r: Double
        switch rounding {
        case .nearest: r = m.rounded()
        case .down: r = (m + 1e-6).rounded(.down)
        case .up: r = (m - 1e-6).rounded(.up)
        }
        self.totalMinutes = Int(max(0, r))
    }

    /// Parses `HHMM` (four digits, minutes 00–59). `0035` → 35 min, `0430` → 4 h 30.
    public init?(hhmm text: String) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count == 4, FPLText.allDigits(s), let h = Int(s.prefix(2)), let m = Int(s.suffix(2)), m < 60 else { return nil }
        self.totalMinutes = h * 60 + m
    }

    public static let zero = FPLDuration(totalMinutes: 0)

    public var hours: Int { totalMinutes / 60 }
    public var minutes: Int { totalMinutes % 60 }
    public var seconds: TimeInterval { TimeInterval(totalMinutes) * 60 }

    /// Fits the four-digit field (0000–9959).
    public var isRepresentable: Bool { (0...5999).contains(totalMinutes) }

    /// `0035`, `0430`. Clamped to 0000–9959.
    public var hhmm: String {
        let t = FPLText.clamp(totalMinutes, 0, 5999)
        return FPLText.pad(t / 60, 2) + FPLText.pad(t % 60, 2)
    }

    /// `0:35`, `4:30`.
    public var displayText: String {
        let t = max(0, totalMinutes)
        return "\(t / 60):" + FPLText.pad(t % 60, 2)
    }

    public var description: String { hhmm }

    public static func < (lhs: FPLDuration, rhs: FPLDuration) -> Bool { lhs.totalMinutes < rhs.totalMinutes }

    public static func + (lhs: FPLDuration, rhs: FPLDuration) -> FPLDuration {
        FPLDuration(totalMinutes: lhs.totalMinutes &+ rhs.totalMinutes)
    }
}

/// The date of flight of item 18 `DOF/` (`YYMMDD`, UTC).
///
/// ICAO Doc 4444 requires DOF/ when a flight plan is filed more than 24 hours
/// before the EOBT; including it in every plan is permitted and removes any
/// ambiguity, which is why SkyControl always includes it by default.
public struct FPLDateOfFlight: Codable, Hashable, Sendable, Comparable, CustomStringConvertible {
    /// Full year, e.g. 2026.
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The UTC calendar date of `date`.
    public init(date: Date) {
        let c = FPLText.utc.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 2000, month: c.month ?? 1, day: c.day ?? 1)
    }

    /// Parses `YYMMDD` (two-digit years are taken as 20YY). Values are kept as
    /// written; check `isValid`.
    public init?(text: String) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count == 6, FPLText.allDigits(s),
              let yy = Int(s.prefix(2)), let mm = Int(s.dropFirst(2).prefix(2)), let dd = Int(s.suffix(2)) else { return nil }
        self.init(year: 2000 + yy, month: mm, day: dd)
    }

    /// `261215`.
    public var text: String {
        FPLText.pad(((year % 100) + 100) % 100, 2) + FPLText.pad(FPLText.clamp(month, 0, 99), 2)
            + FPLText.pad(FPLText.clamp(day, 0, 99), 2)
    }

    /// A real calendar date.
    public var isValid: Bool {
        guard (1...12).contains(month), (1...31).contains(day), (1900...2999).contains(year),
              let d = FPLText.utc.date(from: DateComponents(year: year, month: month, day: day)) else { return false }
        let c = FPLText.utc.dateComponents([.year, .month, .day], from: d)
        return c.year == year && c.month == month && c.day == day
    }

    /// 00:00 UTC on this date.
    public var date: Date? {
        guard isValid else { return nil }
        return FPLText.utc.date(from: DateComponents(year: year, month: month, day: day))
    }

    /// `15 DEC 2026`.
    public var displayText: String {
        guard isValid else { return text }
        return "\(day) \(FPLText.monthAbbreviations[month - 1]) \(year)"
    }

    /// The date `days` later (negative for earlier); nil if invalid.
    public func adding(days: Int) -> FPLDateOfFlight? {
        guard let d = date, let n = FPLText.utc.date(byAdding: .day, value: days, to: d) else { return nil }
        return FPLDateOfFlight(date: n)
    }

    public var description: String { text }

    public static func < (lhs: FPLDateOfFlight, rhs: FPLDateOfFlight) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}
