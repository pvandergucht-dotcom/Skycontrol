import Foundation
import SkyCore

/// A speed / level group of an ICAO route (`N0105VFR`, `N0105A025`, `K0200F065`), or a flight-rules change (`VFR`, `IFR`).
public struct RouteStringSpeedLevel: Hashable, Sendable {
    /// The group as written.
    public var token: String
    /// Index in `route.waypoints` of the point where the group applies; nil when it precedes the first point.
    public var waypointIndex: Int?
    /// True airspeed in knots (`N0105` → 105, `K0200` → 108); nil for Mach numbers.
    public var speedKt: Double?
    /// Altitude (`A025` → 2500 ft, metric `M0150` → 1500 m) or flight level as pressure altitude (`F065` → 6500 ft).
    public var altitudeFt: Double?
    /// Flight level (`F065` → 65, metric `S0150` → nil), when the level was given as one.
    public var flightLevel: Double?
    /// The level is `VFR` (or the token is a change to VFR).
    public var isVFR: Bool

    public init(token: String, waypointIndex: Int? = nil, speedKt: Double? = nil, altitudeFt: Double? = nil,
                flightLevel: Double? = nil, isVFR: Bool = false) {
        self.token = token
        self.waypointIndex = waypointIndex
        self.speedKt = speedKt
        self.altitudeFt = altitudeFt
        self.flightLevel = flightLevel
        self.isVFR = isVFR
    }
}

/// A route element that could not be turned into a waypoint.
public struct RouteStringUnresolvedToken: Hashable, Sendable {
    public var token: String
    /// 0-based position among the whitespace-separated tokens.
    public var position: Int
    public var reason: String

    public init(token: String, position: Int, reason: String) {
        self.token = token
        self.position = position
        self.reason = reason
    }
}

/// Result of parsing an ICAO route string.
public struct RouteStringParseResult: Hashable, Sendable {
    public var route: Route
    public var speedLevelGroups: [RouteStringSpeedLevel]
    public var unresolvedTokens: [RouteStringUnresolvedToken]
    public var issues: [InterchangeIssue]

    public init(route: Route, speedLevelGroups: [RouteStringSpeedLevel] = [],
                unresolvedTokens: [RouteStringUnresolvedToken] = [], issues: [InterchangeIssue] = []) {
        self.route = route
        self.speedLevelGroups = speedLevelGroups
        self.unresolvedTokens = unresolvedTokens
        self.issues = issues
    }

    /// Every element was understood.
    public var isComplete: Bool { unresolvedTokens.isEmpty }
    /// Speed of the first group, if any.
    public var cruiseSpeedKt: Double? { speedLevelGroups.lazy.compactMap(\.speedKt).first }
}

/// Parses ICAO route strings such as `EBAW DCT HUL DCT 5054N00429E DCT EBKT`, with or without `DCT`,
/// with speed/level groups (`N0105VFR`, `HUL/N0105A035`) and bearing/distance points (`HUL180020`:
/// 20 NM on the 180° MAGNETIC radial — converted with the magnetic model).
///
/// Identifiers are resolved by the caller (airports, navaids, reporting points); coordinates
/// (`5054N00429E`, `50N004E`, `505405N0042904E`) are read directly. Airways and unknown identifiers
/// are reported in `unresolvedTokens`, never silently dropped.
public struct RouteStringParser: Sendable {
    /// Converts magnetic bearings of bearing/distance points to true.
    public var magneticModel: any MagneticModel
    /// Date for the magnetic variation.
    public var referenceDate: Date

    public init(magneticModel: any MagneticModel = MagneticVariation.defaultModel, referenceDate: Date = Date()) {
        self.magneticModel = magneticModel
        self.referenceDate = referenceDate
    }

    /// Parses `text`, resolving identifiers with `resolver` (ident → waypoint).
    public func parse(_ text: String, resolver: (String) -> RouteWaypoint?) -> RouteStringParseResult {
        parse(text, contextualResolver: { resolver($0.identifier) })
    }

    /// Parses `text`; the resolver also receives the previous point, to choose the nearest of duplicate idents.
    public func parse(_ text: String, contextualResolver resolve: InterchangeResolver) -> RouteStringParseResult {
        var waypoints: [RouteWaypoint] = []
        var groups: [RouteStringSpeedLevel] = []
        var unresolved: [RouteStringUnresolvedToken] = []
        var issues: [InterchangeIssue] = []

        let cleaned = text.uppercased().replacingOccurrences(of: "(", with: " ").replacingOccurrences(of: ")", with: " ")
            .replacingOccurrences(of: ",", with: " ")
        let tokens = cleaned.split(whereSeparator: { $0.isWhitespace }).map(String.init)

        for (position, rawToken) in tokens.enumerated() {
            var token = rawToken
            while token.hasPrefix("-") { token.removeFirst() }
            guard !token.isEmpty else { continue }
            if token == "DCT" || token == "T" { continue }
            if token == "VFR" || token == "IFR" {
                groups.append(RouteStringSpeedLevel(token: token, waypointIndex: waypoints.isEmpty ? nil : waypoints.count - 1,
                                                    isVFR: token == "VFR"))
                continue
            }
            var pointPart = token
            if let slash = token.firstIndex(of: "/") {
                pointPart = String(token[..<slash])
                let groupPart = String(token[token.index(after: slash)...])
                if var g = Self.parseSpeedLevel(groupPart) {
                    if let wp = element(pointPart, position: position, previous: waypoints.last?.coordinate,
                                        resolve: resolve, unresolved: &unresolved) {
                        waypoints.append(wp)
                        g.waypointIndex = waypoints.count - 1
                    } else {
                        g.waypointIndex = waypoints.isEmpty ? nil : waypoints.count - 1
                    }
                    groups.append(g)
                    continue
                } else {
                    issues.append(.warning("Unreadable speed/level group '\(groupPart)' ignored", excerpt: token))
                }
            }
            if let g = Self.parseSpeedLevel(pointPart) {
                var group = g
                group.waypointIndex = waypoints.isEmpty ? nil : waypoints.count - 1
                groups.append(group)
                continue
            }
            if let wp = element(pointPart, position: position, previous: waypoints.last?.coordinate,
                                resolve: resolve, unresolved: &unresolved) {
                waypoints.append(wp)
            }
        }

        // The first level is the route's cruise altitude. A later level applies from its point
        // onwards (ICAO semantics), so every leg until the next change gets it as `legAltitudeFt`.
        var route = Route(waypoints: waypoints)
        var changes: [(index: Int, altitudeFt: Double)] = []
        var cruiseSet = false
        for g in groups {
            guard let alt = g.altitudeFt else { continue }
            let index = g.waypointIndex ?? 0
            if !cruiseSet {
                route.cruiseAltitudeFt = alt
                cruiseSet = true
                if index == 0 { continue }
            }
            changes.append((index, alt))
        }
        let lastLegStart = route.waypoints.count - 1
        for (k, change) in changes.enumerated() {
            let end = min(k + 1 < changes.count ? changes[k + 1].index : lastLegStart, lastLegStart)
            guard change.index < end else { continue }
            for j in change.index..<end { route.waypoints[j].legAltitudeFt = change.altitudeFt }
        }
        for u in unresolved {
            issues.append(.error("'\(u.token)': \(u.reason)", excerpt: u.token))
        }
        if waypoints.isEmpty {
            issues.append(.error("No route points found"))
        } else if waypoints.count == 1 {
            issues.append(.warning("The route has a single point"))
        }
        return RouteStringParseResult(route: route, speedLevelGroups: groups, unresolvedTokens: unresolved, issues: issues)
    }

    /// One significant point: coordinate, bearing/distance from an ident, or an ident.
    private func element(_ token: String, position: Int, previous: Coordinate?, resolve: InterchangeResolver,
                         unresolved: inout [RouteStringUnresolvedToken]) -> RouteWaypoint? {
        if let c = Self.parseCoordinateToken(token) {
            return RouteWaypoint(name: FormatText.coordinateLabel(c), kind: .coordinate, coordinate: c)
        }
        if Self.looksLikeCoordinate(token) {
            unresolved.append(RouteStringUnresolvedToken(token: token, position: position, reason: "invalid coordinate"))
            return nil
        }
        // Bearing/distance point: IDENT + BBB (magnetic) + DDD (NM).
        if token.count >= 8, token.count <= 11, token.suffix(6).allSatisfy({ $0.isNumber && $0.isASCII }) {
            let ident = String(token.dropLast(6))
            let digits = Array(token.suffix(6))
            if ident.allSatisfy({ $0.isLetter && $0.isASCII }), let bearing = Int(String(digits[0..<3])),
               let distance = Int(String(digits[3..<6])) {
                guard bearing <= 360 else {
                    unresolved.append(RouteStringUnresolvedToken(token: token, position: position, reason: "invalid bearing"))
                    return nil
                }
                guard let base = resolve(InterchangeLookup(identifier: ident, previousCoordinate: previous)) else {
                    unresolved.append(RouteStringUnresolvedToken(token: token, position: position,
                                                                 reason: "unknown reference point '\(ident)'"))
                    return nil
                }
                let trueBearing = MagneticVariation.trueDirection(fromMagnetic: Double(bearing), at: base.coordinate,
                                                                  date: referenceDate, model: magneticModel)
                let c = Geodesy.destination(from: base.coordinate, bearing: trueBearing, distanceNM: Double(distance))
                return RouteWaypoint(name: "\(base.label) \(String(format: "%03d", bearing))°/\(distance) NM", identifier: token,
                                     kind: .coordinate, coordinate: c,
                                     notes: "\(distance) NM from \(base.label) on the \(String(format: "%03d", bearing))° magnetic radial")
            }
        }
        guard token.allSatisfy({ ($0.isLetter || $0.isNumber) && $0.isASCII }), (2...7).contains(token.count) else {
            unresolved.append(RouteStringUnresolvedToken(token: token, position: position, reason: "not a route element"))
            return nil
        }
        if let wp = resolve(InterchangeLookup(identifier: token, previousCoordinate: previous)) { return wp }
        let isAirway = token.first?.isLetter == true && token.contains(where: \.isNumber)
            && token.prefix(while: \.isLetter).count <= 2
        unresolved.append(RouteStringUnresolvedToken(token: token, position: position,
                                                     reason: isAirway ? "airway — not supported, enter the points instead"
                                                                      : "unknown identifier"))
        return nil
    }

    // MARK: - Token parsers

    /// `N0105VFR`, `N0105A025`, `K0200F065`, `N0105S0150`, `M082F350` → group; nil when not a group.
    public static func parseSpeedLevel(_ token: String) -> RouteStringSpeedLevel? {
        let t = Array(token.uppercased())
        guard let first = t.first else { return nil }
        var i = 0
        var speedKt: Double?
        switch first {
        case "N", "K":
            guard t.count >= 5, let v = Int(String(t[1..<5])), t[1..<5].allSatisfy(\.isNumber) else { return nil }
            speedKt = first == "N" ? Double(v) : UnitConversion.kmhToKt(Double(v))
            i = 5
        case "M":
            guard t.count >= 4, t[1..<4].allSatisfy(\.isNumber) else { return nil }
            i = 4
        default:
            return nil
        }
        let level = String(t[i...])
        var group = RouteStringSpeedLevel(token: token.uppercased(), speedKt: speedKt)
        if level == "VFR" {
            group.isVFR = true
            return group
        }
        guard let l = level.first else { return nil }
        let digits = level.dropFirst()
        guard digits.allSatisfy({ $0.isNumber && $0.isASCII }), let n = Double(digits) else { return nil }
        switch (l, digits.count) {
        case ("F", 3): group.flightLevel = n; group.altitudeFt = n * 100
        case ("A", 3): group.altitudeFt = n * 100
        case ("S", 4): group.altitudeFt = UnitConversion.metersToFeet(n * 10)   // metric level, tens of metres
        case ("M", 4): group.altitudeFt = UnitConversion.metersToFeet(n * 10)   // metric altitude, tens of metres
        default: return nil
        }
        return group
    }

    /// ICAO coordinate tokens: `5054N00429E`, `50N004E`, `505405N0042904E`; nil for anything else.
    public static func parseCoordinateToken(_ token: String) -> Coordinate? {
        let t = token.uppercased()
        guard looksLikeCoordinate(t) else { return nil }
        return FormatText.parseCoordinate(t)
    }

    static func looksLikeCoordinate(_ t: String) -> Bool {
        guard let ns = t.firstIndex(where: { $0 == "N" || $0 == "S" }) else { return false }
        let lat = t[..<ns]
        let rest = t[t.index(after: ns)...]
        guard let ew = rest.last, ew == "E" || ew == "W" else { return false }
        let lon = rest.dropLast()
        let validLat = [2, 4, 6].contains(lat.count) && lat.allSatisfy { $0.isNumber && $0.isASCII }
        let validLon = [3, 5, 7].contains(lon.count) && lon.allSatisfy { $0.isNumber && $0.isASCII }
        return validLat && validLon
    }
}

/// Writes a `Route` as an ICAO route string: aerodromes and navaids by identifier, everything else
/// as whole-minute ICAO coordinates (`5054N00429E`), separated by `DCT`.
///
/// When `initialSpeedLevel` carries a speed (e.g. `N0105A025`), level changes along the route are
/// written as `POINT/N0105A035` groups (altitudes at or above `transitionAltitudeFt` as flight levels).
public struct RouteStringWriter: Sendable {
    /// Keep the departure and destination aerodromes (FPL item 15 normally omits them).
    public var includeAerodromes: Bool
    /// Put `DCT` between consecutive points.
    public var useDCT: Bool
    /// Optional leading speed/level group, e.g. `N0105VFR`.
    public var initialSpeedLevel: String?
    /// Transition altitude for level-change groups (Belgium: 4500 ft).
    public var transitionAltitudeFt: Double

    public init(includeAerodromes: Bool = true, useDCT: Bool = true, initialSpeedLevel: String? = nil,
                transitionAltitudeFt: Double = 4500) {
        self.includeAerodromes = includeAerodromes
        self.useDCT = useDCT
        self.initialSpeedLevel = initialSpeedLevel
        self.transitionAltitudeFt = transitionAltitudeFt
    }

    public func write(_ route: Route) -> String {
        var points = Array(route.waypoints.enumerated())
        if !includeAerodromes {
            if let f = points.first, f.element.kind == .airport { points.removeFirst() }
            if let l = points.last, l.element.kind == .airport { points.removeLast() }
        }
        let initial = initialSpeedLevel.flatMap(RouteStringParser.parseSpeedLevel)
        var currentAltitude = initial?.altitudeFt ?? route.cruiseAltitudeFt
        var elements: [String] = []
        for (index, wp) in points {
            var e = Self.element(for: wp)
            if let speed = initial?.speedKt, index < route.waypoints.count - 1 {
                let altitude = route.altitude(forLegStartingAt: index)
                if altitude != currentAltitude {
                    e += "/" + Self.speedLevelGroup(speedKt: speed, altitudeFt: altitude, transitionAltitudeFt: transitionAltitudeFt)
                    currentAltitude = altitude
                }
            }
            if elements.last != e { elements.append(e) }
        }
        var tokens: [String] = []
        if let g = initialSpeedLevel, !g.isEmpty { tokens.append(g.uppercased()) }
        tokens.append(elements.joined(separator: useDCT ? " DCT " : " "))
        return tokens.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Route element for one waypoint.
    public static func element(for wp: RouteWaypoint) -> String {
        if let ident = wp.identifier?.uppercased() {
            switch wp.kind {
            case .airport where ident.count == 4 && ident.allSatisfy({ $0.isLetter && $0.isASCII }):
                return ident
            case .navaid where (2...5).contains(ident.count) && ident.allSatisfy({ ($0.isLetter || $0.isNumber) && $0.isASCII }):
                return ident
            default:
                break
            }
        }
        return CoordinateFormat.icaoMinutes(wp.coordinate)
    }

    /// `N0105VFR`, `N0105A025` or `N0110F065` (altitudes at or above `transitionAltitudeFt` as flight levels).
    public static func speedLevelGroup(speedKt: Double, altitudeFt: Double? = nil, transitionAltitudeFt: Double = 4500) -> String {
        let speed = "N" + FormatText.pad(min(9999, max(0, Int(speedKt.rounded()))), 4)
        guard let alt = altitudeFt else { return speed + "VFR" }
        let hundreds = min(999, max(0, Int((alt / 100).rounded())))
        return speed + (alt >= transitionAltitudeFt ? "F" : "A") + FormatText.pad(hundreds, 3)
    }
}
