import Foundation
import SkyCore

/// A significant point in item 15 (and in EET/, DLE/): a coded designator,
/// a latitude/longitude or a bearing and distance from a designator.
public enum FPLSignificantPoint: Codable, Hashable, Sendable, CustomStringConvertible {
    /// Coded designator of 2–5 letters: navaid (`KOK`), named point (`ABUSO`) or
    /// aerodrome location indicator.
    case designator(String)
    /// Latitude/longitude, kept with its original text (`5054N00429E` or `50N004E`).
    case coordinate(Coordinate, text: String)
    /// Bearing (degrees magnetic) and distance (NM) from a designator: `KOK180040`.
    case bearingDistance(point: String, magneticBearing: Int, distanceNM: Int)

    /// ICAO notation with degrees and minutes for a coordinate: `5054N00429E`.
    public init(coordinate: Coordinate) {
        self = .coordinate(coordinate, text: CoordinateFormat.icaoMinutes(coordinate))
    }

    /// Parses a significant point token. Returns nil for anything else (DCT,
    /// airways, speed/level groups, malformed coordinates).
    public init?(text: String) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let c = Self.parseCoordinate(s) {
            self = .coordinate(c, text: s)
            return
        }
        if s.count >= 8, s.count <= 11 {
            let tail = s.suffix(6), head = s.dropLast(6)
            if FPLText.allDigits(tail), FPLText.allLetters(head), (2...5).contains(head.count),
               let b = Int(tail.prefix(3)), let d = Int(tail.suffix(3)) {
                self = .bearingDistance(point: String(head), magneticBearing: b, distanceNM: d)
                return
            }
        }
        guard Self.isValidDesignator(s) else { return nil }
        self = .designator(s)
    }

    /// 2–5 letters.
    public static func isValidDesignator(_ s: String) -> Bool {
        (2...5).contains(s.count) && FPLText.allLetters(s)
    }

    /// Parses the two item 15 coordinate forms: `50N004E` (whole degrees, 7
    /// characters) and `5054N00429E` (degrees and minutes, 11 characters).
    public static func parseCoordinate(_ s: String) -> Coordinate? {
        let c = Array(s)
        let latDegDigits: Int, lonStart: Int, minutes: Bool
        switch c.count {
        case 7: latDegDigits = 2; lonStart = 3; minutes = false
        case 11: latDegDigits = 4; lonStart = 5; minutes = true
        default: return nil
        }
        let ns = c[latDegDigits], ew = c[c.count - 1]
        guard ns == "N" || ns == "S", ew == "E" || ew == "W" else { return nil }
        let latDigits = String(c[0..<latDegDigits]), lonDigits = String(c[lonStart..<(c.count - 1)])
        guard FPLText.allDigits(latDigits), FPLText.allDigits(lonDigits) else { return nil }
        guard let latDeg = Int(latDigits.prefix(2)), let lonDeg = Int(lonDigits.prefix(3)) else { return nil }
        var lat = Double(latDeg), lon = Double(lonDeg)
        if minutes {
            guard let latMin = Int(latDigits.suffix(2)), let lonMin = Int(lonDigits.suffix(2)), latMin < 60, lonMin < 60 else { return nil }
            lat += Double(latMin) / 60
            lon += Double(lonMin) / 60
        }
        guard lat <= 90, lon <= 180 else { return nil }
        return Coordinate(latitude: ns == "S" ? -lat : lat, longitude: ew == "W" ? -lon : lon)
    }

    /// Token text.
    public var text: String {
        switch self {
        case .designator(let d): return d
        case .coordinate(_, let t): return t
        case .bearingDistance(let p, let b, let d):
            return p + FPLText.pad(FPLText.clamp(b, 0, 999), 3) + FPLText.pad(FPLText.clamp(d, 0, 999), 3)
        }
    }

    /// The position for coordinate points; nil otherwise (designators need a database).
    public var coordinate: Coordinate? {
        if case .coordinate(let c, _) = self { return c }
        return nil
    }

    /// The designator a point refers to (the reference point of a bearing/distance).
    public var designator: String? {
        switch self {
        case .designator(let d): return d
        case .bearingDistance(let p, _, _): return p
        case .coordinate: return nil
        }
    }

    public var description: String { text }
}

/// One element of the item 15 route.
public enum FPLRouteElement: Codable, Hashable, Sendable, CustomStringConvertible {
    /// `DCT` — direct to the next point.
    case direct
    /// A significant point.
    case point(FPLSignificantPoint)
    /// A point where speed and/or level change: `HUL/N0105A035`.
    case pointWithSpeedAndLevel(FPLSignificantPoint, speed: FPLCruisingSpeed, level: FPLCruisingLevel)
    /// An ATS route, SID or STAR designator (`UL607`, `Y863`, `KOK2A`). IFR only in practice.
    case atsRoute(String)
    /// `VFR` — the flight changes to VFR at the preceding point.
    case changeToVFR
    /// `IFR` — the flight changes to IFR at the preceding point.
    case changeToIFR
    /// `T` — the route is truncated (the remainder is in item 18).
    case truncation
    /// `C/...` cruise climb element, kept verbatim.
    case cruiseClimb(String)
    /// A token that is not valid item 15 syntax.
    case unrecognized(String)

    /// Classifies one route token.
    public init(token: String) {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch t {
        case "DCT": self = .direct; return
        case "VFR": self = .changeToVFR; return
        case "IFR": self = .changeToIFR; return
        case "T": self = .truncation; return
        default: break
        }
        if t.hasPrefix("C/") { self = .cruiseClimb(t); return }
        if let slash = t.firstIndex(of: "/") {
            let p = String(t[..<slash]), rest = String(t[t.index(after: slash)...])
            if let point = FPLSignificantPoint(text: p), let sl = FPLCruisingSpeed.parseSpeedAndLevel(rest) {
                self = .pointWithSpeedAndLevel(point, speed: sl.speed, level: sl.level)
            } else {
                self = .unrecognized(t)
            }
            return
        }
        if let point = FPLSignificantPoint(text: t) { self = .point(point); return }
        if Self.isATSRouteDesignator(t) { self = .atsRoute(t); return }
        self = .unrecognized(t)
    }

    /// 2–7 letters/digits, starting with a letter and containing a digit.
    static func isATSRouteDesignator(_ t: String) -> Bool {
        guard (2...7).contains(t.count), let f = t.first, FPLText.isLetter(f), FPLText.allAlphanumeric(t) else { return false }
        return t.contains(where: FPLText.isDigit)
    }

    /// Splits and classifies a route string. Hyphens and parentheses are treated as spaces.
    public static func parse(_ route: String) -> [FPLRouteElement] {
        tokens(of: route).map(FPLRouteElement.init(token:))
    }

    /// Normalised upper-case tokens of a route string.
    static func tokens(of route: String) -> [String] {
        let cleaned = FPLText.ascii(route).map { c -> Character in "-()".contains(c) ? " " : c }
        return FPLText.tokens(String(cleaned))
    }

    /// The route text for a list of elements.
    public static func text(_ elements: [FPLRouteElement]) -> String {
        elements.map(\.text).joined(separator: " ")
    }

    public var text: String {
        switch self {
        case .direct: return "DCT"
        case .point(let p): return p.text
        case .pointWithSpeedAndLevel(let p, let s, let l): return p.text + "/" + s.text + l.text
        case .atsRoute(let r): return r
        case .changeToVFR: return "VFR"
        case .changeToIFR: return "IFR"
        case .truncation: return "T"
        case .cruiseClimb(let raw), .unrecognized(let raw): return raw
        }
    }

    /// The significant point of `point` / `pointWithSpeedAndLevel` elements.
    public var significantPoint: FPLSignificantPoint? {
        switch self {
        case .point(let p), .pointWithSpeedAndLevel(let p, _, _): return p
        default: return nil
        }
    }

    public var isRecognized: Bool {
        if case .unrecognized = self { return false }
        return true
    }

    public var description: String { text }
}
