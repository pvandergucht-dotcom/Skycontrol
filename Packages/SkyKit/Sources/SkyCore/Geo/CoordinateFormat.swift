import Foundation

/// Formatting and parsing of coordinates in the notations pilots meet:
/// DMS (charts, AIP), decimal minutes (GPS), ICAO FPL item 15 (`5054N00429E`),
/// NOTAM/AIP compact DMS (`505405N0042904E`) and decimal degrees.
public enum CoordinateFormat {
    public enum Style: String, Codable, CaseIterable, Sendable {
        case degreesMinutesSeconds, degreesDecimalMinutes, decimalDegrees
    }

    public static func format(_ c: Coordinate, style: Style = .degreesMinutesSeconds) -> String {
        switch style {
        case .degreesMinutesSeconds: return "\(dms(c.latitude, lat: true)) \(dms(c.longitude, lat: false))"
        case .degreesDecimalMinutes: return "\(dm(c.latitude, lat: true)) \(dm(c.longitude, lat: false))"
        case .decimalDegrees: return String(format: "%.5f, %.5f", c.latitude, c.longitude)
        }
    }

    /// ICAO flight plan notation with whole minutes: `5054N00429E`.
    public static func icaoMinutes(_ c: Coordinate) -> String {
        let (la, lam) = degMin(c.latitude), (lo, lom) = degMin(c.longitude)
        return String(format: "%02d%02d%@%03d%02d%@", la, lam, c.latitude >= 0 ? "N" : "S", lo, lom, c.longitude >= 0 ? "E" : "W")
    }

    /// Compact DMS: `505405N0042904E`.
    public static func icaoSeconds(_ c: Coordinate) -> String {
        let a = degMinSec(c.latitude), o = degMinSec(c.longitude)
        return String(format: "%02d%02d%02d%@%03d%02d%02d%@", a.0, a.1, a.2, c.latitude >= 0 ? "N" : "S",
                      o.0, o.1, o.2, c.longitude >= 0 ? "E" : "W")
    }

    /// Parses most common notations. Returns nil when the text is not a coordinate.
    public static func parse(_ text: String) -> Coordinate? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let c = parseCompact(s) { return c }
        if let c = parseDecimalPair(s) { return c }
        return parseHemisphereTokens(s)
    }

    // MARK: - Formatting helpers

    private static func dms(_ v: Double, lat: Bool) -> String {
        let (d, m, s) = degMinSec(v)
        let h = lat ? (v >= 0 ? "N" : "S") : (v >= 0 ? "E" : "W")
        return lat ? String(format: "%02d°%02d'%02d\"%@", d, m, s, h) : String(format: "%03d°%02d'%02d\"%@", d, m, s, h)
    }

    private static func dm(_ v: Double, lat: Bool) -> String {
        var d = Int(abs(v))
        var m = ((abs(v) - Double(d)) * 60 * 100).rounded() / 100
        if m >= 60 { m -= 60; d += 1 }
        let h = lat ? (v >= 0 ? "N" : "S") : (v >= 0 ? "E" : "W")
        return lat ? String(format: "%02d°%05.2f'%@", d, m, h) : String(format: "%03d°%05.2f'%@", d, m, h)
    }

    private static func degMin(_ v: Double) -> (Int, Int) {
        var d = Int(abs(v)), m = Int(((abs(v) - Double(d)) * 60).rounded())
        if m == 60 { m = 0; d += 1 }
        return (d, m)
    }

    private static func degMinSec(_ v: Double) -> (Int, Int, Int) {
        let totalSeconds = Int((abs(v) * 3600).rounded())
        return (totalSeconds / 3600, (totalSeconds % 3600) / 60, totalSeconds % 60)
    }

    // MARK: - Parsing helpers

    /// `5054N00429E`, `505405N0042904E`, `5054.08N00429.07E`, with optional spaces/slash between halves.
    private static func parseCompact(_ s: String) -> Coordinate? {
        let cleaned = s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "/", with: "")
        guard let latEnd = cleaned.firstIndex(where: { $0 == "N" || $0 == "S" }) else { return nil }
        let latPart = String(cleaned[..<latEnd])
        let rest = cleaned[cleaned.index(after: latEnd)...]
        guard let lonEnd = rest.firstIndex(where: { $0 == "E" || $0 == "W" }), rest.index(after: lonEnd) == rest.endIndex else { return nil }
        let lonPart = String(rest[..<lonEnd])
        guard let lat = compactValue(latPart, degreeDigits: 2), let lon = compactValue(lonPart, degreeDigits: 3) else { return nil }
        let c = Coordinate(latitude: cleaned[latEnd] == "S" ? -lat : lat, longitude: rest[lonEnd] == "W" ? -lon : lon)
        return c.isValid ? c : nil
    }

    private static func compactValue(_ s: String, degreeDigits: Int) -> Double? {
        let intPart = s.split(separator: ".", maxSplits: 1).first.map(String.init) ?? s
        let frac = s.contains(".") ? Double("0." + (s.split(separator: ".", maxSplits: 1).last ?? "0")) ?? 0 : 0
        guard intPart.allSatisfy(\.isNumber), intPart.count >= degreeDigits else { return nil }
        let digits = Array(intPart)
        let d = Double(String(digits[0..<degreeDigits]))!
        switch digits.count - degreeDigits {
        case 0: return d + frac
        case 2:
            let m = Double(String(digits[degreeDigits..<(degreeDigits + 2)]))! + frac
            return m < 60 ? d + m / 60 : nil
        case 4:
            let m = Double(String(digits[degreeDigits..<(degreeDigits + 2)]))!
            let sec = Double(String(digits[(degreeDigits + 2)...]))! + frac
            return m < 60 && sec < 60 ? d + m / 60 + sec / 3600 : nil
        default: return nil
        }
    }

    /// `50.9014, 4.4844` or `50.9014 4.4844`.
    private static func parseDecimalPair(_ s: String) -> Coordinate? {
        let parts = s.split(whereSeparator: { $0 == "," || $0 == " " || $0 == ";" }).map(String.init)
        guard parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]) else { return nil }
        let c = Coordinate(latitude: a, longitude: b)
        return c.isValid ? c : nil
    }

    /// `N50 54.08 E004 29.07`, `50°54'05"N 4°29'04"E`, `50 54 05 N 004 29 04 E`.
    private static func parseHemisphereTokens(_ s: String) -> Coordinate? {
        var lat: Double?, lon: Double?
        var numbers: [Double] = []
        var pendingHemisphere: Character?
        var current = ""
        func flushNumber() {
            if !current.isEmpty, let v = Double(current) { numbers.append(v) }
            current = ""
        }
        func assign(_ h: Character) {
            guard !numbers.isEmpty, numbers.count <= 3 else { numbers = []; return }
            var v = numbers[0]
            if numbers.count > 1 { v += numbers[1] / 60 }
            if numbers.count > 2 { v += numbers[2] / 3600 }
            if h == "S" || h == "W" { v = -v }
            if h == "N" || h == "S" { lat = v } else { lon = v }
            numbers = []
        }
        for ch in s {
            if ch.isNumber || ch == "." { current.append(ch); continue }
            flushNumber()
            if "NSEW".contains(ch) {
                if numbers.isEmpty { pendingHemisphere = ch } else {
                    if let p = pendingHemisphere { assign(p); pendingHemisphere = ch } else { assign(ch) }
                }
            }
        }
        flushNumber()
        if let p = pendingHemisphere, !numbers.isEmpty { assign(p) }
        guard let la = lat, let lo = lon else { return nil }
        let c = Coordinate(latitude: la, longitude: lo)
        return c.isValid ? c : nil
    }
}
