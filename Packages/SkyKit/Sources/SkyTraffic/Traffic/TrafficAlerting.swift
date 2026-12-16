import Foundation
import SkyCore

/// Traffic alert levels, lowest to highest. Comparable, so `max` gives the most urgent.
public enum TrafficAlertLevel: Int, Comparable, CaseIterable, Codable, Sendable {
    /// Not a factor.
    case none = 0
    /// Nearby (inside the proximate volume) but no conflict predicted — highlight only.
    case proximate = 1
    /// Conflict possible within the advisory look-ahead — "Traffic" call-out.
    case advisory = 2
    /// Collision risk within the alert look-ahead — urgent call-out.
    case alert = 3

    public static func < (lhs: TrafficAlertLevel, rhs: TrafficAlertLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    public var displayName: String {
        switch self {
        case .none: "None"
        case .proximate: "Proximate"
        case .advisory: "Advisory"
        case .alert: "Alert"
        }
    }
}

/// Thresholds that turn a closest-point-of-approach prediction into an alert level.
///
/// Defaults: **alert** when CPA is within 30 s, < 0.5 NM and < 500 ft; **advisory** within
/// 60 s, < 1.5 NM and < 1000 ft; **proximate** when currently within 2 NM and ±1500 ft.
/// These are SkyControl's own situational-awareness defaults, not a certified collision
/// avoidance logic (they resemble, but are not, TCAS/FLARM criteria).
public struct TrafficAlertThresholds: Hashable, Codable, Sendable {
    public var alertTimeSeconds: Double
    public var alertHorizontalNM: Double
    public var alertVerticalFt: Double
    public var advisoryTimeSeconds: Double
    public var advisoryHorizontalNM: Double
    public var advisoryVerticalFt: Double
    public var proximateHorizontalNM: Double
    public var proximateVerticalFt: Double
    /// When the relative altitude cannot be determined (target without altitude), assume a
    /// vertical conflict (conservative, default) rather than ignoring the target.
    public var treatsUnknownAltitudeAsConflicting: Bool

    public init(alertTimeSeconds: Double = 30, alertHorizontalNM: Double = 0.5, alertVerticalFt: Double = 500,
                advisoryTimeSeconds: Double = 60, advisoryHorizontalNM: Double = 1.5, advisoryVerticalFt: Double = 1000,
                proximateHorizontalNM: Double = 2, proximateVerticalFt: Double = 1500,
                treatsUnknownAltitudeAsConflicting: Bool = true) {
        self.alertTimeSeconds = alertTimeSeconds
        self.alertHorizontalNM = alertHorizontalNM
        self.alertVerticalFt = alertVerticalFt
        self.advisoryTimeSeconds = advisoryTimeSeconds
        self.advisoryHorizontalNM = advisoryHorizontalNM
        self.advisoryVerticalFt = advisoryVerticalFt
        self.proximateHorizontalNM = proximateHorizontalNM
        self.proximateVerticalFt = proximateVerticalFt
        self.treatsUnknownAltitudeAsConflicting = treatsUnknownAltitudeAsConflicting
    }

    public static let standard = TrafficAlertThresholds()

    /// Alert level for a CPA prediction and the current relative altitude (target − ownship).
    public func level(for cpa: TrafficClosestApproach, currentRelativeAltitudeFt: Double?) -> TrafficAlertLevel {
        func vertical(_ value: Double?, within limit: Double, inclusive: Bool) -> Bool {
            guard let value else { return treatsUnknownAltitudeAsConflicting }
            return inclusive ? abs(value) <= limit : abs(value) < limit
        }
        let t = cpa.timeToCPASeconds, miss = cpa.horizontalDistanceAtCPANM
        if t <= alertTimeSeconds, miss < alertHorizontalNM,
           vertical(cpa.verticalSeparationAtCPAFt, within: alertVerticalFt, inclusive: false) {
            return .alert
        }
        if t <= advisoryTimeSeconds, miss < advisoryHorizontalNM,
           vertical(cpa.verticalSeparationAtCPAFt, within: advisoryVerticalFt, inclusive: false) {
            return .advisory
        }
        if cpa.currentDistanceNM <= proximateHorizontalNM,
           vertical(currentRelativeAltitudeFt, within: proximateVerticalFt, inclusive: true) {
            return .proximate
        }
        return .none
    }
}

/// Closest point of approach between ownship and a target, predicted by straight-line
/// extrapolation of both (constant velocity) in a flat local projection centred on ownship.
public struct TrafficClosestApproach: Hashable, Sendable {
    /// Seconds from the evaluation time to the CPA; 0 when diverging (CPA is now).
    public var timeToCPASeconds: Double
    /// Horizontal distance at the CPA, NM.
    public var horizontalDistanceAtCPANM: Double
    /// Vertical separation at the CPA (target − ownship), ft; nil when altitude is unknown.
    public var verticalSeparationAtCPAFt: Double?
    /// Horizontal distance now, NM.
    public var currentDistanceNM: Double
    /// Rate at which the horizontal distance shrinks, kt (negative when diverging).
    public var closureRateKt: Double
    public var ownshipCoordinateAtCPA: Coordinate
    public var targetCoordinateAtCPA: Coordinate

    public init(timeToCPASeconds: Double, horizontalDistanceAtCPANM: Double, verticalSeparationAtCPAFt: Double?,
                currentDistanceNM: Double, closureRateKt: Double, ownshipCoordinateAtCPA: Coordinate,
                targetCoordinateAtCPA: Coordinate) {
        self.timeToCPASeconds = timeToCPASeconds
        self.horizontalDistanceAtCPANM = horizontalDistanceAtCPANM
        self.verticalSeparationAtCPAFt = verticalSeparationAtCPAFt
        self.currentDistanceNM = currentDistanceNM
        self.closureRateKt = closureRateKt
        self.ownshipCoordinateAtCPA = ownshipCoordinateAtCPA
        self.targetCoordinateAtCPA = targetCoordinateAtCPA
    }

    /// True when the two are getting closer.
    public var isConverging: Bool { timeToCPASeconds > 0 }
}

/// CPA mathematics.
public enum TrafficCPACalculator {
    /// Planar CPA solution. Positions in NM (x east, y north) relative to ownship; velocities
    /// in kt; vertical speeds in ft/min. `maximumLookaheadSeconds` caps the predicted time.
    public static func solve(relativePositionNM r: PlanePoint, relativeVelocityKt v: PlanePoint,
                             relativeAltitudeFt: Double?, relativeVerticalSpeedFpm: Double,
                             maximumLookaheadSeconds: Double = 3600)
        -> (timeSeconds: Double, missNM: Double, verticalFt: Double?, closureKt: Double) {
        let distance = (r.x * r.x + r.y * r.y).squareRoot()
        let v2 = v.x * v.x + v.y * v.y
        let dot = r.x * v.x + r.y * v.y
        var tHours = 0.0
        if v2 > 1e-9 { tHours = max(0, -dot / v2) }
        let tSeconds = min(tHours * 3600, max(0, maximumLookaheadSeconds))
        let th = tSeconds / 3600
        let mx = r.x + v.x * th, my = r.y + v.y * th
        let miss = (mx * mx + my * my).squareRoot()
        let closure = distance > 1e-9 ? -dot / distance : 0
        let vertical = relativeAltitudeFt.map { $0 + relativeVerticalSpeedFpm * tSeconds / 60 }
        guard tSeconds.isFinite, miss.isFinite else { return (0, distance, relativeAltitudeFt, 0) }
        return (tSeconds, miss, vertical, closure.isFinite ? closure : 0)
    }

    /// CPA between `ownship` and `target`, both dead-reckoned to `now` first (at most
    /// `maximumExtrapolationSeconds`). Missing velocities are treated as stationary and
    /// missing vertical speeds as level.
    public static func closestApproach(ownship: TrafficOwnship, target: TrafficTarget, relativeAltitudeFt: Double?,
                                       at now: Date, maximumExtrapolationSeconds: TimeInterval = 10,
                                       maximumLookaheadSeconds: Double = 3600) -> TrafficClosestApproach {
        let own = ownship.predictedCoordinate(at: now, maximumSeconds: maximumExtrapolationSeconds)
        let tgt = target.predictedCoordinate(at: now, maximumSeconds: maximumExtrapolationSeconds)
        let projection = LocalProjection(origin: own)
        let r = projection.project(tgt)
        let ov = ownship.velocityKt
        let tv = target.velocityKt ?? (0, 0)
        let v = PlanePoint(x: tv.east - ov.east, y: tv.north - ov.north)
        let dvs = (target.verticalSpeedFpm ?? 0) - (ownship.verticalSpeedFpm ?? 0)
        let s = solve(relativePositionNM: r, relativeVelocityKt: v, relativeAltitudeFt: relativeAltitudeFt,
                      relativeVerticalSpeedFpm: dvs, maximumLookaheadSeconds: maximumLookaheadSeconds)
        let th = s.timeSeconds / 3600
        let ownAtCPA = projection.unproject(PlanePoint(x: ov.east * th, y: ov.north * th))
        let tgtAtCPA = projection.unproject(PlanePoint(x: r.x + tv.east * th, y: r.y + tv.north * th))
        return TrafficClosestApproach(timeToCPASeconds: s.timeSeconds, horizontalDistanceAtCPANM: s.missNM,
                                      verticalSeparationAtCPAFt: s.verticalFt,
                                      currentDistanceNM: (r.x * r.x + r.y * r.y).squareRoot(), closureRateKt: s.closureKt,
                                      ownshipCoordinateAtCPA: ownAtCPA, targetCoordinateAtCPA: tgtAtCPA)
    }
}

/// Vertical tendency of a target.
public enum TrafficVerticalTrend: String, Codable, CaseIterable, Sendable {
    case climbing, descending, level, unknown

    /// Classifies a vertical speed with a symmetric threshold (ft/min).
    public init(verticalSpeedFpm: Double?, thresholdFpm: Double = 300) {
        guard let vs = verticalSpeedFpm, vs.isFinite else { self = .unknown; return }
        if vs >= thresholdFpm { self = .climbing } else if vs <= -thresholdFpm { self = .descending } else { self = .level }
    }

    /// "↑" / "↓" / "".
    public var symbol: String {
        switch self {
        case .climbing: "↑"
        case .descending: "↓"
        case .level, .unknown: ""
        }
    }
}

/// Builds the spoken call-out, e.g. "Traffic, two o'clock, one mile, 300 feet above, climbing".
///
/// The engine produces English; the app can localise from the structured fields of
/// `TrafficCallout` instead. Clock positions and miles are spelled out as words, relative
/// altitude is given in digits rounded to 100 ft (speech synthesisers read it naturally).
public struct TrafficSpeechFormatter: Hashable, Codable, Sendable {
    /// Leading word for advisory and proximate call-outs.
    public var advisoryPrefix: String
    /// Leading words for alert call-outs.
    public var alertPrefix: String
    /// Append "climbing" / "descending".
    public var includesVerticalTrend: Bool

    public init(advisoryPrefix: String = "Traffic", alertPrefix: String = "Traffic alert", includesVerticalTrend: Bool = true) {
        self.advisoryPrefix = advisoryPrefix
        self.alertPrefix = alertPrefix
        self.includesVerticalTrend = includesVerticalTrend
    }

    /// The full call-out text.
    public func text(level: TrafficAlertLevel, clockPosition: Int?, bearingTrue: Double, distanceNM: Double,
                     relativeAltitudeFt: Double?, trend: TrafficVerticalTrend) -> String {
        var parts = [level == .alert ? alertPrefix : advisoryPrefix]
        if let clock = clockPosition {
            parts.append(Self.clockPhrase(clock))
        } else {
            parts.append(TrafficMath.compassPointName(bearingTrue))
        }
        parts.append(Self.distancePhrase(distanceNM))
        parts.append(Self.altitudePhrase(relativeAltitudeFt))
        if includesVerticalTrend, trend == .climbing || trend == .descending {
            parts.append(trend.rawValue)
        }
        return parts.joined(separator: ", ")
    }

    /// Call-out text for a situation.
    public func text(for situation: TrafficSituation) -> String {
        text(level: situation.alertLevel, clockPosition: situation.clockPosition, bearingTrue: situation.bearingTrue,
             distanceNM: situation.distanceNM, relativeAltitudeFt: situation.relativeAltitudeFt,
             trend: situation.verticalTrend)
    }

    /// "two o'clock" (1…12; other values are wrapped into range).
    public static func clockPhrase(_ clock: Int) -> String {
        let hour = ((clock - 1) % 12 + 12) % 12 + 1
        return "\(numberWord(hour)) o'clock"
    }

    /// "less than one mile", "one mile", "three miles" (rounded to whole NM).
    public static func distancePhrase(_ nm: Double) -> String {
        guard nm.isFinite else { return "distance unknown" }
        let rounded = TrafficMath.clampedInt(nm, 0, 9999)
        switch rounded {
        case 0: return "less than one mile"
        case 1: return "one mile"
        default: return "\(numberWord(rounded)) miles"
        }
    }

    /// "300 feet above", "1200 feet below", "same altitude", "altitude unknown".
    public static func altitudePhrase(_ relativeFt: Double?) -> String {
        guard let ft = relativeFt, ft.isFinite else { return "altitude unknown" }
        let hundreds = TrafficMath.clampedInt(ft / 100, -999, 999) * 100
        if hundreds == 0 { return "same altitude" }
        return hundreds > 0 ? "\(hundreds) feet above" : "\(-hundreds) feet below"
    }

    /// English number words for 0…99; digits beyond.
    static func numberWord(_ n: Int) -> String {
        let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
                    "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        guard n >= 0, n < 100 else { return "\(n)" }
        if n < 20 { return ones[n] }
        let t = tens[n / 10]
        return n % 10 == 0 ? t : "\(t)-\(ones[n % 10])"
    }
}

/// One call-out to speak / show, produced by `TrafficAlertMonitor`.
public struct TrafficCallout: Identifiable, Hashable, Sendable {
    public var id: String { "\(targetID.description)@\(issuedAt.timeIntervalSince1970)" }
    public var targetID: TrafficTargetID
    public var level: TrafficAlertLevel
    public var callsign: String?
    public var clockPosition: Int?
    public var bearingTrue: Double
    public var distanceNM: Double
    public var relativeAltitudeFt: Double?
    public var verticalTrend: TrafficVerticalTrend
    public var timeToCPASeconds: Double?
    /// English speech text.
    public var speechText: String
    /// True when this repeats an earlier call-out for a persisting condition.
    public var isRepeat: Bool
    public var issuedAt: Date
}

/// Turns the continuously re-evaluated traffic picture into discrete call-outs, with
/// hysteresis so a target that flickers around a threshold is not announced repeatedly.
///
/// Rules (per target):
/// * a call-out is issued when the level **rises** above the level last announced and is at
///   least `minimumAnnouncedLevel`;
/// * a persisting level is repeated only after its repeat interval (alerts every 30 s by
///   default, advisories never);
/// * the announced level only falls back once the target stayed below it for
///   `clearDelaySeconds`, so it must genuinely clear before it can be announced again;
/// * at most `maximumCalloutsPerUpdate` call-outs are returned per update, most urgent first.
public struct TrafficAlertMonitor: Hashable, Sendable {
    public struct Configuration: Hashable, Codable, Sendable {
        public var minimumAnnouncedLevel: TrafficAlertLevel = .advisory
        /// Repeat interval for a persisting alert (nil = never repeat).
        public var alertRepeatSeconds: TimeInterval? = 30
        /// Repeat interval for a persisting advisory (nil = never repeat).
        public var advisoryRepeatSeconds: TimeInterval? = nil
        /// Time a target must stay below its announced level before that level is released.
        public var clearDelaySeconds: TimeInterval = 10
        /// Per-target state is forgotten after the target has been absent this long.
        public var forgetAfterSeconds: TimeInterval = 60
        public var maximumCalloutsPerUpdate: Int = 2
        public init() {}
    }

    private struct TargetState: Hashable, Sendable {
        var announcedLevel: TrafficAlertLevel
        var lastAnnouncedAt: Date
        var belowSince: Date?
        var lastSeen: Date
    }

    public var configuration: Configuration
    public var speech: TrafficSpeechFormatter
    private var states: [TrafficTargetID: TargetState] = [:]

    public init(configuration: Configuration = Configuration(), speech: TrafficSpeechFormatter = TrafficSpeechFormatter()) {
        self.configuration = configuration
        self.speech = speech
    }

    /// The level last announced for a target (`.none` when never announced or released).
    public func announcedLevel(for id: TrafficTargetID) -> TrafficAlertLevel {
        states[id]?.announcedLevel ?? .none
    }

    /// Evaluates the latest situations and returns the call-outs to speak now.
    public mutating func update(with situations: [TrafficSituation], at now: Date) -> [TrafficCallout] {
        var callouts: [TrafficCallout] = []
        for situation in situations {
            let level = situation.alertLevel
            var state = states[situation.id] ?? TargetState(announcedLevel: .none, lastAnnouncedAt: .distantPast,
                                                            belowSince: nil, lastSeen: now)
            state.lastSeen = now
            if level > state.announcedLevel {
                state.belowSince = nil
                if level >= configuration.minimumAnnouncedLevel {
                    callouts.append(makeCallout(situation, at: now, isRepeat: false))
                    state.announcedLevel = level
                    state.lastAnnouncedAt = now
                }
            } else if level == state.announcedLevel {
                state.belowSince = nil
                if level >= configuration.minimumAnnouncedLevel, let interval = repeatInterval(for: level),
                   now.timeIntervalSince(state.lastAnnouncedAt) >= interval {
                    callouts.append(makeCallout(situation, at: now, isRepeat: true))
                    state.lastAnnouncedAt = now
                }
            } else {
                let since = state.belowSince ?? now
                state.belowSince = since
                if now.timeIntervalSince(since) >= configuration.clearDelaySeconds {
                    state.announcedLevel = level
                    state.belowSince = nil
                }
            }
            states[situation.id] = state
        }
        // Targets that disappeared: release after the clear delay, forget after a while.
        let present = Set(situations.map(\.id))
        for (id, var state) in states where !present.contains(id) {
            if now.timeIntervalSince(state.lastSeen) >= configuration.forgetAfterSeconds {
                states[id] = nil
                continue
            }
            let since = state.belowSince ?? state.lastSeen
            state.belowSince = since
            if now.timeIntervalSince(since) >= configuration.clearDelaySeconds { state.announcedLevel = .none }
            states[id] = state
        }
        callouts.sort {
            if $0.level != $1.level { return $0.level > $1.level }
            return ($0.timeToCPASeconds ?? .infinity) < ($1.timeToCPASeconds ?? .infinity)
        }
        return Array(callouts.prefix(max(0, configuration.maximumCalloutsPerUpdate)))
    }

    /// Forgets all announcements (e.g. when traffic alerts are re-enabled).
    public mutating func reset() { states.removeAll() }

    private func repeatInterval(for level: TrafficAlertLevel) -> TimeInterval? {
        switch level {
        case .alert: configuration.alertRepeatSeconds
        case .advisory: configuration.advisoryRepeatSeconds
        case .proximate, .none: nil
        }
    }

    private func makeCallout(_ s: TrafficSituation, at now: Date, isRepeat: Bool) -> TrafficCallout {
        TrafficCallout(targetID: s.id, level: s.alertLevel, callsign: s.target.callsign, clockPosition: s.clockPosition,
                       bearingTrue: s.bearingTrue, distanceNM: s.distanceNM, relativeAltitudeFt: s.relativeAltitudeFt,
                       verticalTrend: s.verticalTrend,
                       timeToCPASeconds: s.closestApproach.isConverging ? s.closestApproach.timeToCPASeconds : nil,
                       speechText: speech.text(for: s), isRepeat: isRepeat, issuedAt: now)
    }
}
