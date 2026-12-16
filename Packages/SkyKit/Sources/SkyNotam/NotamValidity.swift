import Foundation
import SkyCore

/// Whether a NOTAM is in force at a given moment — drives map colouring and list badges.
public enum NotamActivity: String, Codable, Sendable, CaseIterable {
    /// Before item B.
    case notYetActive
    /// Within B–C and inside the item D schedule (or there is no schedule).
    case active
    /// Within B–C but the schedule could not be interpreted, or the estimated
    /// (`EST`) end has passed without a replacement: treat as active.
    case possiblyActive
    /// Within B–C but outside the item D schedule.
    case inactive
    /// After item C.
    case expired
    /// A NOTAMC — it cancels another NOTAM and is never itself "active".
    case cancellation

    /// "Active", "Possibly active", …
    public var displayName: String {
        switch self {
        case .notYetActive: "Not yet active"
        case .active: "Active"
        case .possiblyActive: "Possibly active"
        case .inactive: "Inactive (outside schedule)"
        case .expired: "Expired"
        case .cancellation: "Cancellation"
        }
    }

    /// Active or possibly active — what a pilot must assume is in force.
    public var mustBeConsidered: Bool { self == .active || self == .possiblyActive }
}

extension Notam {
    /// Item D interpreted, or nil when there is no item D.
    public var parsedSchedule: NotamSchedule? {
        guard let s = schedule, !s.isEmpty else { return nil }
        return NotamSchedule(text: s)
    }

    /// True when item D exists but could not be interpreted ("schedule not interpreted").
    public var hasUninterpretedSchedule: Bool { parsedSchedule.map { !$0.isInterpreted } ?? false }

    /// End used for time filtering: nil (open) when permanent, missing or estimated.
    /// An `EST` end is treated as open because the NOTAM stays in force until it
    /// is replaced or cancelled.
    var conservativeEnd: Date? {
        if isPermanent || isEndEstimated { return nil }
        return validUntil
    }

    /// Activity at `date` (UTC instant).
    public func activity(at date: Date) -> NotamActivity {
        if kind == .cancel { return .cancellation }
        if let from = validFrom, date < from { return .notYetActive }
        if !isPermanent, let until = validUntil, date >= until {
            return isEndEstimated ? .possiblyActive : .expired
        }
        guard let sched = parsedSchedule else { return .active }
        guard let active = sched.isActive(at: date, coordinate: scheduleReferencePosition) else { return .possiblyActive }
        return active ? .active : .inactive
    }

    /// Conservative: true when the NOTAM is active or possibly active at `date`.
    public func isActive(at date: Date) -> Bool { activity(at: date).mustBeConsidered }

    /// True when the NOTAM may be in force at some moment of `start…end`
    /// (respecting the item D schedule when it is interpreted).
    public func overlaps(start: Date, end: Date) -> Bool {
        !activePeriods(from: start, to: end).isEmpty
    }

    /// Periods within `start…end` during which the NOTAM is (possibly) in force.
    /// Without an interpretable schedule this is the B–C validity clipped to the window.
    public func activePeriods(from start: Date, to end: Date) -> [DateInterval] {
        guard kind != .cancel else { return [] }
        let a = min(start, end), b = max(start, end)
        let from = max(a, validFrom ?? a)
        let to = min(b, conservativeEnd ?? b)
        guard from <= to else { return [] }
        // An instant exactly at the (exclusive) end of validity is outside it.
        if from == to, let e = conservativeEnd, from >= e { return [] }
        guard let window = NotamUTC.interval(from, to) else { return [] }
        if let sched = parsedSchedule, sched.isInterpreted {
            if window.duration == 0 {
                return sched.isActive(at: window.start, coordinate: scheduleReferencePosition) == true ? [window] : []
            }
            return sched.activePeriods(in: window, at: scheduleReferencePosition)
        }
        return [window]
    }

    /// Position used for sunrise/sunset in item D (Q-line centre, else geometry centre).
    var scheduleReferencePosition: Coordinate? { qLine?.center ?? areas.first?.center }

    /// "15 Dec 2026 08:00 – 31 Dec 2026 16:00 UTC", "15 Dec 2026 08:00–16:00 UTC",
    /// "From 15 Dec 2026 08:00 UTC (permanent)", "… UTC (estimated end)".
    public var validityText: String {
        switch (validFrom, validUntil) {
        case (let b?, _) where isPermanent:
            return "From \(NotamUTC.format(b)) UTC (permanent)"
        case (let b?, let c?):
            let range = NotamUTC.sameDay(b, c)
                ? "\(NotamUTC.format(b))–\(NotamUTC.formatTime(c))"
                : "\(NotamUTC.format(b)) – \(NotamUTC.format(c))"
            return "\(range) UTC" + (isEndEstimated ? " (estimated end)" : "")
        case (let b?, nil):
            return kind == .cancel ? "Effective \(NotamUTC.format(b)) UTC" : "From \(NotamUTC.format(b)) UTC (no end given)"
        case (nil, let c?):
            return "Until \(NotamUTC.format(c)) UTC" + (isEndEstimated ? " (estimated)" : "")
        case (nil, nil):
            return isPermanent ? "Permanent" : "Validity unknown"
        }
    }

    /// Validity plus the schedule, for a detail screen.
    public var fullValidityText: String {
        guard let sched = parsedSchedule else { return validityText }
        return "\(validityText) · \(sched.displayText)"
    }

    /// Short status relative to `now`: "Active · ends in 3 h", "Starts in 2 d 4 h",
    /// "Active · estimated end in 47 d", "Inactive · next active in 40 min", "Expired 2 h ago", …
    public func statusText(at now: Date) -> String {
        let act = activity(at: now)
        switch act {
        case .cancellation:
            return referencedIdentifier.map { "Cancels \($0)" } ?? "Cancellation"
        case .notYetActive:
            guard let b = validFrom else { return act.displayName }
            return "Starts in \(NotamUTC.durationText(b.timeIntervalSince(now)))"
        case .expired:
            guard let c = validUntil else { return act.displayName }
            return "Expired \(NotamUTC.durationText(now.timeIntervalSince(c))) ago"
        case .possiblyActive:
            if !isPermanent, isEndEstimated, let c = validUntil, now >= c { return "Possibly active · estimated end passed" }
            return "Possibly active · schedule not interpreted"
        case .active:
            let horizon = now.addingTimeInterval(14 * 86_400)
            if let current = activePeriods(from: now, to: horizon).first(where: { $0.start <= now && now < $0.end }),
               current.end < horizon {
                return "Active · ends in \(NotamUTC.durationText(current.end.timeIntervalSince(now)))"
            }
            if isEndEstimated, !isPermanent, let c = validUntil, c > now {
                return "Active · estimated end in \(NotamUTC.durationText(c.timeIntervalSince(now)))"
            }
            return isPermanent ? "Active · permanent" : "Active"
        case .inactive:
            let horizon = now.addingTimeInterval(30 * 86_400)
            if let next = activePeriods(from: now, to: horizon).first(where: { $0.start > now }) {
                return "Inactive · next active in \(NotamUTC.durationText(next.start.timeIntervalSince(now)))"
            }
            return act.displayName
        }
    }
}
