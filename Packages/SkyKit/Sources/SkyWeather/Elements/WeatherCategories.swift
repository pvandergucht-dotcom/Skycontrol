import Foundation

/// FAA-style flight category derived from ceiling and visibility.
///
/// Thresholds (FAA, converted to metres): LIFR ceiling < 500 ft or visibility < 1 SM (≈1600 m);
/// IFR ceiling < 1000 ft or visibility < 3 SM (≈4800 m); MVFR ceiling ≤ 3000 ft or
/// visibility ≤ 5 SM (≈8000 m); otherwise VFR. These are a convenient colour code, not an
/// EASA/SERA legal VMC criterion.
public enum WeatherFlightCategory: String, Codable, Hashable, Sendable, CaseIterable, Comparable {
    case vfr = "VFR", mvfr = "MVFR", ifr = "IFR", lifr = "LIFR"

    /// 0 = VFR … 3 = LIFR (higher is worse).
    public var severityRank: Int {
        switch self {
        case .vfr: 0
        case .mvfr: 1
        case .ifr: 2
        case .lifr: 3
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.severityRank < rhs.severityRank }

    /// "VFR", "MVFR"…
    public var abbreviation: String { rawValue }

    /// "Marginal VFR", "Low IFR"…
    public var name: String {
        switch self {
        case .vfr: "VFR"
        case .mvfr: "Marginal VFR"
        case .ifr: "IFR"
        case .lifr: "Low IFR"
        }
    }

    /// Colour conventionally used on maps: green, blue, red, magenta.
    public var conventionalColourName: String {
        switch self {
        case .vfr: "green"
        case .mvfr: "blue"
        case .ifr: "red"
        case .lifr: "magenta"
        }
    }

    /// 1 SM ≈ 1600 m, 3 SM ≈ 4800 m, 5 SM ≈ 8000 m (rounded as European reports use metres).
    public static let lifrVisibilityMetres = 1600.0
    /// Below this visibility (m): IFR.
    public static let ifrVisibilityMetres = 4800.0
    /// At or below this visibility (m): MVFR.
    public static let mvfrVisibilityMetres = 8000.0
    /// Below this ceiling (ft): LIFR.
    public static let lifrCeilingFt = 500.0
    /// Below this ceiling (ft): IFR.
    public static let ifrCeilingFt = 1000.0
    /// At or below this ceiling (ft): MVFR.
    public static let mvfrCeilingFt = 3000.0

    /// The category for a ceiling (nil = no ceiling) and a prevailing visibility in metres.
    public static func from(ceilingFt: Double?, visibilityMetres: Double) -> WeatherFlightCategory {
        let c = ceilingFt ?? .infinity
        let v = visibilityMetres
        if c < lifrCeilingFt || v < lifrVisibilityMetres { return .lifr }
        if c < ifrCeilingFt || v < ifrVisibilityMetres { return .ifr }
        if c <= mvfrCeilingFt || v <= mvfrVisibilityMetres { return .mvfr }
        return .vfr
    }

    /// The category for a visibility reported in statute miles (US-style `5SM`), using the
    /// exact FAA mile thresholds: LIFR < 1 SM, IFR < 3 SM, MVFR ≤ 5 SM. (The rounded metre
    /// thresholds would put a reported `5SM` — 8047 m — in VFR.)
    public static func from(ceilingFt: Double?, visibilityStatuteMiles: Double) -> WeatherFlightCategory {
        let c = ceilingFt ?? .infinity
        let v = visibilityStatuteMiles
        if c < lifrCeilingFt || v < 1 { return .lifr }
        if c < ifrCeilingFt || v < 3 { return .ifr }
        if c <= mvfrCeilingFt || v <= 5 { return .mvfr }
        return .vfr
    }
}

/// NATO military aerodrome colour state, as appended to METARs/TAFs of Belgian (and other
/// NATO) military aerodromes such as EBBL, EBFS, EBBE, EBFN.
///
/// The thresholds below are the commonly published NATO values (base of the lowest cloud
/// layer of SCT — 3/8 — or more, and visibility). National variants exist; the YLO1/YLO2
/// split in particular is **unverified** — check against the national military AIP.
public enum NATOColourState: String, Codable, Hashable, Sendable, CaseIterable, Comparable {
    case blue = "BLU", white = "WHT", green = "GRN"
    case yellow1 = "YLO1", yellow = "YLO", yellow2 = "YLO2"
    case amber = "AMB", red = "RED"

    /// 0 = BLU … 7 = RED (higher is worse). YLO sits between YLO1 and YLO2.
    public var severityRank: Int {
        switch self {
        case .blue: 0
        case .white: 1
        case .green: 2
        case .yellow1: 3
        case .yellow: 4
        case .yellow2: 5
        case .amber: 6
        case .red: 7
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.severityRank < rhs.severityRank }

    /// "Blue", "Yellow 1"…
    public var name: String {
        switch self {
        case .blue: "Blue"
        case .white: "White"
        case .green: "Green"
        case .yellow1: "Yellow 1"
        case .yellow: "Yellow"
        case .yellow2: "Yellow 2"
        case .amber: "Amber"
        case .red: "Red"
        }
    }

    /// Lowest cloud base (SCT or more) for this state, ft above aerodrome level. Nil for RED.
    public var minimumCloudBaseFt: Double? {
        switch self {
        case .blue: 2500
        case .white: 1500
        case .green: 700
        case .yellow1: 500
        case .yellow, .yellow2: 300
        case .amber: 200
        case .red: nil
        }
    }

    /// Minimum visibility for this state, metres. Nil for RED.
    public var minimumVisibilityMetres: Double? {
        switch self {
        case .blue: 8000
        case .white: 5000
        case .green: 3700
        case .yellow1: 2500
        case .yellow, .yellow2: 1600
        case .amber: 800
        case .red: nil
        }
    }

    /// "cloud base ≥ 2500 ft and visibility ≥ 8 km".
    public var criteriaDescription: String {
        guard let base = minimumCloudBaseFt, let vis = minimumVisibilityMetres else {
            return "below AMBER (cloud base < 200 ft or visibility < 800 m)"
        }
        let visText = vis >= 1000 ? "\(wxNumber(vis / 1000)) km" : "\(Int(vis)) m"
        return "cloud base ≥ \(Int(base)) ft and visibility ≥ \(visText)"
    }

    /// Computes the colour state from the lowest cloud base of SCT or more (nil = none) and
    /// the visibility.
    ///
    /// This is an approximation for display: the official state is assigned by the
    /// military forecaster and may differ (it can consider other factors and national rules).
    /// - Parameter distinguishYellowSubdivisions: return YLO1/YLO2 instead of YLO
    ///   (YLO1 ≥ 500 ft & ≥ 2.5 km — unverified national variant).
    public static func computed(cloudBaseFt: Double?, visibilityMetres: Double,
                                distinguishYellowSubdivisions: Bool = false) -> NATOColourState {
        let base = cloudBaseFt ?? .infinity
        let order: [NATOColourState] = distinguishYellowSubdivisions
            ? [.blue, .white, .green, .yellow1, .yellow2, .amber]
            : [.blue, .white, .green, .yellow, .amber]
        for state in order {
            if let b = state.minimumCloudBaseFt, let v = state.minimumVisibilityMetres,
               base >= b, visibilityMetres >= v {
                return state
            }
        }
        return .red
    }
}

/// A reported NATO colour code, e.g. `GRN`, `YLO1`, `BLACKBLU`.
///
/// The `BLACK` prefix means the aerodrome is unusable for reasons other than weather
/// (e.g. runway blocked); the colour that follows still describes the weather.
public struct NATOColourCode: Codable, Hashable, Sendable, CustomStringConvertible {
    /// The weather colour state.
    public var state: NATOColourState
    /// `BLACK` prefix: aerodrome unusable for reasons other than weather.
    public var isBlack: Bool

    /// Creates a value from already-decoded components.
    public init(state: NATOColourState, isBlack: Bool = false) {
        self.state = state
        self.isBlack = isBlack
    }

    /// Parses `BLU`, `WHT`, `GRN`, `YLO`, `YLO1`, `YLO2`, `AMB`, `RED`, optionally prefixed with `BLACK`.
    public init?(code: String) {
        var s = Substring(code.uppercased())
        var black = false
        if s.hasPrefix("BLACK") { black = true; s = s.dropFirst(5) }
        guard let st = NATOColourState(rawValue: String(s)) else { return nil }
        self.init(state: st, isBlack: black)
    }

    /// The code as it appears in reports (`BLACKGRN`).
    public var code: String { (isBlack ? "BLACK" : "") + state.rawValue }

    public var description: String { code }

    /// "GRN — Green (cloud base ≥ 700 ft and visibility ≥ 3.7 km)".
    public var plainLanguage: String {
        var s = "\(state.rawValue) — \(state.name) (\(state.criteriaDescription))"
        if isBlack { s = "BLACK: aerodrome unusable for reasons other than weather; " + s }
        return s
    }
}
