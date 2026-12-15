import Foundation
import SkyCore

/// A value split into its number and its unit, for instrument cells that render the
/// two with different fonts ("124" + "kt").
nonisolated struct ValueWithUnit: Hashable, Sendable {
    var value: String
    var unit: String

    /// Placeholder shown when a value is unknown.
    static let placeholder = ValueWithUnit(value: "—", unit: "")

    /// "124 kt".
    var combined: String { unit.isEmpty ? value : "\(value) \(unit)" }
}

/// Presentation formatting for the whole app, built on SkyCore's `UnitFormatter` so the
/// briefing exporters and the UI agree on every number.
///
/// Obtain the one matching the pilot's preferences from `SettingsController.formatter`.
/// All functions are pure, so the formatter is a cheap value that can be created per view.
nonisolated struct DisplayFormatter: Sendable {
    /// Unit preferences used for every conversion.
    var units: UnitPreferences
    /// Altitudes above this are presented as flight levels. Belgium/Brussels FIR: 4500 ft.
    var transitionAltitudeFt: Double

    /// Shown for unknown values.
    static let placeholder = "—"

    init(units: UnitPreferences = UnitPreferences(), transitionAltitudeFt: Double = 4500) {
        self.units = units
        self.transitionAltitudeFt = transitionAltitudeFt
    }

    private var core: UnitFormatter { UnitFormatter(units) }

    // MARK: Distances, altitudes, speeds

    /// "12.4 NM" (unit per preferences). `nil` → "—".
    func distance(nm: Double?, decimals: Int? = nil) -> String {
        guard let nm, nm.isFinite else { return Self.placeholder }
        return core.distance(nm: nm, decimals: decimals)
    }

    /// "2500 ft" (unit per preferences). `nil` → "—".
    func altitude(ft: Double?) -> String {
        guard let ft, ft.isFinite else { return Self.placeholder }
        return core.altitude(ft: ft)
    }

    /// Flight level number (e.g. 55 for FL055) for an altitude, using `qnh` (hPa) to
    /// convert altitude to pressure altitude (standard atmosphere when nil).
    func flightLevel(forAltitudeFt ft: Double, qnh: Double? = nil) -> Int {
        let pressureAltitude = ft - ((qnh ?? VerticalLimit.standardQNH) - VerticalLimit.standardQNH) * VerticalLimit.feetPerHPa
        return Int((pressureAltitude / 100).rounded())
    }

    /// Altitude below or at the transition altitude ("3500 ft"), flight level above it
    /// ("FL055"), following Belgian practice (TA 4500 ft).
    func altitudeOrFlightLevel(ft: Double?, qnh: Double? = nil) -> String {
        guard let ft, ft.isFinite else { return Self.placeholder }
        if ft > transitionAltitudeFt {
            return String(format: "FL%03d", max(0, flightLevel(forAltitudeFt: ft, qnh: qnh)))
        }
        return core.altitude(ft: ft)
    }

    /// An airspace/NOTAM vertical limit in the pilot's altitude unit: "GND", "1500 ft",
    /// "2000 ft AGL", "FL065", "UNL".
    func verticalLimit(_ limit: VerticalLimit) -> String {
        switch limit.reference {
        case .ground: return "GND"
        case .msl: return core.altitude(ft: limit.value)
        case .agl: return "\(core.altitude(ft: limit.value)) AGL"
        case .flightLevel: return String(format: "FL%03d", Int(limit.value.rounded()))
        case .unlimited: return "UNL"
        }
    }

    /// "1500 ft – FL065".
    func verticalBand(lower: VerticalLimit, upper: VerticalLimit) -> String {
        "\(verticalLimit(lower)) – \(verticalLimit(upper))"
    }

    /// "105 kt" (unit per preferences).
    func speed(kt: Double?) -> String {
        guard let kt, kt.isFinite else { return Self.placeholder }
        return core.speed(kt: kt)
    }

    /// Signed vertical speed: "+500 ft/min", "-300 ft/min", "0 ft/min".
    func verticalSpeed(fpm: Double?) -> String {
        guard let fpm, fpm.isFinite else { return Self.placeholder }
        let text = core.verticalSpeed(fpm: fpm)
        return fpm > 0.5 && !text.hasPrefix("-") ? "+\(text)" : text
    }

    /// Three-digit heading: "045°". Append "M"/"T" yourself where it matters.
    func heading(_ degrees: Double?) -> String {
        guard let degrees, degrees.isFinite else { return Self.placeholder }
        return core.heading(degrees)
    }

    /// "1:05" (hours:minutes).
    func duration(seconds: TimeInterval?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return Self.placeholder }
        return core.duration(seconds: seconds)
    }

    /// "45 L" (unit per preferences; mass units use `densityKgPerL`).
    func fuel(liters: Double?, densityKgPerL: Double = FuelType.avgas100LL.defaultDensityKgPerL) -> String {
        guard let liters, liters.isFinite else { return Self.placeholder }
        return core.fuel(liters: liters, densityKgPerL: densityKgPerL)
    }

    /// "980 kg".
    func mass(kg: Double?) -> String {
        guard let kg, kg.isFinite else { return Self.placeholder }
        return core.mass(kg: kg)
    }

    /// "1013 hPa" / "29.92 inHg".
    func pressure(hPa: Double?) -> String {
        guard let hPa, hPa.isFinite else { return Self.placeholder }
        return core.pressure(hPa: hPa)
    }

    /// "15°C".
    func temperature(celsius: Double?) -> String {
        guard let celsius, celsius.isFinite else { return Self.placeholder }
        return core.temperature(celsius: celsius)
    }

    /// "850 m" / "2789 ft" per the runway-length preference.
    func runwayLength(meters: Double?) -> String {
        guard let meters, meters.isFinite else { return Self.placeholder }
        return core.runwayLength(meters: meters)
    }

    // MARK: Split values for instruments

    /// Distance split into value and unit.
    func distanceParts(nm: Double?) -> ValueWithUnit {
        guard let nm, nm.isFinite else { return .placeholder }
        let v = units.distance.fromNM(nm)
        return ValueWithUnit(value: String(format: "%.\(v < 10 ? 1 : 0)f", v), unit: units.distance.symbol)
    }

    /// Altitude split into value and unit; above the transition altitude the value is
    /// the flight level ("FL055") and the unit is empty.
    func altitudeParts(ft: Double?, qnh: Double? = nil) -> ValueWithUnit {
        guard let ft, ft.isFinite else { return .placeholder }
        if ft > transitionAltitudeFt {
            return ValueWithUnit(value: String(format: "FL%03d", max(0, flightLevel(forAltitudeFt: ft, qnh: qnh))), unit: "")
        }
        return ValueWithUnit(value: String(format: "%.0f", units.altitude.fromFeet(ft)), unit: units.altitude.symbol)
    }

    /// Speed split into value and unit.
    func speedParts(kt: Double?) -> ValueWithUnit {
        guard let kt, kt.isFinite else { return .placeholder }
        return ValueWithUnit(value: String(format: "%.0f", units.speed.fromKnots(kt)), unit: units.speed.symbol)
    }

    /// Vertical speed split into signed value and unit.
    func verticalSpeedParts(fpm: Double?) -> ValueWithUnit {
        guard let fpm, fpm.isFinite else { return .placeholder }
        let v = units.verticalSpeed.fromFPM(fpm)
        let decimals = units.verticalSpeed == .feetPerMinute ? 0 : 1
        let rounded = units.verticalSpeed == .feetPerMinute ? (v / 10).rounded() * 10 : v
        var text = String(format: "%.\(decimals)f", rounded)
        if rounded > 0 { text = "+" + text }
        if text == "-0" || text == "-0.0" { text = String(text.dropFirst()) }
        return ValueWithUnit(value: text, unit: units.verticalSpeed.symbol)
    }

    /// Heading split into "045" and "°".
    func headingParts(_ degrees: Double?) -> ValueWithUnit {
        guard let degrees, degrees.isFinite else { return .placeholder }
        var d = Int(Geodesy.normalize(degrees).rounded())
        if d == 0 || d == 360 { d = 360 }
        return ValueWithUnit(value: String(format: "%03d", d), unit: "°")
    }

    /// Duration split into "1:05" and "h" (or "12" and "min" when under an hour).
    func durationParts(seconds: TimeInterval?) -> ValueWithUnit {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return .placeholder }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return ValueWithUnit(value: "\(minutes)", unit: "min") }
        return ValueWithUnit(value: String(format: "%d:%02d", minutes / 60, minutes % 60), unit: "h")
    }

    /// Fuel split into value and unit.
    func fuelParts(liters: Double?, densityKgPerL: Double = FuelType.avgas100LL.defaultDensityKgPerL) -> ValueWithUnit {
        guard let liters, liters.isFinite else { return .placeholder }
        let v = units.fuel.fromLiters(liters, densityKgPerL: densityKgPerL)
        return ValueWithUnit(value: String(format: "%.\(v < 100 ? 1 : 0)f", v), unit: units.fuel.symbol)
    }

    // MARK: Times

    /// UTC clock time in aviation notation: "14:05Z".
    func utcTime(_ date: Date?) -> String {
        guard let date else { return Self.placeholder }
        return Self.utcTimeString(date)
    }

    /// UTC date and time: "15 DEC 14:05Z".
    func utcDateTime(_ date: Date?) -> String {
        guard let date else { return Self.placeholder }
        let c = Self.utcCalendar.dateComponents([.day, .month], from: date)
        let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        let month = months[max(0, min(11, (c.month ?? 1) - 1))]
        return String(format: "%02d %@ %@", c.day ?? 1, month, Self.utcTimeString(date))
    }

    /// Local clock time in the user's locale ("15:05" / "3:05 PM").
    func localTime(_ date: Date?) -> String {
        guard let date else { return Self.placeholder }
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// Relative time: "now", "in 5 min", "5 min ago", "in 1 h 05 min".
    func relative(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return Self.placeholder }
        let delta = date.timeIntervalSince(now)
        let minutes = Int((abs(delta) / 60).rounded())
        if minutes == 0 { return String(localized: "now") }
        let amount: String
        if minutes < 60 {
            amount = String(localized: "\(minutes) min")
        } else {
            let h = minutes / 60, m = minutes % 60
            amount = m == 0 ? String(localized: "\(h) h") : String(localized: "\(h) h \(String(format: "%02d", m)) min")
        }
        return delta > 0 ? String(localized: "in \(amount)") : String(localized: "\(amount) ago")
    }

    // MARK: Statics

    /// Gregorian calendar fixed to UTC.
    static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }()

    /// "HH:mm'Z'" without a DateFormatter (thread-safe, locale-independent).
    static func utcTimeString(_ date: Date) -> String {
        let c = utcCalendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02dZ", c.hour ?? 0, c.minute ?? 0)
    }
}

// MARK: - Convenience on SkyCore types

extension Frequency {
    /// "118.705 Antwerpen Tower" / "118.705 TWR".
    nonisolated var displayText: String {
        "\(formatted) \(name ?? type.rawValue)"
    }
}

extension AirspaceActivation.Kind {
    /// Human-readable activation kind.
    nonisolated var displayName: String {
        switch self {
        case .permanent: return String(localized: "H24")
        case .scheduled: return String(localized: "Published hours")
        case .notam: return String(localized: "Activated by NOTAM")
        case .aup: return String(localized: "Activated by AUP/UUP")
        case .militaryHours: return String(localized: "Military hours (MIL ON/OFF)")
        case .unknown: return String(localized: "Check activation")
        }
    }
}
