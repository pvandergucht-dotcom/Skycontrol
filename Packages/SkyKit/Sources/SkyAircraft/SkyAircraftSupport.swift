import Foundation
import SkyCore

/// Internal helpers shared by the SkyAircraft calculators. Nothing here is public,
/// so none of these names can clash with other SkyKit modules in the app.
enum SkyAircraftSupport {
    /// Fixed-point text with POSIX formatting (stable in tests, no locale grouping).
    static func fixed(_ value: Double, _ decimals: Int) -> String {
        guard value.isFinite else { return "–" }
        let d = max(0, min(6, decimals))
        // Avoid "-0" in displays.
        let scale = pow(10.0, Double(d))
        let rounded = (value * scale).rounded() / scale
        return String(format: "%.\(d)f", rounded == 0 ? 0 : rounded)
    }

    /// Finite, non-negative value (NaN, ±∞ and negatives become 0).
    static func nonNegative(_ value: Double) -> Double {
        value.isFinite && value > 0 ? value : 0
    }

    /// A finite value or nil.
    static func finite(_ value: Double?) -> Double? {
        guard let v = value, v.isFinite else { return nil }
        return v
    }

    /// Feet in one international nautical mile.
    static let feetPerNM = UnitConversion.metersPerNM / UnitConversion.metersPerFoot
}

extension WeightBalanceUnits {
    /// Length of one arm unit in metres (m → 1, mm → 0.001, in → 0.0254).
    var skyAircraftArmUnitInMeters: Double {
        switch self {
        case .kilogramsMeters: 1
        case .kilogramsMillimeters: 0.001
        case .poundsInches: UnitConversion.metersPerInch
        }
    }

    /// Decimals used to show an arm in these units.
    var skyAircraftArmDecimals: Int {
        switch self {
        case .kilogramsMeters: 3
        case .kilogramsMillimeters: 0
        case .poundsInches: 1
        }
    }

    /// Decimals used to show a moment in these units.
    var skyAircraftMomentDecimals: Int {
        switch self {
        case .kilogramsMeters: 1
        case .kilogramsMillimeters, .poundsInches: 0
        }
    }
}
