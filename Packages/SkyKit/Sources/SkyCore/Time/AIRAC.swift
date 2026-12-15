import Foundation

/// An ICAO AIRAC cycle: a 28-day period starting on a Thursday at 00:00 UTC.
/// Cycles are numbered YYNN where NN counts the cycles that start in year YY.
public struct AIRACCycle: Hashable, Sendable, Comparable, CustomStringConvertible {
    /// Effective date (00:00 UTC).
    public let effectiveDate: Date

    /// AIRAC 2401 became effective on 25 January 2024.
    public static let reference = Date(timeIntervalSince1970: 1_706_140_800)
    public static let cycleLength: TimeInterval = 28 * 86_400

    private init(effectiveDate: Date) { self.effectiveDate = effectiveDate }

    /// The cycle in force at `date`.
    public static func current(at date: Date = Date()) -> AIRACCycle {
        let n = (date.timeIntervalSince(reference) / cycleLength).rounded(.down)
        return AIRACCycle(effectiveDate: reference.addingTimeInterval(n * cycleLength))
    }

    /// Looks up a cycle by its 4-digit ident ("2613").
    public static func cycle(ident: String) -> AIRACCycle? {
        guard ident.count == 4, let yy = Int(ident.prefix(2)), let nn = Int(ident.suffix(2)), nn >= 1, nn <= 14 else { return nil }
        var c = current(at: utcDate(year: 2000 + yy, month: 1, day: 1))
        if c.year < 2000 + yy { c = c.next }
        for _ in 1..<nn { c = c.next }
        return c.ident == ident ? c : nil
    }

    public var expiryDate: Date { effectiveDate.addingTimeInterval(Self.cycleLength) }
    public var next: AIRACCycle { AIRACCycle(effectiveDate: effectiveDate.addingTimeInterval(Self.cycleLength)) }
    public var previous: AIRACCycle { AIRACCycle(effectiveDate: effectiveDate.addingTimeInterval(-Self.cycleLength)) }

    public var year: Int { Self.utc.component(.year, from: effectiveDate) }

    /// "2613".
    public var ident: String {
        let doy = Self.utc.ordinality(of: .day, in: .year, for: effectiveDate) ?? 1
        let index = (doy - 1) / 28 + 1
        return String(format: "%02d%02d", year % 100, index)
    }

    public var description: String { ident }

    public func contains(_ date: Date) -> Bool { date >= effectiveDate && date < expiryDate }

    public static func < (lhs: AIRACCycle, rhs: AIRACCycle) -> Bool { lhs.effectiveDate < rhs.effectiveDate }

    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    static func utcDate(year: Int, month: Int, day: Int) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day))!
    }
}
