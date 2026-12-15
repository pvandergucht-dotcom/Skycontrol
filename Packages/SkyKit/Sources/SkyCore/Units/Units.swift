import Foundation

/// Canonical internal units used throughout SkyKit:
/// distance NM · altitude ft · speed kt · vertical speed ft/min · runway length m ·
/// pressure hPa · temperature °C · fuel volume litres · mass kg (unless an aircraft
/// W&B profile declares otherwise) · angles degrees.
public enum UnitConversion {
    public static let metersPerFoot = 0.3048
    public static let metersPerNM = 1852.0
    public static let metersPerStatuteMile = 1609.344
    public static let litersPerUSGallon = 3.785411784
    public static let litersPerImperialGallon = 4.54609
    public static let kgPerPound = 0.45359237
    public static let hPaPerInHg = 33.8638866667
    public static let metersPerInch = 0.0254

    public static func feetToMeters(_ ft: Double) -> Double { ft * metersPerFoot }
    public static func metersToFeet(_ m: Double) -> Double { m / metersPerFoot }
    public static func nmToKm(_ nm: Double) -> Double { nm * metersPerNM / 1000 }
    public static func kmToNM(_ km: Double) -> Double { km * 1000 / metersPerNM }
    public static func nmToStatuteMiles(_ nm: Double) -> Double { nm * metersPerNM / metersPerStatuteMile }
    public static func ktToKmh(_ kt: Double) -> Double { kt * metersPerNM / 1000 }
    public static func kmhToKt(_ kmh: Double) -> Double { kmh * 1000 / metersPerNM }
    public static func ktToMph(_ kt: Double) -> Double { kt * metersPerNM / metersPerStatuteMile }
    public static func ktToMps(_ kt: Double) -> Double { kt * metersPerNM / 3600 }
    public static func mpsToKt(_ mps: Double) -> Double { mps * 3600 / metersPerNM }
    public static func fpmToMps(_ fpm: Double) -> Double { fpm * metersPerFoot / 60 }
    public static func mpsToFpm(_ mps: Double) -> Double { mps / metersPerFoot * 60 }
    public static func litersToUSGallons(_ l: Double) -> Double { l / litersPerUSGallon }
    public static func usGallonsToLiters(_ g: Double) -> Double { g * litersPerUSGallon }
    public static func kgToPounds(_ kg: Double) -> Double { kg / kgPerPound }
    public static func poundsToKg(_ lb: Double) -> Double { lb * kgPerPound }
    public static func hPaToInHg(_ hPa: Double) -> Double { hPa / hPaPerInHg }
    public static func inHgToHPa(_ inHg: Double) -> Double { inHg * hPaPerInHg }
    public static func celsiusToFahrenheit(_ c: Double) -> Double { c * 9 / 5 + 32 }
    public static func fahrenheitToCelsius(_ f: Double) -> Double { (f - 32) * 5 / 9 }
}

public enum DistanceUnit: String, Codable, CaseIterable, Sendable { case nauticalMiles, kilometers, statuteMiles
    public var symbol: String { switch self { case .nauticalMiles: "NM"; case .kilometers: "km"; case .statuteMiles: "SM" } }
    public func fromNM(_ nm: Double) -> Double {
        switch self { case .nauticalMiles: nm; case .kilometers: UnitConversion.nmToKm(nm); case .statuteMiles: UnitConversion.nmToStatuteMiles(nm) }
    }
    public func toNM(_ v: Double) -> Double {
        switch self { case .nauticalMiles: v; case .kilometers: UnitConversion.kmToNM(v); case .statuteMiles: v * UnitConversion.metersPerStatuteMile / UnitConversion.metersPerNM }
    }
}

public enum SpeedUnit: String, Codable, CaseIterable, Sendable { case knots, kilometersPerHour, milesPerHour
    public var symbol: String { switch self { case .knots: "kt"; case .kilometersPerHour: "km/h"; case .milesPerHour: "mph" } }
    public func fromKnots(_ kt: Double) -> Double {
        switch self { case .knots: kt; case .kilometersPerHour: UnitConversion.ktToKmh(kt); case .milesPerHour: UnitConversion.ktToMph(kt) }
    }
    public func toKnots(_ v: Double) -> Double {
        switch self { case .knots: v; case .kilometersPerHour: UnitConversion.kmhToKt(v); case .milesPerHour: v * UnitConversion.metersPerStatuteMile / UnitConversion.metersPerNM }
    }
}

public enum AltitudeUnit: String, Codable, CaseIterable, Sendable { case feet, meters
    public var symbol: String { self == .feet ? "ft" : "m" }
    public func fromFeet(_ ft: Double) -> Double { self == .feet ? ft : UnitConversion.feetToMeters(ft) }
    public func toFeet(_ v: Double) -> Double { self == .feet ? v : UnitConversion.metersToFeet(v) }
}

public enum VerticalSpeedUnit: String, Codable, CaseIterable, Sendable { case feetPerMinute, metersPerSecond
    public var symbol: String { self == .feetPerMinute ? "ft/min" : "m/s" }
    public func fromFPM(_ fpm: Double) -> Double { self == .feetPerMinute ? fpm : UnitConversion.fpmToMps(fpm) }
}

public enum FuelUnit: String, Codable, CaseIterable, Sendable { case liters, usGallons, imperialGallons, kilograms, pounds
    public var symbol: String {
        switch self { case .liters: "L"; case .usGallons: "USG"; case .imperialGallons: "IG"; case .kilograms: "kg"; case .pounds: "lb" }
    }
    /// Converts litres to this unit. Mass units need the fuel density (kg/L).
    public func fromLiters(_ l: Double, densityKgPerL: Double = FuelType.avgas100LL.defaultDensityKgPerL) -> Double {
        switch self {
        case .liters: l
        case .usGallons: l / UnitConversion.litersPerUSGallon
        case .imperialGallons: l / UnitConversion.litersPerImperialGallon
        case .kilograms: l * densityKgPerL
        case .pounds: UnitConversion.kgToPounds(l * densityKgPerL)
        }
    }
    public func toLiters(_ v: Double, densityKgPerL: Double = FuelType.avgas100LL.defaultDensityKgPerL) -> Double {
        switch self {
        case .liters: v
        case .usGallons: v * UnitConversion.litersPerUSGallon
        case .imperialGallons: v * UnitConversion.litersPerImperialGallon
        case .kilograms: v / densityKgPerL
        case .pounds: UnitConversion.poundsToKg(v) / densityKgPerL
        }
    }
}

public enum MassUnit: String, Codable, CaseIterable, Sendable { case kilograms, pounds
    public var symbol: String { self == .kilograms ? "kg" : "lb" }
    public func fromKg(_ kg: Double) -> Double { self == .kilograms ? kg : UnitConversion.kgToPounds(kg) }
    public func toKg(_ v: Double) -> Double { self == .kilograms ? v : UnitConversion.poundsToKg(v) }
}

public enum PressureUnit: String, Codable, CaseIterable, Sendable { case hectopascals, inchesOfMercury
    public var symbol: String { self == .hectopascals ? "hPa" : "inHg" }
    public func fromHPa(_ hPa: Double) -> Double { self == .hectopascals ? hPa : UnitConversion.hPaToInHg(hPa) }
}

public enum TemperatureUnit: String, Codable, CaseIterable, Sendable { case celsius, fahrenheit
    public var symbol: String { self == .celsius ? "°C" : "°F" }
    public func fromCelsius(_ c: Double) -> Double { self == .celsius ? c : UnitConversion.celsiusToFahrenheit(c) }
}

/// How the pilot wants values shown. Defaults follow Belgian/European VFR practice.
public struct UnitPreferences: Codable, Hashable, Sendable {
    public var distance: DistanceUnit = .nauticalMiles
    public var speed: SpeedUnit = .knots
    public var altitude: AltitudeUnit = .feet
    public var verticalSpeed: VerticalSpeedUnit = .feetPerMinute
    public var fuel: FuelUnit = .liters
    public var mass: MassUnit = .kilograms
    public var pressure: PressureUnit = .hectopascals
    public var temperature: TemperatureUnit = .celsius
    /// Runway lengths are shown in metres (European AIP convention) unless false.
    public var runwayInMeters: Bool = true
    /// Wind speeds are always knots in aviation; this toggles km/h for ULM pilots.
    public var windInKnots: Bool = true

    public init() {}

    public static let europeanVFR = UnitPreferences()
}

/// Lightweight value formatting shared by the app and the briefing exporters.
/// Uses POSIX formatting (no locale grouping) so output is stable in tests.
public struct UnitFormatter: Sendable {
    public var preferences: UnitPreferences
    public init(_ preferences: UnitPreferences = .init()) { self.preferences = preferences }

    public func distance(nm: Double, decimals: Int? = nil) -> String {
        let v = preferences.distance.fromNM(nm)
        let d = decimals ?? (v < 10 ? 1 : 0)
        return "\(fixed(v, d)) \(preferences.distance.symbol)"
    }
    public func speed(kt: Double) -> String { "\(fixed(preferences.speed.fromKnots(kt), 0)) \(preferences.speed.symbol)" }
    public func altitude(ft: Double) -> String { "\(fixed(preferences.altitude.fromFeet(ft), 0)) \(preferences.altitude.symbol)" }
    public func verticalSpeed(fpm: Double) -> String {
        let v = preferences.verticalSpeed.fromFPM(fpm)
        return "\(fixed(v, preferences.verticalSpeed == .feetPerMinute ? 0 : 1)) \(preferences.verticalSpeed.symbol)"
    }
    public func fuel(liters: Double, densityKgPerL: Double = FuelType.avgas100LL.defaultDensityKgPerL) -> String {
        let v = preferences.fuel.fromLiters(liters, densityKgPerL: densityKgPerL)
        return "\(fixed(v, v < 100 ? 1 : 0)) \(preferences.fuel.symbol)"
    }
    public func mass(kg: Double) -> String { "\(fixed(preferences.mass.fromKg(kg), 0)) \(preferences.mass.symbol)" }
    public func pressure(hPa: Double) -> String {
        preferences.pressure == .hectopascals ? "\(fixed(hPa, 0)) hPa" : "\(fixed(UnitConversion.hPaToInHg(hPa), 2)) inHg"
    }
    public func temperature(celsius: Double) -> String { "\(fixed(preferences.temperature.fromCelsius(celsius), 0))\(preferences.temperature.symbol)" }
    public func runwayLength(meters: Double) -> String {
        preferences.runwayInMeters ? "\(fixed(meters, 0)) m" : "\(fixed(UnitConversion.metersToFeet(meters), 0)) ft"
    }
    /// Three-digit heading/track, e.g. `045°`.
    public func heading(_ degrees: Double) -> String {
        var d = Int(Geodesy.normalize(degrees).rounded())
        if d == 0 { d = 360 }
        return String(format: "%03d°", d)
    }
    /// `1:05` style duration (hours:minutes) from seconds.
    public func duration(seconds: TimeInterval) -> String {
        let total = Int((seconds / 60).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func fixed(_ v: Double, _ decimals: Int) -> String {
        String(format: "%.\(max(0, decimals))f", v)
    }
}
