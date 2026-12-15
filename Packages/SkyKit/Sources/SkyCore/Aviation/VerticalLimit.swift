import Foundation

/// An airspace (or NOTAM) vertical limit such as `GND`, `1500 ft AMSL`,
/// `2000 ft AGL`, `FL 65` or `UNL`.
public struct VerticalLimit: Codable, Hashable, Sendable, CustomStringConvertible {
    public enum Reference: String, Codable, Sendable, CaseIterable {
        /// Ground / surface. `value` is ignored.
        case ground
        /// Feet above mean sea level.
        case msl
        /// Feet above ground level.
        case agl
        /// Flight level; `value` is the FL number (65 = FL065).
        case flightLevel
        /// No upper limit. `value` is ignored.
        case unlimited
    }

    public var value: Double
    public var reference: Reference

    public init(value: Double, reference: Reference) {
        self.value = value
        self.reference = reference
    }

    public static let ground = VerticalLimit(value: 0, reference: .ground)
    public static let unlimited = VerticalLimit(value: 0, reference: .unlimited)
    public static func feetMSL(_ ft: Double) -> VerticalLimit { .init(value: ft, reference: .msl) }
    public static func feetAGL(_ ft: Double) -> VerticalLimit { .init(value: ft, reference: .agl) }
    public static func flightLevel(_ fl: Double) -> VerticalLimit { .init(value: fl, reference: .flightLevel) }

    /// Standard QNH used when converting flight levels without a real QNH.
    public static let standardQNH = 1013.25
    /// Feet per hPa used to convert pressure altitude to altitude (near sea level).
    public static let feetPerHPa = 27.0

    /// Approximate altitude in feet AMSL.
    /// - Parameters:
    ///   - groundElevationFt: terrain elevation below the point of interest (AGL/GND limits).
    ///     When unknown, 0 is assumed, which is conservative for lower limits in Belgium.
    ///   - qnh: actual QNH in hPa used to convert flight levels.
    public func altitudeFt(groundElevationFt: Double? = nil, qnh: Double? = nil) -> Double {
        switch reference {
        case .ground: return groundElevationFt ?? 0
        case .msl: return value
        case .agl: return value + (groundElevationFt ?? 0)
        case .flightLevel:
            let q = qnh ?? Self.standardQNH
            return value * 100 + (q - Self.standardQNH) * Self.feetPerHPa
        case .unlimited: return .infinity
        }
    }

    /// Short aviation notation, e.g. `GND`, `1500 ft`, `2000 AGL`, `FL65`, `UNL`.
    public var description: String {
        switch reference {
        case .ground: return "GND"
        case .msl: return "\(Int(value.rounded())) ft"
        case .agl: return "\(Int(value.rounded())) AGL"
        case .flightLevel: return String(format: "FL%03d", Int(value.rounded()))
        case .unlimited: return "UNL"
        }
    }
}

/// A vertical band between two limits.
public struct VerticalBand: Codable, Hashable, Sendable {
    public var lower: VerticalLimit
    public var upper: VerticalLimit

    public init(lower: VerticalLimit, upper: VerticalLimit) {
        self.lower = lower
        self.upper = upper
    }

    /// True when `altitudeFt` (AMSL) lies within the band.
    public func contains(altitudeFt: Double, groundElevationFt: Double? = nil, qnh: Double? = nil) -> Bool {
        let lo = lower.altitudeFt(groundElevationFt: groundElevationFt, qnh: qnh)
        let hi = upper.altitudeFt(groundElevationFt: groundElevationFt, qnh: qnh)
        return altitudeFt >= lo && altitudeFt <= hi
    }

    /// Vertical distance in feet from `altitudeFt` to the band: 0 when inside,
    /// positive when below the band (distance to lower limit) or above it (to the upper).
    public func verticalDistanceFt(altitudeFt: Double, groundElevationFt: Double? = nil, qnh: Double? = nil) -> Double {
        let lo = lower.altitudeFt(groundElevationFt: groundElevationFt, qnh: qnh)
        let hi = upper.altitudeFt(groundElevationFt: groundElevationFt, qnh: qnh)
        if altitudeFt < lo { return lo - altitudeFt }
        if altitudeFt > hi { return altitudeFt - hi }
        return 0
    }

    public var description: String { "\(lower) – \(upper)" }
}
