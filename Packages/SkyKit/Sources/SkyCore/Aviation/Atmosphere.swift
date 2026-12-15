import Foundation

/// ICAO Standard Atmosphere helpers (troposphere only, which covers VFR flight).
public enum Atmosphere {
    public static let seaLevelPressureHPa = 1013.25
    public static let seaLevelTemperatureC = 15.0
    /// ISA lapse rate, °C per 1000 ft.
    public static let lapseRatePer1000Ft = 1.98

    /// ISA temperature at a pressure altitude.
    public static func isaTemperatureC(pressureAltitudeFt: Double) -> Double {
        seaLevelTemperatureC - lapseRatePer1000Ft * pressureAltitudeFt / 1000
    }

    /// Deviation of `oatC` from ISA at `pressureAltitudeFt` (ISA+10 → 10).
    public static func isaDeviationC(oatC: Double, pressureAltitudeFt: Double) -> Double {
        oatC - isaTemperatureC(pressureAltitudeFt: pressureAltitudeFt)
    }

    /// Height of a pressure level in the ISA, ft.
    public static func isaAltitudeFt(pressureHPa: Double) -> Double {
        145_366.45 * (1 - pow(pressureHPa / seaLevelPressureHPa, 0.190284))
    }

    /// ISA pressure at a pressure altitude, hPa.
    public static func isaPressureHPa(pressureAltitudeFt: Double) -> Double {
        seaLevelPressureHPa * pow(1 - 6.8755856e-6 * pressureAltitudeFt, 5.2558797)
    }

    /// Pressure altitude of a point at `elevationFt` AMSL when the QNH is `qnhHPa`.
    public static func pressureAltitudeFt(elevationFt: Double, qnhHPa: Double) -> Double {
        elevationFt + isaAltitudeFt(pressureHPa: qnhHPa)
    }

    /// Altitude AMSL (QNH) of a pressure altitude / flight level.
    public static func altitudeFt(pressureAltitudeFt: Double, qnhHPa: Double) -> Double {
        pressureAltitudeFt - isaAltitudeFt(pressureHPa: qnhHPa)
    }

    /// Density altitude (rule-of-thumb 118.8 ft per °C above ISA — within ~1 % of the
    /// exact value for GA conditions).
    public static func densityAltitudeFt(pressureAltitudeFt: Double, oatC: Double) -> Double {
        pressureAltitudeFt + 118.8 * isaDeviationC(oatC: oatC, pressureAltitudeFt: pressureAltitudeFt)
    }

    /// Air density ratio σ = ρ/ρ0.
    public static func densityRatio(pressureAltitudeFt: Double, oatC: Double) -> Double {
        let pRatio = isaPressureHPa(pressureAltitudeFt: pressureAltitudeFt) / seaLevelPressureHPa
        return pRatio / ((oatC + 273.15) / 288.15)
    }

    /// True airspeed from calibrated airspeed (incompressible approximation, fine below ~200 kt).
    public static func trueAirspeedKt(calibratedKt: Double, pressureAltitudeFt: Double, oatC: Double) -> Double {
        calibratedKt / sqrt(densityRatio(pressureAltitudeFt: pressureAltitudeFt, oatC: oatC))
    }

    /// Calibrated airspeed from true airspeed.
    public static func calibratedAirspeedKt(trueKt: Double, pressureAltitudeFt: Double, oatC: Double) -> Double {
        trueKt * sqrt(densityRatio(pressureAltitudeFt: pressureAltitudeFt, oatC: oatC))
    }

    /// Estimated convective cloud base above ground from the temperature/dew-point spread.
    public static func estimatedCloudBaseFtAGL(temperatureC: Double, dewPointC: Double) -> Double {
        max(0, (temperatureC - dewPointC) * 400)
    }
}
