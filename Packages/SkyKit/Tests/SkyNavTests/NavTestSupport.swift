import Foundation
import Testing
import SkyCore
@testable import SkyNav

// Shared fixtures for the SkyNav tests. Aerodrome positions, runways and frequencies are
// approximate test values in the Belgian setting — NOT navigation data.

func near(_ a: Double?, _ b: Double, _ tolerance: Double = 1e-6) -> Bool {
    guard let a else { return false }
    return abs(a - b) <= tolerance
}

func nearCoordinate(_ a: Coordinate?, _ b: Coordinate, nm: Double = 0.01) -> Bool {
    guard let a else { return false }
    return Geodesy.distanceNM(a, b) <= nm
}

/// Signed angular difference within tolerance (handles 359.9 vs 0.1).
func nearAngle(_ a: Double?, _ b: Double, _ tolerance: Double = 1e-6) -> Bool {
    guard let a else { return false }
    return abs(Geodesy.angleDifference(a, b)) <= tolerance
}

/// One degree of latitude in NM on the SkyCore sphere (3440.069 NM × π / 180).
let nmPerDegreeLatitude = 3440.069 * Double.pi / 180

enum NavFixtures {
    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? c.timeZone
        return c
    }()

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, _ s: Int = 0) -> Date {
        utc.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s)) ?? Date(timeIntervalSince1970: 0)
    }

    /// 15 June 2026 10:00 UTC — daylight in Belgium.
    static let t0 = date(2026, 6, 15, 10, 0)

    static let fixedVariation = FixedMagneticModel(2)

    static func fix(_ c: Coordinate, _ t: Double, alt: Double? = 2500, gs: Double? = nil, trk: Double? = nil,
                    vs: Double? = nil, start: Date = t0) -> PositionFix {
        PositionFix(timestamp: start.addingTimeInterval(t), coordinate: c, altitudeFt: alt, groundSpeedKt: gs, trackTrue: trk,
                    verticalSpeedFpm: vs)
    }

    static func state(_ c: Coordinate, alt: Double? = 1500, gs: Double? = 120, trk: Double? = 0, vs: Double? = 0,
                      t: Double = 0) -> NavAircraftState {
        NavAircraftState(timestamp: t0.addingTimeInterval(t), position: c, altitudeFt: alt, groundSpeedKt: gs,
                         trackTrue: trk, verticalSpeedFpm: vs)
    }

    static func waypoint(_ name: String, _ c: Coordinate, kind: RouteWaypoint.Kind = .reportingPoint,
                         elevation: Double? = nil) -> RouteWaypoint {
        RouteWaypoint(name: name, identifier: name, kind: kind, coordinate: c, elevationFt: elevation)
    }

    // A synthetic meridian route A (50.0N) → B (50.5N) → C (51.0N) along 004°E: two 30.02 NM legs due north.
    static let pointA = Coordinate(50.0, 4.0)
    static let pointB = Coordinate(50.5, 4.0)
    static let pointC = Coordinate(51.0, 4.0)
    static let wpA = waypoint("ALPHA", pointA)
    static let wpB = waypoint("BRAVO", pointB)
    static let wpC = waypoint("CHARLIE", pointC)
    static let northRoute = Route(name: "North", waypoints: [wpA, wpB, wpC], cruiseAltitudeFt: 2500)

    // MARK: Aerodromes (approximate)

    static func runway(_ designator: String, _ lengthM: Double?, _ surface: RunwaySurface, ends: [RunwayEnd] = []) -> Runway {
        Runway(designator: designator, lengthM: lengthM, surface: surface, ends: ends)
    }

    static let ebaw = Airport(id: "EBAW", icao: "EBAW", name: "Antwerp", city: "Deurne", type: .regional,
                              coordinate: Coordinate(51.1894, 4.4603), elevationFt: 39,
                              runways: [runway("11/29", 1510, .asphalt, ends: [RunwayEnd(ident: "11", trueHeading: 112),
                                                                              RunwayEnd(ident: "29", trueHeading: 292)])],
                              frequencies: [Frequency(mhz: 119.705, type: .tower, name: "Antwerpen Tower"),
                                            Frequency(mhz: 127.330, type: .atis, name: "Antwerpen ATIS")])
    static let ebkt = Airport(id: "EBKT", icao: "EBKT", name: "Kortrijk-Wevelgem", city: "Wevelgem", type: .regional,
                              coordinate: Coordinate(50.8172, 3.2047), elevationFt: 64,
                              runways: [runway("06/24", 1500, .asphalt)],
                              frequencies: [Frequency(mhz: 120.255, type: .tower, name: "Kortrijk Tower")])
    static let ebgb = Airport(id: "EBGB", icao: "EBGB", name: "Grimbergen", type: .airfield,
                              coordinate: Coordinate(50.9486, 4.3925), elevationFt: 49,
                              runways: [runway("02/20", 600, .grass)],
                              frequencies: [Frequency(mhz: 122.105, type: .radio, name: "Grimbergen Radio")])
    static let ebsp = Airport(id: "EBSP", icao: "EBSP", name: "Spa-La Sauvenière", type: .airfield,
                              coordinate: Coordinate(50.4825, 5.9103), elevationFt: 1581,
                              runways: [runway("05/23", 790, .asphalt)])
    static let ebci = Airport(id: "EBCI", icao: "EBCI", name: "Charleroi", type: .international,
                              coordinate: Coordinate(50.4592, 4.4538), elevationFt: 614,
                              runways: [runway("07/25", 2550, .asphalt)],
                              frequencies: [Frequency(mhz: 121.005, type: .tower, name: "Charleroi Tower")])
    static let eblg = Airport(id: "EBLG", icao: "EBLG", name: "Liège", type: .international,
                              coordinate: Coordinate(50.6374, 5.4432), elevationFt: 659,
                              runways: [runway("04R/22L", 3690, .asphalt)])
    static let ebos = Airport(id: "EBOS", icao: "EBOS", name: "Ostend-Bruges", type: .international,
                              coordinate: Coordinate(51.1989, 2.8622), elevationFt: 13,
                              runways: [runway("08/26", 3200, .asphalt)])
    static let ebbr = Airport(id: "EBBR", icao: "EBBR", name: "Brussels", type: .international,
                              coordinate: Coordinate(50.9014, 4.4844), elevationFt: 184,
                              runways: [runway("07L/25R", 3638, .asphalt)])
    static let ebbe = Airport(id: "EBBE", icao: "EBBE", name: "Beauvechain", type: .military,
                              coordinate: Coordinate(50.7586, 4.7683), elevationFt: 370,
                              runways: [runway("04L/22R", 3050, .concrete)])
    static let closedField = Airport(id: "XCLOSED", name: "Old strip", type: .closed,
                                     coordinate: Coordinate(50.86, 4.36), elevationFt: 100, runways: [runway("09/27", 700, .grass)])
    static let heliport = Airport(id: "XHELI", name: "Hospital heliport", type: .heliport,
                                  coordinate: Coordinate(50.855, 4.355), elevationFt: 150)

    static let airports = [ebaw, ebkt, ebgb, ebsp, ebci, eblg, ebos, ebbr, ebbe, closedField, heliport]

    // MARK: Airspace (synthetic squares)

    /// A square ring of half-side `halfNM` around `center` (degrees: 60 NM per degree latitude).
    static func square(center: Coordinate, halfNM: Double) -> [Coordinate] {
        let dLat = halfNM / 60
        let dLon = halfNM / (60 * cos(center.latitude * .pi / 180))
        let ring = [Coordinate(center.latitude - dLat, center.longitude - dLon),
                    Coordinate(center.latitude - dLat, center.longitude + dLon),
                    Coordinate(center.latitude + dLat, center.longitude + dLon),
                    Coordinate(center.latitude + dLat, center.longitude - dLon)]
        return ring + [ring[0]]
    }

    /// "ANTWERPEN CTR" class D, GND–2500 ft, a 10 × 10 NM square centred on EBAW.
    static let antwerpCTR = Airspace(id: "EBAW-CTR", name: "ANTWERPEN CTR", type: .ctr, airspaceClass: .d,
                                     lower: .ground, upper: .feetMSL(2500),
                                     polygons: [square(center: ebaw.coordinate, halfNM: 5)],
                                     frequencies: [Frequency(mhz: 127.330, type: .atis, name: "Antwerpen ATIS"),
                                                   Frequency(mhz: 119.705, type: .tower, name: "Antwerpen Tower")])
    /// Southern boundary latitude of the CTR.
    static let antwerpCTRSouth = ebaw.coordinate.latitude - 5.0 / 60

    /// "BRUSSELS TMA ONE" class C, 2500 ft – FL65, a 30 × 30 NM square centred on EBBR.
    static let brusselsTMA = Airspace(id: "EBBR-TMA1", name: "BRUSSELS TMA ONE", type: .tma, airspaceClass: .c,
                                      lower: .feetMSL(2500), upper: .flightLevel(65),
                                      polygons: [square(center: ebbr.coordinate, halfNM: 15)],
                                      frequencies: [Frequency(mhz: 118.250, type: .approach, name: "Brussels Approach")])
}

/// Terrain that rises to `highFt` north of `latitude` (a synthetic Ardennes ridge).
struct RidgeElevationProvider: ElevationProvider {
    var latitude: Double
    var lowFt: Double
    var highFt: Double
    func elevationFt(at coordinate: Coordinate) -> Double? { coordinate.latitude > latitude ? highFt : lowFt }
}
