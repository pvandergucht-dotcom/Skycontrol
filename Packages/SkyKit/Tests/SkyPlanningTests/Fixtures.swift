import Foundation
import SkyCore
@testable import SkyPlanning

/// Shared test data. Aerodrome positions/elevations are approximate and the
/// frequencies are illustrative test values — NOT for navigation.
enum Fixtures {
    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? c.timeZone
        return c
    }()

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        utc.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min)) ?? Date(timeIntervalSince1970: 0)
    }

    /// 15 June 2026 09:00 UTC — a summer morning.
    static let summerMorning = date(2026, 6, 15, 9, 0)

    // MARK: Aircraft

    /// Generic C172-class aeroplane with the SkyCore default performance:
    /// cruise 105 kt / 30 L/h, climb 75 kt / 600 fpm / 40 L/h, descent 110 kt / 500 fpm / 22 L/h, taxi 4 L, usable 140 L.
    static let c172 = AircraftProfile(registration: "OO-ABC", icaoType: "C172", model: "Cessna 172S")

    // MARK: Aerodromes (approximate)

    static let ebaw = Airport(
        id: "EBAW", icao: "EBAW", name: "Antwerp", city: "Antwerpen", type: .regional,
        coordinate: Coordinate(51.1894, 4.4603), elevationFt: 39,
        runways: [Runway(designator: "11/29", lengthM: 1510, widthM: 45, surface: .asphalt, lighted: true,
                         ends: [RunwayEnd(ident: "11", trueHeading: 108, ldaM: 1510), RunwayEnd(ident: "29", trueHeading: 288, ldaM: 1510)])],
        frequencies: [Frequency(mhz: 119.705, type: .tower, name: "Antwerp Tower"),
                      Frequency(mhz: 120.575, type: .atis, name: "Antwerp ATIS"),
                      Frequency(mhz: 121.875, type: .ground, name: "Antwerp Ground")],
        fuel: [.avgas100LL, .jetA1], customs: true)

    static let ebkt = Airport(
        id: "EBKT", icao: "EBKT", name: "Kortrijk-Wevelgem", type: .regional,
        coordinate: Coordinate(50.8172, 3.2047), elevationFt: 64,
        runways: [Runway(designator: "06/24", lengthM: 2000, surface: .asphalt, lighted: true,
                         ends: [RunwayEnd(ident: "06", trueHeading: 62), RunwayEnd(ident: "24", trueHeading: 242)])],
        frequencies: [Frequency(mhz: 120.250, type: .tower, name: "Wevelgem Tower")], fuel: [.avgas100LL])

    static let ebgb = Airport(
        id: "EBGB", icao: "EBGB", name: "Grimbergen", type: .airfield,
        coordinate: Coordinate(50.9486, 4.3925), elevationFt: 154,
        runways: [Runway(designator: "07/25", lengthM: 650, surface: .grass,
                         ends: [RunwayEnd(ident: "07", trueHeading: 72), RunwayEnd(ident: "25", trueHeading: 252)])],
        frequencies: [Frequency(mhz: 122.105, type: .radio, name: "Grimbergen Radio")], fuel: [.avgas100LL], ppr: true,
        phone: "+32 0 000 00 00")

    static let ebbr = Airport(
        id: "EBBR", icao: "EBBR", name: "Brussels", type: .international,
        coordinate: Coordinate(50.9014, 4.4844), elevationFt: 184,
        runways: [Runway(designator: "07L/25R", lengthM: 3638, surface: .asphalt, lighted: true)],
        frequencies: [Frequency(mhz: 118.605, type: .tower, name: "Brussels Tower")])

    static let ebci = Airport(
        id: "EBCI", icao: "EBCI", name: "Charleroi", type: .international,
        coordinate: Coordinate(50.4592, 4.4538), elevationFt: 614,
        runways: [Runway(designator: "07/25", lengthM: 3200, surface: .asphalt, lighted: true)],
        frequencies: [Frequency(mhz: 121.300, type: .tower, name: "Charleroi Tower")])

    static let ebsp = Airport(
        id: "EBSP", icao: "EBSP", name: "Spa-La Sauvenière", type: .airfield,
        coordinate: Coordinate(50.4825, 5.9103), elevationFt: 1581,
        runways: [Runway(designator: "05/23", lengthM: 799, surface: .asphalt)],
        frequencies: [Frequency(mhz: 118.500, type: .afis, name: "Spa Info")])

    static let eblg = Airport(
        id: "EBLG", icao: "EBLG", name: "Liège", type: .international,
        coordinate: Coordinate(50.6374, 5.4432), elevationFt: 659,
        runways: [Runway(designator: "04R/22L", lengthM: 3690, surface: .asphalt, lighted: true)])

    static let ebos = Airport(
        id: "EBOS", icao: "EBOS", name: "Ostend-Bruges", type: .international,
        coordinate: Coordinate(51.1989, 2.8622), elevationFt: 13,
        runways: [Runway(designator: "08/26", lengthM: 3200, surface: .asphalt, lighted: true)])

    static let closedField = Airport(id: "XXCL", name: "Closed strip", type: .closed,
                                     coordinate: Coordinate(50.96, 4.42), elevationFt: 100, remarks: "Closed for works")

    // MARK: Synthetic geometry

    /// A start point in Flanders used for synthetic, hand-computable routes.
    static let origin = Coordinate(50.9, 4.0)

    /// A waypoint `distanceNM` from `from` on `bearing`.
    static func point(_ from: Coordinate, _ bearing: Double, _ distanceNM: Double) -> Coordinate {
        Geodesy.destination(from: from, bearing: bearing, distanceNM: distanceNM)
    }

    /// A straight route due east (initial bearing 090) made of legs of the given lengths.
    /// Each leg starts on bearing 090 from the previous point.
    static func eastRoute(legs: [Double], altitudes: [Double?]? = nil, cruise: Double = 3000,
                          depElevation: Double? = 0, destElevation: Double? = 0, start: Coordinate = origin) -> Route {
        var wps: [RouteWaypoint] = []
        var c = start
        wps.append(RouteWaypoint(name: "DEP", identifier: "DEP", kind: .airport, coordinate: c, elevationFt: depElevation))
        for (i, d) in legs.enumerated() {
            c = point(c, 90, d)
            let last = i == legs.count - 1
            wps.append(RouteWaypoint(name: last ? "DEST" : "WP\(i + 1)", identifier: last ? "DEST" : "WP\(i + 1)",
                                     kind: last ? .airport : .coordinate, coordinate: c, elevationFt: last ? destElevation : nil))
        }
        if let alts = altitudes {
            for (i, a) in alts.enumerated() where i < wps.count { wps[i].legAltitudeFt = a }
        }
        return Route(name: "", waypoints: wps, cruiseAltitudeFt: cruise)
    }

    /// A rectangle in a local projection centred on `center`: x (east) and y (north) in NM.
    static func rectangle(center: Coordinate, xMin: Double, xMax: Double, yMin: Double, yMax: Double) -> [Coordinate] {
        let p = LocalProjection(origin: center)
        let pts = [PlanePoint(x: xMin, y: yMin), PlanePoint(x: xMax, y: yMin), PlanePoint(x: xMax, y: yMax),
                   PlanePoint(x: xMin, y: yMax), PlanePoint(x: xMin, y: yMin)]
        return pts.map(p.unproject)
    }

    static func airspace(_ id: String, _ type: AirspaceType, _ cls: AirspaceClass, lower: VerticalLimit, upper: VerticalLimit,
                         ring: [Coordinate], frequencies: [Frequency] = [],
                         activation: AirspaceActivation = .permanent) -> Airspace {
        Airspace(id: id, name: id, type: type, airspaceClass: cls, lower: lower, upper: upper, polygons: [ring],
                 frequencies: frequencies, activation: activation, country: "BE", source: "Test")
    }
}

/// Terrain: 100 ft everywhere except a ridge of `ridgeFt` between x = 12…14 NM east of `origin` (|y| < 2 NM).
struct RidgeElevationProvider: ElevationProvider {
    var origin: Coordinate
    var ridgeFt: Double = 2300
    var baseFt: Double = 100
    func elevationFt(at coordinate: Coordinate) -> Double? {
        let p = LocalProjection(origin: origin).project(coordinate)
        return (p.x >= 12 && p.x <= 14 && abs(p.y) < 2) ? ridgeFt : baseFt
    }
}

/// Wind that changes with altitude: below `splitFt` → `low`, at/above → `high`.
struct LayeredWindProvider: WindProvider {
    var splitFt: Double
    var low: Wind
    var high: Wind
    func wind(at coordinate: Coordinate, altitudeFt: Double, time: Date) -> Wind? {
        altitudeFt < splitFt ? low : high
    }
}

/// A provider that returns garbage, to check robustness.
struct BrokenWindProvider: WindProvider {
    func wind(at coordinate: Coordinate, altitudeFt: Double, time: Date) -> Wind? {
        Wind(directionTrue: .nan, speedKt: .infinity)
    }
}

func approx(_ a: Double, _ b: Double, _ tolerance: Double = 1e-6) -> Bool { abs(a - b) <= tolerance }
