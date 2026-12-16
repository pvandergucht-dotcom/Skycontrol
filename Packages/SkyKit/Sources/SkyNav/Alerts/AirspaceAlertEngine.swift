import Foundation
import SkyCore

/// One airspace alert: the airspace, what is happening and when, plus ready-made texts.
public struct AirspaceAlert: Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Inside the airspace now (laterally and vertically).
        case inside
        /// Predicted to enter (laterally or by climbing/descending) within the look-ahead.
        case entering
        /// Laterally inside (now or ahead) and within the vertical buffer below/above it.
        case verticalProximity
        /// Passing within the lateral buffer of the boundary without entering.
        case lateralProximity
    }

    /// Position of the aircraft relative to the airspace's vertical band.
    public enum VerticalRelation: String, Codable, Sendable {
        case within
        /// The aircraft is below the airspace's lower limit.
        case belowAirspace
        /// The aircraft is above the airspace's upper limit.
        case aboveAirspace
        /// No altitude available — the airspace is assumed to be at the aircraft's level.
        case unknown
    }

    /// One alert per airspace: the id is the airspace id.
    public var id: String { airspace.id }
    public var airspace: Airspace
    public var kind: Kind
    public var level: NavAlertLevel
    /// Needs a clearance/permission or is special-use (full warning levels).
    public var isRestrictive: Bool
    /// 0 when it applies now.
    public var timeToEntrySeconds: TimeInterval
    /// 0 when it applies now.
    public var distanceToEntryNM: Double
    /// Predicted entry / closest point.
    public var entryPoint: Coordinate?
    public var verticalRelation: VerticalRelation
    /// Vertical distance to the band at the relevant time (0 when within).
    public var verticalDistanceFt: Double?
    /// Distance to the boundary for lateral proximity.
    public var lateralDistanceNM: Double?
    /// Altitude extrapolated (with the vertical speed) to the relevant time.
    public var predictedAltitudeFt: Double?
    /// Time until the predicted path leaves the airspace laterally (inside alerts only).
    public var timeToExitSeconds: TimeInterval?
    /// The airspace's activation is not confirmed (AUP, MIL hours, NOTAM, unknown, schedule).
    public var activationUncertain: Bool
    /// Set by `AirspaceAlertMonitor` when the pilot acknowledged it.
    public var isAcknowledged: Bool
    /// Display text, e.g. "ANTWERPEN CTR (D) ahead in 1:45 (3.5 NM) · GND – 2500 ft".
    public var text: String
    /// Spoken text, e.g. "Airspace ahead, Antwerpen CTR class Delta, in 2 minutes".
    public var speechText: String

    public init(airspace: Airspace, kind: Kind, level: NavAlertLevel, isRestrictive: Bool, timeToEntrySeconds: TimeInterval,
                distanceToEntryNM: Double, entryPoint: Coordinate? = nil, verticalRelation: VerticalRelation,
                verticalDistanceFt: Double? = nil, lateralDistanceNM: Double? = nil, predictedAltitudeFt: Double? = nil,
                timeToExitSeconds: TimeInterval? = nil, activationUncertain: Bool = false, isAcknowledged: Bool = false,
                text: String = "", speechText: String = "") {
        self.airspace = airspace
        self.kind = kind
        self.level = level
        self.isRestrictive = isRestrictive
        self.timeToEntrySeconds = timeToEntrySeconds
        self.distanceToEntryNM = distanceToEntryNM
        self.entryPoint = entryPoint
        self.verticalRelation = verticalRelation
        self.verticalDistanceFt = verticalDistanceFt
        self.lateralDistanceNM = lateralDistanceNM
        self.predictedAltitudeFt = predictedAltitudeFt
        self.timeToExitSeconds = timeToExitSeconds
        self.activationUncertain = activationUncertain
        self.isAcknowledged = isAcknowledged
        self.text = text
        self.speechText = speechText
    }

    /// Most severe first, then inside → entering → vertical → lateral, then soonest.
    public static func priorityOrder(_ a: AirspaceAlert, _ b: AirspaceAlert) -> Bool {
        if a.level != b.level { return a.level > b.level }
        if a.kind.rank != b.kind.rank { return a.kind.rank < b.kind.rank }
        if a.timeToEntrySeconds != b.timeToEntrySeconds { return a.timeToEntrySeconds < b.timeToEntrySeconds }
        return a.airspace.id < b.airspace.id
    }
}

extension AirspaceAlert: NavDebounceableAlert {
    var debounceKey: String { id }
}

extension AirspaceAlert.Kind {
    var rank: Int {
        switch self {
        case .inside: 0
        case .entering: 1
        case .verticalProximity: 2
        case .lateralProximity: 3
        }
    }
}

/// Predicts airspace infringements along a straight path ahead.
///
/// The aircraft is assumed to continue on its current track at its current ground speed for
/// `cautionLookAheadMinutes`, with its altitude extrapolated linearly by the vertical speed.
/// For each candidate airspace the engine finds (most relevant first):
/// * **inside** — laterally and vertically inside now;
/// * **entering** — the first point within the look-ahead where the path is laterally inside
///   AND the predicted altitude is inside the vertical band (this includes climbing or
///   descending into an airspace overhead/underneath);
/// * **vertical proximity** — laterally inside (now or ahead) within `verticalBufferFt` of
///   the lower/upper limit;
/// * **lateral proximity** — passing within `lateralBufferNM` of the boundary at a level
///   within the band ± the vertical buffer.
///
/// Limitations (by design, stated for safety): a straight-line prediction does not anticipate
/// turns; GPS altitude is compared with the limits converted to AMSL (flight levels via the
/// configured QNH, ~27 ft/hPa), so in non-standard temperatures GPS and barometric altitude can
/// differ by a few hundred feet; AGL limits use the `ElevationProvider` at the relevant point
/// (0 ft when unavailable). Published schedules are not interpreted — use `activeAirspaceIDs` /
/// `inactiveAirspaceIDs` and the activation toggles. Always verify with the AIP, AUP and NOTAMs.
public struct AirspaceAlertEngine: Sendable {
    public var configuration: AirspaceAlertConfiguration
    /// Terrain elevation for AGL / GND limits.
    public var elevationProvider: (any ElevationProvider)?

    public init(configuration: AirspaceAlertConfiguration = .init(), elevationProvider: (any ElevationProvider)? = nil) {
        self.configuration = configuration
        self.elevationProvider = elevationProvider
    }

    struct PredictedPath {
        var start: Coordinate
        var end: Coordinate
        var lengthNM: Double
        var durationSeconds: Double
    }

    /// Evaluates the candidate airspaces. At most one alert per airspace, most important first.
    public func evaluate(_ state: NavAircraftState, airspaces: [Airspace]) -> [AirspaceAlert] {
        guard state.position.isValid else { return [] }
        let path = predictedPath(for: state)
        var searchBox = BoundingBox(center: state.position, radiusNM: max(0, configuration.lateralBufferNM) + 0.1)
        if let path { searchBox = searchBox.extended(with: path.end).expanded(byNM: max(0, configuration.lateralBufferNM)) }
        var alerts: [AirspaceAlert] = []
        for airspace in airspaces where configuration.shouldAlert(on: airspace) {
            guard let box = airspace.boundingBox, box.intersects(searchBox) else { continue }
            if let alert = assess(airspace, state: state, path: path) { alerts.append(alert) }
        }
        return alerts.sorted(by: AirspaceAlert.priorityOrder)
    }

    /// Evaluates the candidate airspaces for a raw GPS fix (no smoothing; prefer the smoothed
    /// `NavSnapshot.aircraftState` in flight).
    public func evaluate(fix: PositionFix, airspaces: [Airspace]) -> [AirspaceAlert] {
        evaluate(NavAircraftState(fix: fix), airspaces: airspaces)
    }

    /// Evaluates a single airspace, ignoring the configuration's filters (ignore list,
    /// classes/types, activation). Useful for "what if" displays.
    public func assess(_ airspace: Airspace, state: NavAircraftState) -> AirspaceAlert? {
        guard state.position.isValid else { return nil }
        return assess(airspace, state: state, path: predictedPath(for: state))
    }

    func predictedPath(for state: NavAircraftState) -> PredictedPath? {
        guard let gs = state.groundSpeedKt, let track = state.trackTrue,
              gs >= max(0.1, configuration.minimumGroundSpeedForPredictionKt) else { return nil }
        let minutes = max(configuration.warningLookAheadMinutes, configuration.cautionLookAheadMinutes)
        guard minutes.isFinite, minutes > 0 else { return nil }
        let duration = minutes * 60
        let length = gs * duration / 3600
        guard length > 1e-6 else { return nil }
        return PredictedPath(start: state.position, end: Geodesy.destination(from: state.position, bearing: track, distanceNM: length),
                             lengthNM: length, durationSeconds: duration)
    }

    private func elevation(at c: Coordinate) -> Double? {
        NavMath.finite(elevationProvider?.elevationFt(at: c))
    }

    private func limits(_ airspace: Airspace, at c: Coordinate) -> (lower: Double, upper: Double) {
        let ground = elevation(at: c)
        return (airspace.lower.altitudeFt(groundElevationFt: ground, qnh: configuration.qnhHPa),
                airspace.upper.altitudeFt(groundElevationFt: ground, qnh: configuration.qnhHPa))
    }

    private static func relation(_ altitude: Double, _ band: (lower: Double, upper: Double)) -> (AirspaceAlert.VerticalRelation, Double) {
        if altitude < band.lower { return (.belowAirspace, band.lower - altitude) }
        if altitude > band.upper { return (.aboveAirspace, altitude - band.upper) }
        return (.within, 0)
    }

    /// First fraction in `interval` where alt0 + slope·f lies within [lower, upper].
    private static func firstFraction(in interval: ClosedRange<Double>, altitude alt0: Double, slope: Double,
                                      lower: Double, upper: Double) -> Double? {
        guard lower <= upper else { return nil }
        if abs(slope) < 1e-9 { return (lower...upper).contains(alt0) ? interval.lowerBound : nil }
        let f1 = (lower - alt0) / slope, f2 = (upper - alt0) / slope
        let start = max(min(f1, f2), interval.lowerBound), end = min(max(f1, f2), interval.upperBound)
        return start <= end ? start : nil
    }

    func assess(_ airspace: Airspace, state: NavAircraftState, path: PredictedPath?) -> AirspaceAlert? {
        let p0 = state.position
        let restrictive = configuration.isRestrictive(airspace)
        let buffer = max(0, configuration.verticalBufferFt)
        let alt0 = state.altitudeFt
        let vs = state.verticalSpeedFpm.flatMap { abs($0) >= configuration.minimumVerticalSpeedForPredictionFpm ? $0 : nil } ?? 0
        let lookAhead = max(configuration.warningLookAheadMinutes, configuration.cautionLookAheadMinutes) * 60
        var candidates: [AirspaceAlert] = []

        // Lateral intervals of the predicted path inside the airspace.
        var intervals: [ClosedRange<Double>] = []
        if let path {
            for ring in airspace.polygons where ring.count >= 3 {
                intervals += PolygonMath.insideIntervals(ring: ring, from: path.start, to: path.end)
            }
            intervals.sort { $0.lowerBound < $1.lowerBound }
        }
        func point(at f: Double) -> Coordinate {
            guard let path else { return p0 }
            return Geodesy.interpolate(path.start, path.end, fraction: f)
        }
        func seconds(at f: Double) -> Double { (path?.durationSeconds ?? 0) * f }
        func nm(at f: Double) -> Double { (path?.lengthNM ?? 0) * f }
        func altitude(atSeconds t: Double) -> Double? { alt0.map { $0 + vs * t / 60 } }
        // Altitude slope per unit path fraction.
        let slope = vs * (path?.durationSeconds ?? 0) / 60

        let lateralNow = airspace.contains(p0)
        if lateralNow {
            // Fraction up to which the path stays laterally inside (1 without a path).
            let currentInterval = intervals.first { $0.lowerBound <= 1e-9 }
            let insideUntil = path == nil ? 1 : (currentInterval?.upperBound ?? 0)
            let exit: TimeInterval? = path != nil && insideUntil > 0 && insideUntil < 1 ? seconds(at: insideUntil) : nil
            if let alt = alt0 {
                let band = limits(airspace, at: p0)
                let (rel, distance) = Self.relation(alt, band)
                if rel == .within {
                    candidates.append(make(airspace, .inside, restrictive, t: 0, d: 0, entry: p0, relation: .within,
                                           vertical: 0, predicted: alt, exit: exit))
                } else {
                    // Climbing or descending into it while staying laterally inside?
                    let approaching = (rel == .belowAirspace && vs > 0) || (rel == .aboveAirspace && vs < 0)
                    if approaching {
                        let t = distance / abs(vs) * 60
                        let f = path.map { _ in t / max(1e-9, lookAhead) } ?? 0
                        if t <= lookAhead, f <= insideUntil + 1e-9 {
                            candidates.append(make(airspace, .entering, restrictive, t: t, d: nm(at: f), entry: point(at: f),
                                                   relation: .within, vertical: 0, predicted: altitude(atSeconds: t)))
                        }
                    }
                    if distance <= buffer {
                        candidates.append(make(airspace, .verticalProximity, restrictive, t: 0, d: 0, entry: p0,
                                               relation: rel, vertical: distance, predicted: alt))
                    }
                }
            } else {
                candidates.append(make(airspace, .inside, restrictive, t: 0, d: 0, entry: p0, relation: .unknown,
                                       vertical: nil, predicted: nil, exit: exit))
            }
        }

        // Future lateral entries.
        if path != nil {
            var proximityAhead: AirspaceAlert?
            for interval in intervals where interval.lowerBound > 1e-9 {
                let entryPoint = point(at: interval.lowerBound)
                guard let alt = alt0 else {
                    let f = interval.lowerBound
                    candidates.append(make(airspace, .entering, restrictive, t: seconds(at: f), d: nm(at: f), entry: entryPoint,
                                           relation: .unknown, vertical: nil, predicted: nil))
                    break
                }
                let band = limits(airspace, at: entryPoint)
                if let f = Self.firstFraction(in: interval, altitude: alt, slope: slope, lower: band.lower, upper: band.upper) {
                    let t = seconds(at: f)
                    candidates.append(make(airspace, .entering, restrictive, t: t, d: nm(at: f), entry: point(at: f),
                                           relation: .within, vertical: 0, predicted: altitude(atSeconds: t)))
                    break
                }
                if proximityAhead == nil,
                   let f = Self.firstFraction(in: interval, altitude: alt, slope: slope,
                                              lower: band.lower - buffer, upper: band.upper + buffer) {
                    let t = seconds(at: f)
                    let predicted = alt + slope * f
                    let (rel, distance) = Self.relation(predicted, band)
                    proximityAhead = make(airspace, .verticalProximity, restrictive, t: t, d: nm(at: f), entry: point(at: f),
                                          relation: rel, vertical: distance, predicted: predicted)
                }
            }
            if let proximityAhead { candidates.append(proximityAhead) }
        }

        // Lateral proximity (outside, passing close).
        if !lateralNow, candidates.isEmpty, configuration.lateralBufferNM > 0 {
            var best: (distanceNM: Double, fraction: Double)?
            for ring in airspace.polygons where ring.count >= 3 {
                let candidate: (distanceNM: Double, fraction: Double)?
                if let path {
                    candidate = NavMath.closestApproach(from: path.start, to: path.end, ring: ring)
                } else {
                    candidate = (PolygonMath.distanceToBoundaryNM(p0, ring: ring), 0)
                }
                if let c = candidate, best.map({ c.distanceNM < $0.distanceNM }) ?? true { best = c }
            }
            if let best, best.distanceNM <= configuration.lateralBufferNM {
                let t = seconds(at: best.fraction)
                let at = point(at: best.fraction)
                var relevant = true
                var rel = AirspaceAlert.VerticalRelation.unknown
                var vertical: Double?
                let predicted = altitude(atSeconds: t)
                if let predicted {
                    let band = limits(airspace, at: at)
                    let r = Self.relation(predicted, band)
                    rel = r.0
                    vertical = r.1
                    relevant = r.1 <= buffer
                }
                if relevant {
                    var alert = make(airspace, .lateralProximity, restrictive, t: t, d: nm(at: best.fraction), entry: at,
                                     relation: rel, vertical: vertical, predicted: predicted)
                    alert.lateralDistanceNM = best.distanceNM
                    alert = withTexts(alert)
                    candidates.append(alert)
                }
            }
        }

        return candidates.sorted(by: AirspaceAlert.priorityOrder).first
    }

    private func level(_ kind: AirspaceAlert.Kind, t: Double, restrictive: Bool) -> NavAlertLevel {
        let base: NavAlertLevel
        switch kind {
        case .inside: base = .warning
        case .entering: base = t <= configuration.warningLookAheadMinutes * 60 + 1e-6 ? .warning : .caution
        case .verticalProximity, .lateralProximity: base = .caution
        }
        return restrictive ? base : min(base, configuration.informationalMaximumLevel)
    }

    private func make(_ airspace: Airspace, _ kind: AirspaceAlert.Kind, _ restrictive: Bool, t: Double, d: Double,
                      entry: Coordinate?, relation: AirspaceAlert.VerticalRelation, vertical: Double?, predicted: Double?,
                      exit: TimeInterval? = nil) -> AirspaceAlert {
        let alert = AirspaceAlert(airspace: airspace, kind: kind, level: level(kind, t: t, restrictive: restrictive),
                                  isRestrictive: restrictive, timeToEntrySeconds: max(0, t), distanceToEntryNM: max(0, d),
                                  entryPoint: entry, verticalRelation: relation, verticalDistanceFt: vertical,
                                  predictedAltitudeFt: predicted, timeToExitSeconds: exit,
                                  activationUncertain: configuration.activationUncertain(airspace))
        return withTexts(alert)
    }

    /// Fills `text` and `speechText`.
    func withTexts(_ alert: AirspaceAlert) -> AirspaceAlert {
        var a = alert
        let airspace = a.airspace
        let title = airspace.title
        let band = "\(airspace.lower) – \(airspace.upper)"
        let spoken = NavSpeech.spokenName(airspace.name) + NavSpeech.classPhrase(airspace.airspaceClass)
        let when = "in \(NavText.ete(a.timeToEntrySeconds)) (\(NavText.nm(a.distanceToEntryNM)))"
        let isNow = a.timeToEntrySeconds < 1
        func side(_ r: AirspaceAlert.VerticalRelation) -> String {
            // The airspace is above the aircraft when the aircraft is below it.
            r == .belowAirspace ? "above" : "below"
        }
        var text: String
        var speech: String
        switch a.kind {
        case .inside:
            text = "Inside \(title) · \(band)"
            if let exit = a.timeToExitSeconds { text += " · exit in \(NavText.ete(exit))" }
            speech = "Inside airspace, \(spoken)"
        case .entering:
            text = "\(title) ahead \(when) · \(band)"
            speech = "Airspace ahead, \(spoken), \(NavSpeech.timePhrase(a.timeToEntrySeconds))"
        case .verticalProximity:
            let v = a.verticalDistanceFt ?? 0
            text = "\(title) \(NavText.ft(v)) \(side(a.verticalRelation))" + (isNow ? "" : " \(when)") + " · \(band)"
            speech = "Airspace \(NavSpeech.feetPhrase(v)) \(side(a.verticalRelation)), \(spoken)"
                + (isNow ? "" : ", \(NavSpeech.timePhrase(a.timeToEntrySeconds))")
        case .lateralProximity:
            let d = a.lateralDistanceNM ?? 0
            text = "\(title) \(NavText.nm(d)) away" + (isNow ? "" : " \(when)") + " · \(band)"
            speech = "Airspace close, \(spoken), \(NavSpeech.distancePhrase(d))"
        }
        if a.verticalRelation == .unknown, a.kind != .lateralProximity { text += " · altitude unknown" }
        if a.activationUncertain {
            text += " · check activation (\(Self.activationLabel(airspace.activation)))"
        }
        a.text = text
        a.speechText = speech
        return a
    }

    static func activationLabel(_ activation: AirspaceActivation) -> String {
        if let s = activation.schedule, !s.isEmpty { return s }
        switch activation.kind {
        case .permanent: return "H24"
        case .scheduled: return "published hours"
        case .notam: return "NOTAM"
        case .aup: return "AUP/UUP"
        case .militaryHours: return "MIL ON/OFF"
        case .unknown: return "unknown"
        }
    }
}
