import Foundation
import SkyCore

/// Item 15 cruising speed (true airspeed): `N0105` knots, `K0190` km/h or
/// `M082` Mach (hundredths).
public enum FPLCruisingSpeed: Codable, Hashable, Sendable, CustomStringConvertible {
    /// Knots TAS — `N` followed by four digits.
    case knots(Int)
    /// Kilometres per hour TAS — `K` followed by four digits.
    case kilometresPerHour(Int)
    /// Mach number in hundredths (82 = Mach 0.82) — `M` followed by three digits.
    case mach(hundredths: Int)

    /// Rounds a TAS in knots: 104.6 → `N0105`.
    public init(knots: Double) { self = .knots(FPLText.roundedInt(knots)) }

    /// Rounds a TAS in km/h: 189.5 → `K0190`.
    public init(kilometresPerHour: Double) { self = .kilometresPerHour(FPLText.roundedInt(kilometresPerHour)) }

    /// Parses `N0105`, `K0190`, `M082`. Lenient about leading zeros (`N105`).
    public init?(text: String) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let first = s.first, s.count >= 2 else { return nil }
        let digits = String(s.dropFirst())
        guard FPLText.allDigits(digits), let v = Int(digits) else { return nil }
        switch first {
        case "N" where digits.count <= 4: self = .knots(v)
        case "K" where digits.count <= 4: self = .kilometresPerHour(v)
        case "M" where digits.count <= 3: self = .mach(hundredths: v)
        default: return nil
        }
    }

    /// ICAO notation, zero padded: `N0105`.
    public var text: String {
        switch self {
        case .knots(let v): return "N" + FPLText.pad(FPLText.clamp(v, 0, 9999), 4)
        case .kilometresPerHour(let v): return "K" + FPLText.pad(FPLText.clamp(v, 0, 9999), 4)
        case .mach(let v): return "M" + FPLText.pad(FPLText.clamp(v, 0, 999), 3)
        }
    }

    /// The speed in knots (km/h converted); nil for Mach numbers.
    public var knotsEquivalent: Double? {
        switch self {
        case .knots(let v): return Double(v)
        case .kilometresPerHour(let v): return UnitConversion.kmhToKt(Double(v))
        case .mach: return nil
        }
    }

    /// The numeric value as stored (knots, km/h or Mach hundredths).
    public var value: Int {
        switch self {
        case .knots(let v), .kilometresPerHour(let v), .mach(let v): return v
        }
    }

    /// True when the value is positive and fits the field width.
    public var isWithinFieldRange: Bool {
        switch self {
        case .knots(let v), .kilometresPerHour(let v): return (1...9999).contains(v)
        case .mach(let v): return (1...999).contains(v)
        }
    }

    /// `105 kt`, `190 km/h`, `M0.82`.
    public var displayText: String {
        switch self {
        case .knots(let v): return "\(v) kt"
        case .kilometresPerHour(let v): return "\(v) km/h"
        case .mach(let v): return "M" + FPLText.number(Double(v) / 100, decimals: 2)
        }
    }

    public var description: String { text }

    /// Splits a combined speed-and-level group as used at the start of item 15
    /// and after the oblique stroke of a route change point: `N0105VFR`,
    /// `N0105A035`, `K0190F065`, `M082F350`.
    public static func parseSpeedAndLevel(_ text: String) -> (speed: FPLCruisingSpeed, level: FPLCruisingLevel)? {
        let s = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
        guard let first = s.first, "NKM".contains(first) else { return nil }
        var i = 1
        while i < s.count, FPLText.isDigit(s[i]) { i += 1 }
        guard i > 1, i < s.count,
              let speed = FPLCruisingSpeed(text: String(s[0..<i])),
              let level = FPLCruisingLevel(text: String(s[i...])) else { return nil }
        return (speed, level)
    }
}

/// Item 15 cruising level: `VFR`, `A025` (altitude in hundreds of feet),
/// `F065` (flight level), `S1130` (standard metric level, tens of metres) or
/// `M0840` (altitude in tens of metres).
public enum FPLCruisingLevel: Codable, Hashable, Sendable, CustomStringConvertible {
    /// No specific cruising level planned (VFR flights only).
    case vfr
    /// Altitude in hundreds of feet: `A025` = 2500 ft (QNH).
    case altitude(hundredsOfFeet: Int)
    /// Flight level: `F065`.
    case flightLevel(Int)
    /// Standard metric level in tens of metres: `S1130` = 11 300 m.
    case standardMetricLevel(tensOfMetres: Int)
    /// Altitude in tens of metres: `M0840` = 8 400 m.
    case metricAltitude(tensOfMetres: Int)

    /// The level for a planned altitude: an `A` altitude at or below the
    /// transition altitude (4500 ft in Belgium), otherwise the flight level with
    /// the same number of hundreds of feet. The FL conversion assumes standard
    /// pressure; pick the actual VFR flight level with the semicircular rule.
    public init(altitudeFt: Double, transitionAltitudeFt: Double = 4500) {
        let hundreds = FPLText.clamp(FPLText.roundedInt(altitudeFt / 100), 0, 999)
        if altitudeFt.isFinite, altitudeFt > transitionAltitudeFt {
            self = .flightLevel(hundreds)
        } else {
            self = .altitude(hundredsOfFeet: hundreds)
        }
    }

    /// Parses `VFR`, `A025`, `F065`, `S1130`, `M0840` (lenient about leading zeros).
    public init?(text: String) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s == "VFR" { self = .vfr; return }
        guard let first = s.first, s.count >= 2 else { return nil }
        let digits = String(s.dropFirst())
        guard FPLText.allDigits(digits), let v = Int(digits) else { return nil }
        switch first {
        case "A" where digits.count <= 3: self = .altitude(hundredsOfFeet: v)
        case "F" where digits.count <= 3: self = .flightLevel(v)
        case "S" where digits.count <= 4: self = .standardMetricLevel(tensOfMetres: v)
        case "M" where digits.count <= 4: self = .metricAltitude(tensOfMetres: v)
        default: return nil
        }
    }

    /// ICAO notation, zero padded: `VFR`, `A025`, `F065`, `S1130`, `M0840`.
    public var text: String {
        switch self {
        case .vfr: return "VFR"
        case .altitude(let v): return "A" + FPLText.pad(FPLText.clamp(v, 0, 999), 3)
        case .flightLevel(let v): return "F" + FPLText.pad(FPLText.clamp(v, 0, 999), 3)
        case .standardMetricLevel(let v): return "S" + FPLText.pad(FPLText.clamp(v, 0, 9999), 4)
        case .metricAltitude(let v): return "M" + FPLText.pad(FPLText.clamp(v, 0, 9999), 4)
        }
    }

    public var isVFR: Bool { self == .vfr }

    /// Approximate altitude in feet (flight levels at standard pressure); nil for `VFR`.
    public var approximateAltitudeFt: Double? {
        switch self {
        case .vfr: return nil
        case .altitude(let v), .flightLevel(let v): return Double(v) * 100
        case .standardMetricLevel(let v), .metricAltitude(let v): return UnitConversion.metersToFeet(Double(v) * 10)
        }
    }

    /// True when the value is positive and fits the field width.
    public var isWithinFieldRange: Bool {
        switch self {
        case .vfr: return true
        case .altitude(let v), .flightLevel(let v): return (1...999).contains(v)
        case .standardMetricLevel(let v), .metricAltitude(let v): return (1...9999).contains(v)
        }
    }

    /// `VFR`, `2500 ft`, `FL065`, `11300 m (S1130)`, `8400 m`.
    public var displayText: String {
        switch self {
        case .vfr: return "VFR"
        case .altitude(let v): return "\(FPLText.clamp(v, -99_999, 99_999) * 100) ft"
        case .flightLevel(let v): return "FL" + FPLText.pad(v, 3)
        case .standardMetricLevel(let v): return "\(FPLText.clamp(v, -99_999, 99_999) * 10) m (\(text))"
        case .metricAltitude(let v): return "\(FPLText.clamp(v, -99_999, 99_999) * 10) m"
        }
    }

    public var description: String { text }
}
