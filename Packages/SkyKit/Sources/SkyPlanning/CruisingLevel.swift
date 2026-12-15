import Foundation
import SkyCore

/// Semicircle of the VFR cruising-level table (SERA Appendix 3).
public enum CruisingLevelDirection: String, Codable, CaseIterable, Sendable {
    /// Magnetic track 000°–179°: odd thousands + 500 ft (3500 ft, FL055, FL075…).
    case eastbound
    /// Magnetic track 180°–359°: even thousands + 500 ft (2500 ft, 4500 ft, FL065…).
    case westbound

    public var displayName: String { self == .eastbound ? "Eastbound (000–179°M): odd + 500" : "Westbound (180–359°M): even + 500" }
}

/// A VFR cruising level: an altitude (at or below the transition altitude) or a flight level.
public struct CruisingLevelSuggestion: Codable, Hashable, Sendable, Comparable, Identifiable {
    public var id: String { displayName }
    /// Nominal value in feet: altitude AMSL, or FL × 100 (pressure altitude) for flight levels.
    public var nominalFt: Double
    public var isFlightLevel: Bool
    /// Flight level number (55 for FL055), nil for altitudes.
    public var flightLevel: Int?
    /// Approximate true altitude AMSL at the QNH used (equals `nominalFt` for altitudes).
    public var altitudeAtQNHFt: Double
    public var direction: CruisingLevelDirection

    public init(nominalFt: Double, isFlightLevel: Bool, altitudeAtQNHFt: Double, direction: CruisingLevelDirection) {
        self.nominalFt = nominalFt
        self.isFlightLevel = isFlightLevel
        self.flightLevel = isFlightLevel ? Int((nominalFt / 100).rounded()) : nil
        self.altitudeAtQNHFt = altitudeAtQNHFt
        self.direction = direction
    }

    /// "3500 ft" or "FL055".
    public var displayName: String {
        if let fl = flightLevel {
            return "FL" + (fl < 10 ? "00\(fl)" : (fl < 100 ? "0\(fl)" : "\(fl)"))
        }
        return "\(PlanningFormat.int(nominalFt)) ft"
    }

    public static func < (lhs: CruisingLevelSuggestion, rhs: CruisingLevelSuggestion) -> Bool {
        lhs.altitudeAtQNHFt < rhs.altitudeAtQNHFt
    }
}

/// Result of checking a planned altitude against the VFR cruising-level rules.
public struct CruisingLevelCheck: Codable, Hashable, Sendable {
    public enum Issue: String, Codable, Sendable {
        /// A valid VFR level, but for the opposite semicircle.
        case wrongSemicircle
        /// Not a "thousands + 500 ft" level at all.
        case notACruisingLevel
        /// A flight level that, at this QNH, is not above the transition altitude.
        case flightLevelNotAvailable
    }

    public var plannedAltitudeFt: Double
    public var magneticTrack: Double
    public var heightAboveGroundFt: Double
    public var direction: CruisingLevelDirection
    /// False when the aircraft is not more than 3000 ft above the ground (any altitude may be flown).
    public var isApplicable: Bool
    /// Above the transition altitude: the level must be flown as a flight level on 1013.25 hPa.
    public var isAboveTransitionAltitude: Bool
    /// The flight level the planned value corresponds to when above the transition altitude.
    public var flightLevel: Int?
    public var issue: Issue?
    /// Nearest valid levels for the track (one below, one above, when they exist).
    public var suggestions: [CruisingLevelSuggestion]
    public var message: String

    public var isCompliant: Bool { issue == nil }
}

/// VFR cruising-level advisor for the semicircular rule.
///
/// SERA.5005(g) requires VFR flights in level cruise more than 3000 ft above the
/// ground or water (or a higher datum set by the authority) to use the levels of
/// the table in SERA Appendix 3: magnetic track 000–179° → odd thousands + 500 ft,
/// 180–359° → even thousands + 500 ft. Above the transition altitude (4500 ft in
/// the Brussels FIR) levels are flight levels (FL055, FL065…) flown on 1013.25 hPa.
/// The published transition level (ATIS/AIP) takes precedence over the QNH-based
/// estimate used here; national deviations may exist — check the AIP (ENR 1.7).
public struct CruisingLevelAdvisor: Codable, Hashable, Sendable {
    /// Transition altitude, ft (Brussels FIR: 4500 ft).
    public var transitionAltitudeFt: Double
    /// Height above ground above which the rule applies (SERA: 3000 ft).
    public var applicabilityHeightFt: Double
    /// Published transition level (e.g. 55 for FL055). When nil, a flight level is
    /// usable if its altitude at the QNH is above the transition altitude.
    public var transitionLevel: Int?
    /// Highest flight level offered (VFR above FL195 is generally not permitted).
    public var maximumFlightLevel: Int

    public init(transitionAltitudeFt: Double = 4500, applicabilityHeightFt: Double = 3000,
                transitionLevel: Int? = nil, maximumFlightLevel: Int = 195) {
        self.transitionAltitudeFt = transitionAltitudeFt
        self.applicabilityHeightFt = applicabilityHeightFt
        self.transitionLevel = transitionLevel
        self.maximumFlightLevel = maximumFlightLevel
    }

    /// Brussels FIR defaults (TA 4500 ft).
    public static let brusselsFIR = CruisingLevelAdvisor()

    /// Semicircle for a magnetic track (000–179 east, 180–359 west).
    public func direction(forMagneticTrack track: Double) -> CruisingLevelDirection {
        let t = track.isFinite ? Geodesy.normalize(track) : 0
        return t < 180 ? .eastbound : .westbound
    }

    /// True when `altitudeFt` lies above the transition altitude (to be flown as a flight level).
    public func isAboveTransitionAltitude(_ altitudeFt: Double) -> Bool {
        altitudeFt > transitionAltitudeFt + 0.5
    }

    /// "2500 ft" at or below the transition altitude, otherwise "FL055".
    public func displayString(forAltitudeFt altitudeFt: Double) -> String {
        PlanningFormat.altitude(altitudeFt, transitionAltitudeFt: transitionAltitudeFt)
    }

    /// All valid VFR cruising levels for a magnetic track between two altitudes
    /// (inclusive, ft AMSL at `qnhHPa`), lowest first. Altitudes up to the transition
    /// altitude are returned as altitudes, higher ones as flight levels.
    public func validLevels(magneticTrack: Double, minimumAltitudeFt: Double = 0,
                            maximumAltitudeFt: Double = 19_500, qnhHPa: Double = VerticalLimit.standardQNH) -> [CruisingLevelSuggestion] {
        let dir = direction(forMagneticTrack: magneticTrack)
        let lo = minimumAltitudeFt.isFinite ? minimumAltitudeFt : 0
        let hi = maximumAltitudeFt.isFinite ? maximumAltitudeFt : Double(maximumFlightLevel) * 100 + 1000
        guard hi >= lo else { return [] }
        let qnh = qnhHPa.isFinite ? qnhHPa : VerticalLimit.standardQNH
        var out: [CruisingLevelSuggestion] = []
        // thousands index n: level = n*1000 + 500; eastbound odd n, westbound even n.
        var n = 0
        let maxFL = min(maximumFlightLevel, 995)
        while n * 10 + 5 <= maxFL {
            let parityOK = dir == .eastbound ? n % 2 == 1 : n % 2 == 0
            if parityOK {
                let nominal = Double(n) * 1000 + 500
                if nominal <= transitionAltitudeFt + 0.5 {
                    if nominal >= lo - 0.5 && nominal <= hi + 0.5 {
                        out.append(CruisingLevelSuggestion(nominalFt: nominal, isFlightLevel: false,
                                                           altitudeAtQNHFt: nominal, direction: dir))
                    }
                } else {
                    let alt = VerticalLimit.flightLevel(nominal / 100).altitudeFt(qnh: qnh)
                    if flightLevelUsable(nominalFt: nominal, altitudeAtQNH: alt), alt >= lo - 0.5, alt <= hi + 0.5 {
                        out.append(CruisingLevelSuggestion(nominalFt: nominal, isFlightLevel: true,
                                                           altitudeAtQNHFt: alt, direction: dir))
                    }
                }
            }
            n += 1
        }
        return out.sorted()
    }

    /// The lowest valid level at or above `minimumAltitudeFt` (and at or below the maximum), if any.
    public func suggestedLevel(magneticTrack: Double, minimumAltitudeFt: Double,
                               maximumAltitudeFt: Double = 19_500, qnhHPa: Double = VerticalLimit.standardQNH) -> CruisingLevelSuggestion? {
        validLevels(magneticTrack: magneticTrack, minimumAltitudeFt: minimumAltitudeFt,
                    maximumAltitudeFt: maximumAltitudeFt, qnhHPa: qnhHPa).first
    }

    /// Checks a planned altitude. Values above the transition altitude are interpreted as
    /// flight levels (5500 → FL055).
    /// - Parameter groundElevationFt: terrain below (use the lowest terrain of the leg to
    ///   find whether any part is more than 3000 ft above the ground).
    public func check(altitudeFt: Double, magneticTrack: Double, groundElevationFt: Double = 0,
                      qnhHPa: Double = VerticalLimit.standardQNH) -> CruisingLevelCheck {
        let alt = altitudeFt.isFinite ? altitudeFt : 0
        let ground = groundElevationFt.isFinite ? groundElevationFt : 0
        let dir = direction(forMagneticTrack: magneticTrack)
        let height = alt - ground
        let aboveTA = isAboveTransitionAltitude(alt)
        let fl: Int? = aboveTA ? Int((alt / 100).rounded()) : nil
        let applicable = height > applicabilityHeightFt + 0.5
        let display = displayString(forAltitudeFt: alt)
        let track = PlanningFormat.direction(magneticTrack.isFinite ? magneticTrack : 0)

        // Nearest valid levels around the planned altitude (min level just above the ground limit).
        let all = validLevels(magneticTrack: magneticTrack, minimumAltitudeFt: -1000, maximumAltitudeFt: 19_500, qnhHPa: qnhHPa)
        let compareValue: (CruisingLevelSuggestion) -> Double = { $0.nominalFt }
        let below = all.last { compareValue($0) < alt - 0.5 }
        let above = all.first { compareValue($0) > alt + 0.5 }
        let suggestions = [below, above].compactMap { $0 }

        guard applicable else {
            return CruisingLevelCheck(plannedAltitudeFt: alt, magneticTrack: magneticTrack, heightAboveGroundFt: height,
                                      direction: dir, isApplicable: false, isAboveTransitionAltitude: aboveTA,
                                      flightLevel: fl, issue: nil, suggestions: suggestions,
                                      message: "\(display) is not more than \(PlanningFormat.int(applicabilityHeightFt)) ft above the ground: the semicircular rule does not apply.")
        }
        let remainder = (alt - 500).truncatingRemainder(dividingBy: 1000)
        let isHalfThousand = abs(remainder) < 1 || abs(abs(remainder) - 1000) < 1
        var issue: CruisingLevelCheck.Issue?
        var message: String
        if !isHalfThousand {
            issue = .notACruisingLevel
            message = "\(display) is not a VFR cruising level for track \(track)M (\(dir == .eastbound ? "odd" : "even") thousands + 500 ft)."
        } else {
            let n = Int(((alt - 500) / 1000).rounded())
            let odd = abs(n) % 2 == 1
            if (dir == .eastbound) != odd {
                issue = .wrongSemicircle
                message = "\(display) is a cruising level for the opposite direction; track \(track)M requires \(dir == .eastbound ? "odd" : "even") thousands + 500 ft."
            } else if aboveTA, !flightLevelUsable(nominalFt: alt, altitudeAtQNH: VerticalLimit.flightLevel(alt / 100).altitudeFt(qnh: qnhHPa)) {
                issue = .flightLevelNotAvailable
                message = "\(display) is not above the transition altitude at QNH \(PlanningFormat.int(qnhHPa)) hPa (check the transition level)."
            } else {
                message = aboveTA
                    ? "\(display) complies with the semicircular rule for track \(track)M (fly on 1013 hPa above \(PlanningFormat.int(transitionAltitudeFt)) ft)."
                    : "\(display) complies with the semicircular rule for track \(track)M."
            }
        }
        if issue != nil, !suggestions.isEmpty {
            message += " Nearest valid: " + suggestions.map(\.displayName).joined(separator: " / ") + "."
        }
        return CruisingLevelCheck(plannedAltitudeFt: alt, magneticTrack: magneticTrack, heightAboveGroundFt: height,
                                  direction: dir, isApplicable: true, isAboveTransitionAltitude: aboveTA, flightLevel: fl,
                                  issue: issue, suggestions: suggestions, message: message)
    }

    private func flightLevelUsable(nominalFt: Double, altitudeAtQNH: Double) -> Bool {
        if let tl = transitionLevel { return nominalFt >= Double(tl) * 100 - 0.5 }
        return altitudeAtQNH > transitionAltitudeFt + 0.5
    }
}
