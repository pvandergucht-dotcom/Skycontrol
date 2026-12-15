import Foundation
import SkyCore

/// Take-off or landing.
public enum RunwayPerformanceOperation: String, Codable, CaseIterable, Sendable {
    case takeoff, landing
    public var title: String { self == .takeoff ? "Take-off" : "Landing" }
}

/// Runway surface and condition, as used by the UK CAA Safety Sense Leaflet 7 factor tables.
///
/// The SSL 7 grass factors assume grass up to 20 cm on firm soil. Longer grass, soft or
/// waterlogged ground and standing water increase the distances further — sometimes far
/// beyond any factor; do not operate if in doubt.
public enum RunwayPerformanceSurface: String, Codable, CaseIterable, Sendable {
    /// Dry asphalt or concrete — the condition of the book figures (×1.00).
    case pavedDry
    /// Wet paved surface: landing ×1.15. SSL 7 gives no take-off factor for wet paved
    /// runways, so ×1.00 is used for take-off (check the POH).
    case pavedWet
    /// Dry grass up to 20 cm on firm soil: take-off ×1.20, landing ×1.15.
    case grassDry
    /// Wet grass up to 20 cm on firm soil: take-off ×1.30, landing ×1.35.
    case grassWet
    /// Very short wet grass (may be slippery): landing ×1.60. SSL 7 has no separate
    /// take-off factor; the wet-grass take-off factor ×1.30 is used.
    case grassVeryShortWet
    /// Soft ground or snow: "×1.25 or more" — the factor is an input
    /// (`RunwayPerformanceInput.softSurfaceFactor`, minimum 1.25). For landing the same
    /// factor is applied as an absolute minimum; braking on snow can be far worse.
    case softGroundOrSnow

    public var title: String {
        switch self {
        case .pavedDry: "Paved, dry"
        case .pavedWet: "Paved, wet"
        case .grassDry: "Grass ≤ 20 cm, dry"
        case .grassWet: "Grass ≤ 20 cm, wet"
        case .grassVeryShortWet: "Very short grass, wet"
        case .softGroundOrSnow: "Soft ground / snow"
        }
    }

    /// Maps a SkyCore runway surface and a wet flag. Gravel, dirt, sand and unknown
    /// surfaces are treated as grass (unpaved) — conservative for take-off.
    public static func from(_ surface: RunwaySurface, isWet: Bool) -> RunwayPerformanceSurface {
        switch surface {
        case .asphalt, .concrete: isWet ? .pavedWet : .pavedDry
        case .grass, .gravel, .dirt, .sand, .unknown, .water: isWet ? .grassWet : .grassDry
        }
    }
}

/// How a factor defined "per step" (per 10 % mass, per 1000 ft, …) is applied to a
/// fraction or a multiple of that step.
public enum RunwayPerformanceFactorScaling: String, Codable, CaseIterable, Sendable {
    /// Compounded for whole steps and linearly interpolated within a step:
    /// f^⌊n⌋ × (1 + (f − 1)·frac(n)). Exact at whole steps (2000 ft → 1.10² = 1.21) and
    /// never smaller than either pure linear or pure compound scaling. Default.
    case compoundedSteps
    /// Linear: 1 + (f − 1)·n (2000 ft → 1.20).
    case linear
}

/// Credit taken for a headwind. SSL 7 gives no headwind factor; POHs typically allow
/// "−10 % per 10 kt (or 9 kt) of headwind". Taking only half of the reported headwind
/// mirrors the conservative wind convention of certification rules for larger
/// aeroplanes (≤ 50 % of headwind, ≥ 150 % of tailwind).
public enum RunwayPerformanceHeadwindCredit: Codable, Hashable, Sendable {
    /// No credit for headwind (most conservative).
    case none
    /// 50 % of the steady headwind component, credited at 10 % per 10 kt. Default.
    case halfComponent
    /// 100 % of the steady headwind component at 10 % per 10 kt (as many POHs allow).
    case fullComponent
    /// A custom fraction of the headwind credited at a custom rate.
    case custom(fractionOfComponent: Double, percentPer10Kt: Double)

    /// Fraction of the headwind component that is credited.
    public var fractionOfComponent: Double {
        switch self {
        case .none: 0
        case .halfComponent: 0.5
        case .fullComponent: 1
        case .custom(let f, _): f.isFinite ? max(0, min(1, f)) : 0
        }
    }

    /// Distance reduction per 10 kt of credited headwind, percent.
    public var percentPer10Kt: Double {
        switch self {
        case .none: 0
        case .halfComponent, .fullComponent: 10
        case .custom(_, let p): p.isFinite ? max(0, min(50, p)) : 0
        }
    }
}

/// Reference temperature for the temperature factor.
public enum RunwayPerformanceTemperatureReference: Codable, Hashable, Sendable {
    /// Deviation of the OAT from ISA at the pressure altitude. Default: the book figures
    /// are ISA sea level and pressure is covered by the altitude factor.
    case isaAtPressureAltitude
    /// Deviation of the OAT from the temperature the book figures were read at.
    case bookTemperature(celsius: Double)
}

/// A table of SSL 7-style factors ("multiply the distance by … per …").
public struct RunwayPerformanceFactorTable: Codable, Hashable, Sendable {
    /// Per 10 % increase of mass above the book mass.
    public var massPer10Percent: Double
    /// Per 1000 ft of pressure altitude.
    public var per1000FtPressureAltitude: Double
    /// Per 10 °C above the reference temperature.
    public var per10CAboveReference: Double
    public var pavedWet: Double
    public var grassDry: Double
    public var grassWet: Double
    public var grassVeryShortWet: Double
    /// Per 2 % of adverse slope (uphill for take-off, downhill for landing).
    public var adverseSlopePer2Percent: Double
    /// For a tailwind component of 10 % of the reference speed (lift-off / landing speed).
    public var tailwindPer10PercentOfSpeed: Double
    /// Recommended additional safety factor when the POH data is unfactored.
    public var safetyFactor: Double

    public init(massPer10Percent: Double, per1000FtPressureAltitude: Double, per10CAboveReference: Double,
                pavedWet: Double, grassDry: Double, grassWet: Double, grassVeryShortWet: Double,
                adverseSlopePer2Percent: Double, tailwindPer10PercentOfSpeed: Double, safetyFactor: Double) {
        self.massPer10Percent = massPer10Percent
        self.per1000FtPressureAltitude = per1000FtPressureAltitude
        self.per10CAboveReference = per10CAboveReference
        self.pavedWet = pavedWet
        self.grassDry = grassDry
        self.grassWet = grassWet
        self.grassVeryShortWet = grassVeryShortWet
        self.adverseSlopePer2Percent = adverseSlopePer2Percent
        self.tailwindPer10PercentOfSpeed = tailwindPer10PercentOfSpeed
        self.safetyFactor = safetyFactor
    }

    /// UK CAA Safety Sense Leaflet 7 take-off factors (distance to 50 ft): mass +10 % ×1.20,
    /// +1000 ft ×1.10, +10 °C ×1.10, dry grass ×1.20, wet grass ×1.30, 2 % uphill ×1.10,
    /// tailwind of 10 % of lift-off speed ×1.20, safety factor ×1.33. SSL 7 lists no wet
    /// paved / very short wet grass take-off factor: ×1.00 and the wet-grass ×1.30 are used.
    public static let ssl7Takeoff = RunwayPerformanceFactorTable(
        massPer10Percent: 1.20, per1000FtPressureAltitude: 1.10, per10CAboveReference: 1.10,
        pavedWet: 1.00, grassDry: 1.20, grassWet: 1.30, grassVeryShortWet: 1.30,
        adverseSlopePer2Percent: 1.10, tailwindPer10PercentOfSpeed: 1.20, safetyFactor: 1.33)

    /// UK CAA Safety Sense Leaflet 7 landing factors (distance from 50 ft): mass +10 % ×1.10,
    /// +1000 ft ×1.05, +10 °C ×1.05, dry grass ×1.15, wet grass ×1.35, wet paved ×1.15,
    /// very short wet grass ×1.60, 2 % downhill ×1.10, tailwind of 10 % of landing speed
    /// ×1.20, safety factor ×1.43.
    public static let ssl7Landing = RunwayPerformanceFactorTable(
        massPer10Percent: 1.10, per1000FtPressureAltitude: 1.05, per10CAboveReference: 1.05,
        pavedWet: 1.15, grassDry: 1.15, grassWet: 1.35, grassVeryShortWet: 1.60,
        adverseSlopePer2Percent: 1.10, tailwindPer10PercentOfSpeed: 1.20, safetyFactor: 1.43)

    public static func ssl7(for operation: RunwayPerformanceOperation) -> RunwayPerformanceFactorTable {
        operation == .takeoff ? ssl7Takeoff : ssl7Landing
    }
}

/// One multiplicative factor of the breakdown.
public struct RunwayPerformanceFactor: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case mass, pressureAltitude, temperature, surface, slope, tailwind, headwind, additional, safety
    }

    public var id: String { "\(kind.rawValue)|\(title)" }
    public var kind: Kind
    /// "Pressure altitude".
    public var title: String
    /// "1250 ft: ×1.10 per 1000 ft".
    public var detail: String
    public var factor: Double

    public init(kind: Kind = .additional, title: String, detail: String = "", factor: Double) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.factor = factor
    }

    /// (factor − 1) × 100.
    public var percentChange: Double { (factor - 1) * 100 }
    /// "×1.20".
    public var factorText: String { "×\(SkyAircraftSupport.fixed(factor, 2))" }
}

/// Declared distances of the runway direction in use (metres).
public struct RunwayPerformanceAvailableDistances: Codable, Hashable, Sendable {
    public var toraM: Double?
    public var todaM: Double?
    public var asdaM: Double?
    public var ldaM: Double?
    /// Physical runway length — the fallback when declared distances are not published.
    public var runwayLengthM: Double?

    public init(toraM: Double? = nil, todaM: Double? = nil, asdaM: Double? = nil, ldaM: Double? = nil,
                runwayLengthM: Double? = nil) {
        self.toraM = Self.clean(toraM)
        self.todaM = Self.clean(todaM)
        self.asdaM = Self.clean(asdaM)
        self.ldaM = Self.clean(ldaM)
        self.runwayLengthM = Self.clean(runwayLengthM)
    }

    /// From a SkyCore runway end, with the runway length as fallback.
    public init(end: RunwayEnd, runwayLengthM: Double?) {
        self.init(toraM: end.toraM, todaM: end.todaM, asdaM: end.asdaM, ldaM: end.ldaM, runwayLengthM: runwayLengthM)
    }

    private static func clean(_ v: Double?) -> Double? {
        guard let v, v.isFinite, v > 0 else { return nil }
        return v
    }

    /// TORA, else runway length.
    public var takeoffRun: (meters: Double, source: String)? {
        if let t = toraM { return (t, "TORA") }
        return runwayLengthM.map { ($0, "runway length") }
    }
    /// TODA, else TORA, else runway length.
    public var takeoffDistance: (meters: Double, source: String)? {
        if let t = todaM { return (t, "TODA") }
        if let t = toraM { return (t, "TORA") }
        return runwayLengthM.map { ($0, "runway length") }
    }
    /// ASDA, else TORA, else runway length.
    public var accelerateStop: (meters: Double, source: String)? {
        if let t = asdaM { return (t, "ASDA") }
        if let t = toraM { return (t, "TORA") }
        return runwayLengthM.map { ($0, "runway length") }
    }
    /// LDA, else runway length.
    public var landingDistance: (meters: Double, source: String)? {
        if let t = ldaM { return (t, "LDA") }
        return runwayLengthM.map { ($0, "runway length") }
    }
}

/// Verdict of a distance check.
public enum RunwayPerformanceVerdict: String, Codable, CaseIterable, Sendable, Comparable {
    /// Required ≤ available with at least the marginal threshold to spare.
    case ok
    /// Available distance unknown — nothing could be checked.
    case unknown
    /// Required ≤ available but with less than the marginal threshold to spare.
    case marginal
    /// Required > available. Do not go.
    case insufficient

    private var rank: Int {
        switch self { case .ok: 0; case .unknown: 1; case .marginal: 2; case .insufficient: 3 }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }

    public var title: String {
        switch self {
        case .ok: "OK"
        case .unknown: "Not checked"
        case .marginal: "Marginal"
        case .insufficient: "Insufficient"
        }
    }
}

/// Required vs available for one declared distance.
public struct RunwayPerformanceDistanceCheck: Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Factored ground roll vs TORA.
        case takeoffRun
        /// Factored distance to 50 ft vs TODA.
        case takeoffDistance
        /// Factored distance from 50 ft vs LDA.
        case landingDistance

        public var title: String {
            switch self {
            case .takeoffRun: "Take-off run"
            case .takeoffDistance: "Take-off distance to 50 ft"
            case .landingDistance: "Landing distance from 50 ft"
            }
        }
    }

    public var id: Kind { kind }
    public var kind: Kind
    public var requiredM: Double
    public var availableM: Double?
    /// "TORA", "TODA", "LDA" or "runway length".
    public var availableSource: String?
    /// (available / required − 1) × 100; nil when either is unknown.
    public var marginPercent: Double?
    public var verdict: RunwayPerformanceVerdict

    public init(kind: Kind, requiredM: Double, availableM: Double?, availableSource: String?, marginPercent: Double?,
                verdict: RunwayPerformanceVerdict) {
        self.kind = kind
        self.requiredM = requiredM
        self.availableM = availableM
        self.availableSource = availableSource
        self.marginPercent = marginPercent
        self.verdict = verdict
    }
}
