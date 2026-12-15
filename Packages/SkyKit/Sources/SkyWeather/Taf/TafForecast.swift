import Foundation

/// A possible variation on the prevailing TAF conditions at a given time: a `TEMPO`,
/// `PROB30/40 [TEMPO]` group, or a `BECMG` group whose transition period is in progress.
public struct TafForecastVariation: Hashable, Sendable, Identifiable {
    public var id: Int { group.id }
    /// The change group that produces the variation.
    public var group: TafChangeGroup
    /// The prevailing conditions with the group's changes applied.
    public var conditions: WeatherConditions

    /// Creates a value from already-decoded components.
    public init(group: TafChangeGroup, conditions: WeatherConditions) {
        self.group = group
        self.conditions = conditions
    }

    /// Kind of change group.
    public var indicator: TafChangeIndicator { group.indicator }
    /// 30 or 40 for PROB groups.
    public var probabilityPercent: Int? { group.probabilityPercent }
    /// True for a `BECMG` group in its transition period (old or new conditions may prevail).
    public var isBecomingTransition: Bool { group.indicator == .becoming }
    /// True for `PROB30/40` groups (with or without `TEMPO`).
    public var isProbabilistic: Bool { group.indicator == .probability || group.indicator == .probabilityTemporary }
    /// Flight category of the varied conditions.
    public var flightCategory: WeatherFlightCategory? { conditions.flightCategory }
}

/// What a TAF forecasts at one instant: the prevailing conditions (after `FM` and completed
/// `BECMG` groups) and the list of possible variations.
public struct TafForecastSnapshot: Hashable, Sendable {
    /// The instant described.
    public var time: Date
    /// Prevailing conditions (base, FM and completed BECMG groups applied).
    public var prevailing: WeatherConditions
    /// Possible variations active at `time`.
    public var variations: [TafForecastVariation]

    /// Creates a value from already-decoded components.
    public init(time: Date, prevailing: WeatherConditions, variations: [TafForecastVariation] = []) {
        self.time = time
        self.prevailing = prevailing
        self.variations = variations
    }

    /// Flight category of the prevailing conditions.
    public var prevailingFlightCategory: WeatherFlightCategory? { prevailing.flightCategory }

    /// The worst flight category among the prevailing conditions and all variations.
    public var worstFlightCategory: WeatherFlightCategory? {
        ([prevailing] + variations.map(\.conditions)).compactMap(\.flightCategory).max()
    }

    /// Worst-case ceiling (ft) among prevailing and variations; nil when none forms a ceiling.
    public var lowestCeilingFt: Double? {
        ([prevailing] + variations.map(\.conditions)).compactMap(\.ceilingFt).min()
    }

    /// Worst-case visibility (m) among prevailing and variations.
    public var lowestVisibilityMetres: Double? {
        ([prevailing] + variations.map(\.conditions)).compactMap(\.prevailingVisibilityMetres).min()
    }

    /// Strongest wind or gust (kt) among prevailing and variations.
    public var strongestWindKt: Double? {
        ([prevailing] + variations.map(\.conditions)).compactMap { $0.wind?.maximumSpeedKt }.max()
    }

    /// "Prevailing: …" followed by one line per variation.
    public var plainLanguage: [String] {
        ["Prevailing: " + prevailing.plainLanguageSummary]
            + variations.map(\.group.plainLanguage)
    }
}

/// A time span over which a TAF forecast does not change.
public struct TafTimelineSegment: Hashable, Sendable, Identifiable {
    public var id: Date { start }
    /// Start of the span (inclusive).
    public var start: Date
    /// End of the span (exclusive).
    public var end: Date
    /// The forecast valid throughout the span.
    public var snapshot: TafForecastSnapshot

    /// Creates a value from already-decoded components.
    public init(start: Date, end: Date, snapshot: TafForecastSnapshot) {
        self.start = start
        self.end = end
        self.snapshot = snapshot
    }

    /// Worst category including variations.
    public var worstFlightCategory: WeatherFlightCategory? { snapshot.worstFlightCategory }
    /// Category of the prevailing conditions.
    public var prevailingFlightCategory: WeatherFlightCategory? { snapshot.prevailingFlightCategory }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

extension Taf {
    /// The forecast at `date`, or nil outside the validity period (or for NIL/cancelled TAFs).
    ///
    /// Semantics: an `FM` group replaces all earlier conditions from its time on; a `BECMG`
    /// group's changes are prevailing after its end, and during its period they are listed as a
    /// variation (either old or new conditions may occur); `TEMPO` and `PROB` groups are
    /// variations during their period. Variation conditions are the prevailing conditions
    /// with the group's elements overlaid.
    public func forecast(at date: Date) -> TafForecastSnapshot? {
        guard isValid(at: date) else { return nil }
        var prevailing = base
        var variationGroups: [TafChangeGroup] = []
        for g in changeGroups {
            guard let start = g.start else { continue }
            switch g.indicator {
            case .from:
                if start <= date {
                    prevailing = prevailing.replacedByFromGroup(g.conditions)
                    variationGroups.removeAll()
                }
            case .becoming:
                if let end = g.end, end > start {
                    if end <= date {
                        prevailing = prevailing.applying(g.conditions)
                    } else if start <= date {
                        variationGroups.append(g)
                    }
                } else if start <= date {
                    prevailing = prevailing.applying(g.conditions)
                }
            case .temporary, .probability, .probabilityTemporary:
                if g.covers(date) { variationGroups.append(g) }
            }
        }
        let variations = variationGroups.map {
            TafForecastVariation(group: $0, conditions: prevailing.applying($0.conditions))
        }
        return TafForecastSnapshot(time: date, prevailing: prevailing, variations: variations)
    }

    /// The forecast split into spans of unchanging conditions between `start` and `end`
    /// (clipped to the validity period). Adjacent identical spans are merged.
    public func timeline(from start: Date, to end: Date) -> [TafTimelineSegment] {
        let windowStart = max(start, validFrom ?? start)
        let windowEnd = min(end, validUntil ?? end)
        guard windowStart < windowEnd else { return [] }
        var points: Set<Date> = [windowStart]
        for g in changeGroups {
            for t in [g.start, g.end].compactMap({ $0 }) where t > windowStart && t < windowEnd {
                points.insert(t)
            }
        }
        let sorted = points.sorted()
        var segments: [TafTimelineSegment] = []
        for (k, s) in sorted.enumerated() {
            let e = k + 1 < sorted.count ? sorted[k + 1] : windowEnd
            guard let snap = forecast(at: s) else { continue }
            if var last = segments.last, last.end == s, last.snapshot.prevailing == snap.prevailing,
               last.snapshot.variations.map(\.id) == snap.variations.map(\.id),
               last.snapshot.variations.map(\.conditions) == snap.variations.map(\.conditions) {
                last.end = e
                segments[segments.count - 1] = last
            } else {
                segments.append(TafTimelineSegment(start: s, end: e, snapshot: snap))
            }
        }
        return segments
    }

    /// The whole validity period as a timeline.
    public var timeline: [TafTimelineSegment] {
        guard let f = validFrom, let u = validUntil else { return [] }
        return timeline(from: f, to: u)
    }

    /// The worst flight category forecast at any time in `[start, end]`, including TEMPO,
    /// PROB and BECMG-transition variations. When `end <= start` the instant `start` is used.
    public func worstFlightCategory(from start: Date, to end: Date) -> WeatherFlightCategory? {
        if end <= start { return forecast(at: start)?.worstFlightCategory }
        return timeline(from: start, to: end).compactMap(\.worstFlightCategory).max()
    }

    /// The worst prevailing (ignoring TEMPO/PROB) flight category in `[start, end]`.
    public func worstPrevailingFlightCategory(from start: Date, to end: Date) -> WeatherFlightCategory? {
        if end <= start { return forecast(at: start)?.prevailingFlightCategory }
        return timeline(from: start, to: end).compactMap(\.prevailingFlightCategory).max()
    }
}
