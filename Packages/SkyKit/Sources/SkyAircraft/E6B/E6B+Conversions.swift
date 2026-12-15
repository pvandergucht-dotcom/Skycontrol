import Foundation
import SkyCore

extension E6B {
    /// Unit conversions of the E6B "slide rule" side. Every case passes through to SkyCore
    /// `UnitConversion`, so the whole app converts with the same constants.
    public enum Conversion: String, Codable, CaseIterable, Sendable, Identifiable {
        case nauticalMilesToKilometres, kilometresToNauticalMiles
        case nauticalMilesToStatuteMiles, statuteMilesToNauticalMiles
        case knotsToKilometresPerHour, kilometresPerHourToKnots
        case knotsToMilesPerHour, milesPerHourToKnots
        case knotsToMetresPerSecond, metresPerSecondToKnots
        case feetToMetres, metresToFeet
        case feetPerMinuteToMetresPerSecond, metresPerSecondToFeetPerMinute
        case litresToUSGallons, usGallonsToLitres
        case litresToImperialGallons, imperialGallonsToLitres
        case kilogramsToPounds, poundsToKilograms
        case hectopascalsToInchesOfMercury, inchesOfMercuryToHectopascals
        case celsiusToFahrenheit, fahrenheitToCelsius

        public var id: String { rawValue }

        /// Applies the conversion.
        public func apply(_ value: Double) -> Double {
            typealias U = UnitConversion
            switch self {
            case .nauticalMilesToKilometres: return U.nmToKm(value)
            case .kilometresToNauticalMiles: return U.kmToNM(value)
            case .nauticalMilesToStatuteMiles: return U.nmToStatuteMiles(value)
            case .statuteMilesToNauticalMiles: return value * U.metersPerStatuteMile / U.metersPerNM
            case .knotsToKilometresPerHour: return U.ktToKmh(value)
            case .kilometresPerHourToKnots: return U.kmhToKt(value)
            case .knotsToMilesPerHour: return U.ktToMph(value)
            case .milesPerHourToKnots: return value * U.metersPerStatuteMile / U.metersPerNM
            case .knotsToMetresPerSecond: return U.ktToMps(value)
            case .metresPerSecondToKnots: return U.mpsToKt(value)
            case .feetToMetres: return U.feetToMeters(value)
            case .metresToFeet: return U.metersToFeet(value)
            case .feetPerMinuteToMetresPerSecond: return U.fpmToMps(value)
            case .metresPerSecondToFeetPerMinute: return U.mpsToFpm(value)
            case .litresToUSGallons: return U.litersToUSGallons(value)
            case .usGallonsToLitres: return U.usGallonsToLiters(value)
            case .litresToImperialGallons: return value / U.litersPerImperialGallon
            case .imperialGallonsToLitres: return value * U.litersPerImperialGallon
            case .kilogramsToPounds: return U.kgToPounds(value)
            case .poundsToKilograms: return U.poundsToKg(value)
            case .hectopascalsToInchesOfMercury: return U.hPaToInHg(value)
            case .inchesOfMercuryToHectopascals: return U.inHgToHPa(value)
            case .celsiusToFahrenheit: return U.celsiusToFahrenheit(value)
            case .fahrenheitToCelsius: return U.fahrenheitToCelsius(value)
            }
        }

        /// The conversion in the other direction.
        public var inverse: Conversion {
            switch self {
            case .nauticalMilesToKilometres: .kilometresToNauticalMiles
            case .kilometresToNauticalMiles: .nauticalMilesToKilometres
            case .nauticalMilesToStatuteMiles: .statuteMilesToNauticalMiles
            case .statuteMilesToNauticalMiles: .nauticalMilesToStatuteMiles
            case .knotsToKilometresPerHour: .kilometresPerHourToKnots
            case .kilometresPerHourToKnots: .knotsToKilometresPerHour
            case .knotsToMilesPerHour: .milesPerHourToKnots
            case .milesPerHourToKnots: .knotsToMilesPerHour
            case .knotsToMetresPerSecond: .metresPerSecondToKnots
            case .metresPerSecondToKnots: .knotsToMetresPerSecond
            case .feetToMetres: .metresToFeet
            case .metresToFeet: .feetToMetres
            case .feetPerMinuteToMetresPerSecond: .metresPerSecondToFeetPerMinute
            case .metresPerSecondToFeetPerMinute: .feetPerMinuteToMetresPerSecond
            case .litresToUSGallons: .usGallonsToLitres
            case .usGallonsToLitres: .litresToUSGallons
            case .litresToImperialGallons: .imperialGallonsToLitres
            case .imperialGallonsToLitres: .litresToImperialGallons
            case .kilogramsToPounds: .poundsToKilograms
            case .poundsToKilograms: .kilogramsToPounds
            case .hectopascalsToInchesOfMercury: .inchesOfMercuryToHectopascals
            case .inchesOfMercuryToHectopascals: .hectopascalsToInchesOfMercury
            case .celsiusToFahrenheit: .fahrenheitToCelsius
            case .fahrenheitToCelsius: .celsiusToFahrenheit
            }
        }

        /// Unit symbols (from, to).
        public var symbols: (from: String, to: String) {
            switch self {
            case .nauticalMilesToKilometres: ("NM", "km")
            case .kilometresToNauticalMiles: ("km", "NM")
            case .nauticalMilesToStatuteMiles: ("NM", "SM")
            case .statuteMilesToNauticalMiles: ("SM", "NM")
            case .knotsToKilometresPerHour: ("kt", "km/h")
            case .kilometresPerHourToKnots: ("km/h", "kt")
            case .knotsToMilesPerHour: ("kt", "mph")
            case .milesPerHourToKnots: ("mph", "kt")
            case .knotsToMetresPerSecond: ("kt", "m/s")
            case .metresPerSecondToKnots: ("m/s", "kt")
            case .feetToMetres: ("ft", "m")
            case .metresToFeet: ("m", "ft")
            case .feetPerMinuteToMetresPerSecond: ("ft/min", "m/s")
            case .metresPerSecondToFeetPerMinute: ("m/s", "ft/min")
            case .litresToUSGallons: ("L", "USG")
            case .usGallonsToLitres: ("USG", "L")
            case .litresToImperialGallons: ("L", "IG")
            case .imperialGallonsToLitres: ("IG", "L")
            case .kilogramsToPounds: ("kg", "lb")
            case .poundsToKilograms: ("lb", "kg")
            case .hectopascalsToInchesOfMercury: ("hPa", "inHg")
            case .inchesOfMercuryToHectopascals: ("inHg", "hPa")
            case .celsiusToFahrenheit: ("°C", "°F")
            case .fahrenheitToCelsius: ("°F", "°C")
            }
        }

        /// "NM → km".
        public var title: String { "\(symbols.from) → \(symbols.to)" }
    }

    /// Converts `value` with `conversion` (passthrough to SkyCore `UnitConversion`).
    public static func convert(_ value: Double, _ conversion: Conversion) -> Double { conversion.apply(value) }
}
