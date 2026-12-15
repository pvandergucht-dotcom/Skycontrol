import Foundation

/// Provides magnetic variation (declination): degrees, EAST POSITIVE.
/// magnetic = true − variation (east variation → magnetic heading is smaller).
public protocol MagneticModel: Sendable {
    func variation(at coordinate: Coordinate, date: Date) -> Double
}

/// A fixed, pilot-entered variation (e.g. read off the ICAO chart).
public struct FixedMagneticModel: MagneticModel {
    public var variationDegrees: Double
    public init(_ variationDegrees: Double) { self.variationDegrees = variationDegrees }
    public func variation(at coordinate: Coordinate, date: Date) -> Double { variationDegrees }
}

/// Regional linear approximation of the World Magnetic Model for Belgium,
/// Luxembourg and the neighbouring parts of NL / FR / DE / UK.
///
/// Accuracy is roughly ±0.7° inside 48–54°N, 1°W–9°E, which is adequate for VFR
/// headings (rounded to whole degrees) but it is NOT a substitute for the WMM.
/// Load an official `WMM.COF` with `SphericalHarmonicMagneticModel` for full accuracy.
public struct BeneluxMagneticModel: MagneticModel {
    /// Declination at Brussels (50.85°N, 4.35°E) at epoch 2025.0, degrees east.
    public var brusselsAtEpoch = 2.2
    public var epochYear = 2025.0
    /// Degrees of declination change per degree of longitude / latitude.
    public var perDegreeLongitude = 0.33
    public var perDegreeLatitude = 0.05
    /// Secular variation, degrees per year.
    public var annualChange = 0.17

    public init() {}

    public func variation(at coordinate: Coordinate, date: Date) -> Double {
        let years = date.timeIntervalSince1970 / (365.25 * 86_400) + 1970 - epochYear
        return brusselsAtEpoch
            + perDegreeLongitude * (coordinate.longitude - 4.35)
            + perDegreeLatitude * (coordinate.latitude - 50.85)
            + annualChange * years
    }
}

/// Shared conversions between true and magnetic directions.
public enum MagneticVariation {
    /// The default model used across the app.
    public static let defaultModel: any MagneticModel = BeneluxMagneticModel()

    public static func variation(at coordinate: Coordinate, date: Date = Date(),
                                 model: any MagneticModel = defaultModel) -> Double {
        model.variation(at: coordinate, date: date)
    }

    /// Converts a true direction to magnetic at `coordinate`.
    public static func magnetic(fromTrue trueDegrees: Double, at coordinate: Coordinate, date: Date = Date(),
                                model: any MagneticModel = defaultModel) -> Double {
        Geodesy.normalize(trueDegrees - model.variation(at: coordinate, date: date))
    }

    /// Converts a magnetic direction to true at `coordinate`.
    public static func trueDirection(fromMagnetic magneticDegrees: Double, at coordinate: Coordinate, date: Date = Date(),
                                     model: any MagneticModel = defaultModel) -> Double {
        Geodesy.normalize(magneticDegrees + model.variation(at: coordinate, date: date))
    }

    /// "2°E" / "1°W".
    public static func formatted(_ variation: Double) -> String {
        let r = (abs(variation) * 10).rounded() / 10
        let s = r == r.rounded() ? String(format: "%.0f", r) : String(format: "%.1f", r)
        return variation >= 0 ? "\(s)°E" : "\(s)°W"
    }
}
