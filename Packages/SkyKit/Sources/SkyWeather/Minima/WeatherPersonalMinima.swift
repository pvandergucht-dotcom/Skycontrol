import Foundation
import SkyCore

/// The result of checking weather against a pilot's personal minima.
public struct WeatherVFRAssessment: Hashable, Sendable {
    /// Overall rating, ordered good < marginal < belowMinima.
    public enum Rating: Int, Codable, Hashable, Sendable, CaseIterable, Comparable {
        case good = 0, marginal = 1, belowMinima = 2

        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

        /// "Good", "Marginal", "Below minima".
        public var name: String {
            switch self {
            case .good: "Good"
            case .marginal: "Marginal"
            case .belowMinima: "Below minima"
            }
        }
    }

    /// What a reason is about.
    public enum Factor: String, Codable, Hashable, Sendable, CaseIterable {
        case ceiling, visibility, wind, gust, crosswind, tailwind
        case thunderstorm, convectiveCloud, freezingPrecipitation, hazardousWeather, heavyPrecipitation
        case aerodromeStatus, missingData, forecastUnavailable
    }

    /// One finding.
    public struct Reason: Hashable, Sendable, Identifiable {
        public var id: String { factor.rawValue + "|" + String(rating.rawValue) + "|" + message }
        /// What the finding is about.
        public var factor: Factor
        /// Severity of the finding.
        public var rating: Rating
        /// English explanation, e.g. "ceiling 800 ft below minimum 1500 ft".
        public var message: String

        /// Creates a value from already-decoded components.
        public init(factor: Factor, rating: Rating, message: String) {
            self.factor = factor
            self.rating = rating
            self.message = message
        }
    }

    /// Overall rating (the worst finding).
    public var rating: Rating
    /// Findings, worst first. Empty when everything is comfortably within minima.
    public var reasons: [Reason]
    /// Flight category of the assessed conditions (worst case for forecasts).
    public var flightCategory: WeatherFlightCategory?

    /// Creates a value from already-decoded components.
    public init(rating: Rating = .good, reasons: [Reason] = [], flightCategory: WeatherFlightCategory? = nil) {
        self.rating = rating
        self.reasons = reasons
        self.flightCategory = flightCategory
    }

    /// Builds an assessment whose rating is the worst of its reasons.
    init(reasons: [Reason], flightCategory: WeatherFlightCategory?) {
        var unique: [Reason] = []
        for r in reasons where !unique.contains(r) { unique.append(r) }
        let sorted = unique.enumerated().sorted {
            $0.element.rating != $1.element.rating ? $0.element.rating > $1.element.rating : $0.offset < $1.offset
        }.map(\.element)
        self.init(rating: sorted.map(\.rating).max() ?? .good, reasons: sorted, flightCategory: flightCategory)
    }

    /// One-line summary: "Below minima: ceiling 800 ft below minimum 1500 ft".
    public var summary: String {
        guard let first = reasons.first else { return rating.name }
        return "\(rating.name): \(first.message)"
    }
}

/// A pilot's personal VFR weather minima with "marginal" margins, plus assessment of METARs
/// and TAFs against them.
///
/// Defaults are illustrative values for a low-hours VFR pilot — every pilot should set their
/// own. They are not legal minima (SERA VMC / Part-NCO still apply).
public struct WeatherPersonalMinima: Codable, Hashable, Sendable {
    /// How TAF variations (TEMPO, PROB, BECMG transition) that are below minima count.
    public enum VariationPolicy: String, Codable, Hashable, Sendable, CaseIterable {
        /// They count fully: below minima → below minima.
        case asPrevailing
        /// They are capped at marginal.
        case asMarginal
        /// They are ignored.
        case ignore
    }

    /// Lowest acceptable ceiling, ft above aerodrome level.
    public var minimumCeilingFt: Double
    /// Lowest acceptable visibility, metres.
    public var minimumVisibilityMetres: Double
    /// Maximum crosswind component on the best runway, kt (gust component when gusts are reported).
    public var maximumCrosswindKt: Double
    /// Maximum mean wind speed, kt.
    public var maximumWindKt: Double
    /// Maximum gust, kt (nil = not checked).
    public var maximumGustKt: Double?
    /// Maximum tailwind on the best runway, kt.
    public var maximumTailwindKt: Double
    /// Within this margin above the ceiling minimum the rating is marginal.
    public var ceilingMarginFt: Double
    /// Within this margin above the visibility minimum the rating is marginal.
    public var visibilityMarginMetres: Double
    /// Within this margin below a wind limit (inclusive) the rating is marginal.
    public var windMarginKt: Double
    /// Policy for `TEMPO` groups and `BECMG` transitions.
    public var temporaryPolicy: VariationPolicy
    /// Policy for `PROB30/40` groups.
    public var probabilityPolicy: VariationPolicy

    /// Creates a value from already-decoded components.
    public init(minimumCeilingFt: Double = 1500, minimumVisibilityMetres: Double = 5000, maximumCrosswindKt: Double = 15,
                maximumWindKt: Double = 25, maximumGustKt: Double? = 30, maximumTailwindKt: Double = 5,
                ceilingMarginFt: Double = 500, visibilityMarginMetres: Double = 3000, windMarginKt: Double = 3,
                temporaryPolicy: VariationPolicy = .asPrevailing, probabilityPolicy: VariationPolicy = .asMarginal) {
        self.minimumCeilingFt = minimumCeilingFt
        self.minimumVisibilityMetres = minimumVisibilityMetres
        self.maximumCrosswindKt = maximumCrosswindKt
        self.maximumWindKt = maximumWindKt
        self.maximumGustKt = maximumGustKt
        self.maximumTailwindKt = maximumTailwindKt
        self.ceilingMarginFt = ceilingMarginFt
        self.visibilityMarginMetres = visibilityMarginMetres
        self.windMarginKt = windMarginKt
        self.temporaryPolicy = temporaryPolicy
        self.probabilityPolicy = probabilityPolicy
    }

    /// The default minima.
    public static let standard = WeatherPersonalMinima()

    /// Sets the crosswind limit from an aircraft profile's maximum demonstrated crosswind,
    /// keeping the stricter of the two.
    public func limitedBy(aircraft: AircraftProfile) -> WeatherPersonalMinima {
        var m = self
        m.maximumCrosswindKt = min(maximumCrosswindKt, aircraft.performance.maxCrosswindKt)
        return m
    }

    // MARK: - Assessment

    /// Assesses one set of conditions (a METAR body or a TAF snapshot).
    /// - Parameters:
    ///   - runwayEnds: aerodrome runway ends for crosswind/tailwind checks (skipped when empty).
    ///   - magneticVariation: east positive, for runway ends without a true heading.
    public func assess(_ conditions: WeatherConditions, runwayEnds: [RunwayEnd] = [],
                       magneticVariation: Double = 0) -> WeatherVFRAssessment {
        WeatherVFRAssessment(reasons: reasons(for: conditions, runwayEnds: runwayEnds, magneticVariation: magneticVariation),
                             flightCategory: conditions.flightCategory)
    }

    /// Assesses a METAR. A NIL report is rated below minima (no data).
    /// - Parameters:
    ///   - includeTrends: also assess the `BECMG`/`TEMPO` trend groups according to
    ///     `temporaryPolicy`. Trends are applied in order: a `BECMG` trend becomes the basis of
    ///     the trends that follow it.
    ///   - date: when given ("now"), an observation older than `maximumObservationAge` (or
    ///     without a time) adds a marginal "missing data" finding.
    ///   - maximumObservationAge: seconds; default 90 min.
    public func assess(metar: Metar, runwayEnds: [RunwayEnd] = [], magneticVariation: Double = 0,
                       includeTrends: Bool = true, at date: Date? = nil,
                       maximumObservationAge: TimeInterval = 90 * 60) -> WeatherVFRAssessment {
        if metar.isNil {
            return WeatherVFRAssessment(reasons: [.init(factor: .missingData, rating: .belowMinima,
                                                        message: "\(metar.station): METAR missing (NIL)")],
                                        flightCategory: nil)
        }
        var all = reasons(for: metar.conditions, runwayEnds: runwayEnds, magneticVariation: magneticVariation)
        if let now = date, metar.isOutdated(at: now, maximumAge: maximumObservationAge) {
            let text = metar.age(at: now).map { "observation \(Self.durationText($0)) old" } ?? "observation time unknown"
            all.append(.init(factor: .missingData, rating: .marginal, message: "\(metar.station): \(text)"))
        }
        var categories = [metar.flightCategory].compactMap { $0 }
        if includeTrends && temporaryPolicy != .ignore {
            var basis = metar.conditions
            for trend in metar.trends where trend.kind != .noSignificantChange {
                let merged = basis.applying(trend.conditions)
                appendVariationReasons(for: merged, prefix: "Trend \(trend.kind.rawValue): ", policy: temporaryPolicy,
                                       runwayEnds: runwayEnds, magneticVariation: magneticVariation, to: &all)
                if let c = merged.flightCategory { categories.append(c) }
                if trend.kind == .becoming { basis = merged }
            }
        }
        return WeatherVFRAssessment(reasons: all, flightCategory: categories.max())
    }

    /// Assesses a TAF at one instant: prevailing conditions plus variations according to the
    /// variation policies. Outside the validity the rating is below minima (no forecast).
    public func assess(taf: Taf, at date: Date, runwayEnds: [RunwayEnd] = [],
                       magneticVariation: Double = 0) -> WeatherVFRAssessment {
        guard let snap = taf.forecast(at: date) else {
            return WeatherVFRAssessment(reasons: [.init(factor: .forecastUnavailable, rating: .belowMinima,
                                                        message: "\(taf.station): no valid TAF for \(WeatherTime.display(date))")],
                                        flightCategory: nil)
        }
        return WeatherVFRAssessment(reasons: reasons(for: snap, runwayEnds: runwayEnds, magneticVariation: magneticVariation),
                                    flightCategory: worstCategory(snap))
    }

    /// Assesses a TAF over a time window (e.g. ETA ± 1 h): the worst of every segment.
    /// Parts of the window outside the validity give a "forecast unavailable" reason.
    public func assess(taf: Taf, from start: Date, to end: Date, runwayEnds: [RunwayEnd] = [],
                       magneticVariation: Double = 0) -> WeatherVFRAssessment {
        if end <= start { return assess(taf: taf, at: start, runwayEnds: runwayEnds, magneticVariation: magneticVariation) }
        var all: [WeatherVFRAssessment.Reason] = []
        var categories: [WeatherFlightCategory] = []
        let segments = taf.isNil || taf.isCancelled ? [] : taf.timeline(from: start, to: end)
        let covered = segments.reduce(0) { $0 + $1.duration }
        if segments.isEmpty || covered + 1 < end.timeIntervalSince(start) {
            all.append(.init(factor: .forecastUnavailable, rating: .belowMinima,
                             message: "\(taf.station): TAF does not cover the whole period \(WeatherTime.displayPeriod(start, end))"))
        }
        for seg in segments {
            all.append(contentsOf: reasons(for: seg.snapshot, runwayEnds: runwayEnds, magneticVariation: magneticVariation))
            if let c = worstCategory(seg.snapshot) { categories.append(c) }
        }
        return WeatherVFRAssessment(reasons: all, flightCategory: categories.max())
    }

    // MARK: - Internals

    private func worstCategory(_ snap: TafForecastSnapshot) -> WeatherFlightCategory? {
        var list = [snap.prevailing.flightCategory].compactMap { $0 }
        for v in snap.variations where policy(for: v) != .ignore {
            if let c = v.flightCategory { list.append(c) }
        }
        return list.max()
    }

    private func policy(for v: TafForecastVariation) -> VariationPolicy {
        v.isProbabilistic ? probabilityPolicy : temporaryPolicy
    }

    private func reasons(for snap: TafForecastSnapshot, runwayEnds: [RunwayEnd],
                         magneticVariation: Double) -> [WeatherVFRAssessment.Reason] {
        var all = reasons(for: snap.prevailing, runwayEnds: runwayEnds, magneticVariation: magneticVariation)
        for v in snap.variations {
            appendVariationReasons(for: v.conditions, prefix: v.group.label + " " + v.group.periodDescription + ": ",
                                   policy: policy(for: v), runwayEnds: runwayEnds,
                                   magneticVariation: magneticVariation, to: &all)
        }
        return all
    }

    /// Adds the non-good findings of a variation, rated according to `policy`, skipping those
    /// identical to findings already present (e.g. from the prevailing conditions).
    private func appendVariationReasons(for conditions: WeatherConditions, prefix: String, policy: VariationPolicy,
                                        runwayEnds: [RunwayEnd], magneticVariation: Double,
                                        to all: inout [WeatherVFRAssessment.Reason]) {
        guard policy != .ignore else { return }
        let existing = all
        for r in reasons(for: conditions, runwayEnds: runwayEnds, magneticVariation: magneticVariation)
        where r.rating > .good {
            if existing.contains(where: { $0.factor == r.factor && $0.message == r.message }) { continue }
            let rating = policy == .asMarginal ? min(r.rating, .marginal) : r.rating
            all.append(.init(factor: r.factor, rating: rating, message: prefix + r.message))
        }
    }

    private func reasons(for c: WeatherConditions, runwayEnds: [RunwayEnd],
                         magneticVariation: Double) -> [WeatherVFRAssessment.Reason] {
        var out: [WeatherVFRAssessment.Reason] = []

        // Ceiling.
        if let ceiling = c.ceilingFt {
            let text = "ceiling \(wxRoundedInt(ceiling)) ft"
            if ceiling < minimumCeilingFt {
                out.append(.init(factor: .ceiling, rating: .belowMinima,
                                 message: "\(text) below minimum \(wxRoundedInt(minimumCeilingFt)) ft"))
            } else if ceiling < minimumCeilingFt + ceilingMarginFt {
                out.append(.init(factor: .ceiling, rating: .marginal,
                                 message: "\(text) close to minimum \(wxRoundedInt(minimumCeilingFt)) ft"))
            }
        }
        // Cloud that cannot be assessed (automatic stations): never silently "good".
        if c.hasCeilingOfUnknownHeight {
            out.append(.init(factor: .ceiling, rating: .marginal, message: "broken/overcast cloud of unknown height"))
        } else if !c.hasCloudInformation {
            out.append(.init(factor: .missingData, rating: .marginal, message: "cloud not reported"))
        }
        if let base = c.lowestCloudOfUnknownAmountFt, base < minimumCeilingFt + ceilingMarginFt,
           base < (c.ceilingFt ?? .infinity) {
            out.append(.init(factor: .ceiling, rating: .marginal,
                             message: "cloud of unknown amount at \(wxRoundedInt(base)) ft (possible ceiling)"))
        }

        // Visibility.
        if let vis = c.prevailingVisibilityMetres {
            let text = "visibility \(MetarVisibility.formatMetres(vis, atLeast: false, lessThan: false))"
            let minText = MetarVisibility.formatMetres(minimumVisibilityMetres, atLeast: false, lessThan: false)
            if vis < minimumVisibilityMetres {
                out.append(.init(factor: .visibility, rating: .belowMinima, message: "\(text) below minimum \(minText)"))
            } else if vis < minimumVisibilityMetres + visibilityMarginMetres {
                out.append(.init(factor: .visibility, rating: .marginal, message: "\(text) close to minimum \(minText)"))
            }
        } else {
            out.append(.init(factor: .missingData, rating: .marginal, message: "visibility not reported"))
        }

        // Wind and gusts.
        if let w = c.wind {
            out.append(contentsOf: limitCheck(value: w.speedKt, limit: maximumWindKt, factor: .wind, what: "wind"))
            if let g = w.gustKt, let limit = maximumGustKt {
                out.append(contentsOf: limitCheck(value: g, limit: limit, factor: .gust, what: "gusts"))
            }
            if !runwayEnds.isEmpty {
                let analysis = WeatherRunwayWindAnalysis(metarWind: w, runwayEnds: runwayEnds, magneticVariation: magneticVariation)
                if let best = analysis.best ?? (analysis.hasRunwayPreference ? nil : analysis.ranked.first) {
                    // Gust components when gusts are reported; worst case over a variable sector.
                    let cross = best.isDirectionVariable || analysis.variableFromTrue != nil
                        ? best.maximumCrosswindKt : max(best.crosswindKt, best.gustCrosswindKt ?? 0)
                    out.append(contentsOf: limitCheck(value: cross, limit: maximumCrosswindKt, factor: .crosswind,
                                                      what: "crosswind on RWY \(best.runwayIdent)"))
                    let tail = best.isDirectionVariable ? 0 : max(best.tailwindKt, max(0, -(best.gustHeadwindKt ?? 0)))
                    out.append(contentsOf: limitCheck(value: tail, limit: maximumTailwindKt, factor: .tailwind,
                                                      what: "tailwind on RWY \(best.runwayIdent)"))
                }
            }
        }

        // Significant weather.
        if c.hasThunderstorm {
            let vicinityOnly = c.weather.filter(\.isThunderstorm).allSatisfy(\.inVicinity)
            out.append(.init(factor: .thunderstorm, rating: vicinityOnly ? .marginal : .belowMinima,
                             message: vicinityOnly ? "thunderstorm in the vicinity" : "thunderstorm"))
        }
        if c.clouds.contains(where: { $0.type == .cumulonimbus }) {
            out.append(.init(factor: .convectiveCloud, rating: .belowMinima, message: "cumulonimbus reported"))
        } else if c.clouds.contains(where: { $0.type == .toweringCumulus }) {
            out.append(.init(factor: .convectiveCloud, rating: .marginal, message: "towering cumulus reported"))
        }
        if c.hasFreezingPrecipitation {
            out.append(.init(factor: .freezingPrecipitation, rating: .belowMinima, message: "freezing precipitation (icing)"))
        }
        let otherHazards = c.weather.filter { $0.isHazardous && !$0.isThunderstorm && !$0.isFreezingPrecipitation }
        for h in otherHazards {
            out.append(.init(factor: .hazardousWeather, rating: h.inVicinity ? .marginal : .belowMinima, message: h.plainLanguage))
        }
        if c.hasHeavyPrecipitation, !c.hasThunderstorm {
            out.append(.init(factor: .heavyPrecipitation, rating: .marginal, message: "heavy precipitation"))
        }
        if let colour = c.natoColour, colour.isBlack {
            out.append(.init(factor: .aerodromeStatus, rating: .belowMinima,
                             message: "aerodrome reported BLACK (unusable for non-weather reasons)"))
        }
        return out
    }

    private func limitCheck(value: Double, limit: Double, factor: WeatherVFRAssessment.Factor,
                            what: String) -> [WeatherVFRAssessment.Reason] {
        // A non-finite limit means "no limit"; a non-finite value cannot be assessed here.
        guard value.isFinite, limit.isFinite else { return [] }
        let v = wxRoundedInt(value), l = wxRoundedInt(limit)
        if value > limit {
            return [.init(factor: factor, rating: .belowMinima, message: "\(what) \(v) kt above maximum \(l) kt")]
        }
        if value > 0, value >= limit - windMarginKt {
            return [.init(factor: factor, rating: .marginal, message: "\(what) \(v) kt close to maximum \(l) kt")]
        }
        return []
    }

    /// "45 min", "2 h 05 min".
    static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = wxRoundedInt(max(0, seconds) / 60)
        if minutes < 120 { return "\(minutes) min" }
        return "\(minutes / 60) h " + String(format: "%02d", minutes % 60) + " min"
    }
}
