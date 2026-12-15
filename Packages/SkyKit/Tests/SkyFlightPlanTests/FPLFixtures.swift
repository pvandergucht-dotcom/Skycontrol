import Foundation
import SkyCore
@testable import SkyFlightPlan

/// Shared test data. Positions are approximate and FIR polygons are synthetic
/// rectangles — NOT for navigation.
enum FPLFixtures {
    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? c.timeZone
        return c
    }()

    static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        utc.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min)) ?? Date(timeIntervalSince1970: 0)
    }

    /// 15 December 2026, 10:00 UTC.
    static let eobt = date(2026, 12, 15, 10, 0)

    // MARK: Aerodromes and navaids (approximate)

    static let ebaw = Airport(id: "EBAW", icao: "EBAW", name: "Antwerp", type: .regional,
                              coordinate: Coordinate(51.1894, 4.4603), elevationFt: 39)
    static let ebkt = Airport(id: "EBKT", icao: "EBKT", name: "Kortrijk-Wevelgem", type: .regional,
                              coordinate: Coordinate(50.8172, 3.2047), elevationFt: 64)
    static let ebos = Airport(id: "EBOS", icao: "EBOS", name: "Oostende-Brugge", type: .international,
                              coordinate: Coordinate(51.1989, 2.8622), elevationFt: 13)
    static let ebgb = Airport(id: "EBGB", icao: "EBGB", name: "Grimbergen", type: .airfield,
                              coordinate: Coordinate(50.9486, 4.3925), elevationFt: 154)
    static let ebsp = Airport(id: "EBSP", icao: "EBSP", name: "Spa-La Sauvenière", type: .airfield,
                              coordinate: Coordinate(50.4825, 5.9103), elevationFt: 1581)
    static let eblg = Airport(id: "EBLG", icao: "EBLG", name: "Liège", type: .international,
                              coordinate: Coordinate(50.6374, 5.4432), elevationFt: 659)
    static let ebci = Airport(id: "EBCI", icao: "EBCI", name: "Charleroi", type: .international,
                              coordinate: Coordinate(50.4592, 4.4538), elevationFt: 614)
    static let ehmz = Airport(id: "EHMZ", icao: "EHMZ", name: "Midden-Zeeland", country: "NL", type: .airfield,
                              coordinate: Coordinate(51.5122, 3.7312), elevationFt: 6)
    static let kok = Navaid(id: "KOK", ident: "KOK", name: "Koksijde", type: .vorDME, frequency: 114.5,
                            coordinate: Coordinate(51.0944, 2.6528))
    static let hul = Navaid(id: "HUL", ident: "HUL", name: "Hulten", type: .vorDME, frequency: 117.55,
                            coordinate: Coordinate(51.0939, 4.9367))

    /// Ultralight field without an ICAO code.
    static let ulmField = RouteWaypoint(name: "Moorsele ULM", kind: .userWaypoint, coordinate: Coordinate(50.8833, 3.15))

    // MARK: Aircraft

    /// OO-ABC, C172, SDFGY/S, white/blue, 139 L usable, 4 L taxi, 30 L/h → (139 − 4) / 30 = 4.5 h endurance.
    static var c172: AircraftProfile {
        var a = AircraftProfile(registration: "OO-ABC", icaoType: "C172", model: "Cessna 172S", wakeCategory: .light,
                                colourAndMarkings: "White Blue")
        a.equipment.comNav = "SDFGY"
        a.equipment.surveillance = "S"
        a.equipment.emergencyRadios = "VE"
        a.fuel.usableL = 139
        a.performance.taxiFuelL = 4
        a.performance.cruiseFuelLph = 30
        a.performance.cruiseTASKt = 105
        return a
    }

    // MARK: Routes

    /// EBAW → KOK → EBKT, alternate EBOS.
    static var ebawKokEbkt: Route {
        Route(name: "", waypoints: [.airport(ebaw), .navaid(kok), .airport(ebkt)], cruiseAltitudeFt: 2500,
              alternates: [.airport(ebos)])
    }

    static func point(_ lat: Double, _ lon: Double, _ name: String = "P") -> RouteWaypoint {
        RouteWaypoint(name: name, kind: .coordinate, coordinate: Coordinate(lat, lon))
    }

    // MARK: Synthetic FIRs (rectangles)

    static func rectangle(_ minLat: Double, _ minLon: Double, _ maxLat: Double, _ maxLon: Double) -> [Coordinate] {
        [Coordinate(minLat, minLon), Coordinate(minLat, maxLon), Coordinate(maxLat, maxLon), Coordinate(maxLat, minLon),
         Coordinate(minLat, minLon)]
    }

    static func fir(_ id: String, _ name: String, _ ring: [Coordinate]) -> Airspace {
        Airspace(id: id, name: name, type: .fir, airspaceClass: .g, lower: .ground, upper: .flightLevel(245), polygons: [ring])
    }

    /// EBBU south of 51.5°N, EHAA north of it, EDGG/EDWW east of 6°E, LFFF south of 50°N.
    static let syntheticFIRs: [Airspace] = [
        fir("EBBU", "BRUSSELS FIR", rectangle(50.0, 2.5, 51.5, 6.0)),
        fir("EHAA", "AMSTERDAM FIR", rectangle(51.5, 3.0, 53.5, 6.0)),
        fir("EDGG", "LANGEN FIR", rectangle(50.0, 6.0, 51.5, 9.0)),
        fir("EDWW", "BREMEN FIR", rectangle(51.5, 6.0, 53.5, 9.0)),
        fir("LFFF", "PARIS FIR", rectangle(48.0, 1.0, 50.0, 6.0)),
    ]

    static var syntheticBoundaries: [FPLFIRBoundary] { FPLFIRBoundary.boundaries(from: syntheticFIRs) }

    /// The canonical example message of the module specification.
    static let exampleMessage = """
    (FPL-OOABC-VG
    -C172/L-SDFGY/S
    -EBAW1000
    -N0105VFR DCT KOK DCT
    -EBKT0035 EBOS
    -DOF/261215 REG/OOABC
    -E/0430 P/2 R/VE A/WHITE BLUE C/DUPONT)
    """

    /// The plan of `exampleMessage`, built by hand.
    static var examplePlan: ICAOFlightPlan {
        ICAOFlightPlan(aircraftIdentification: "OOABC", flightRules: .vfr, flightType: .generalAviation, numberOfAircraft: 1,
                       aircraftType: "C172", wakeTurbulenceCategory: .light, comNavEquipment: "SDFGY", surveillanceEquipment: "S",
                       departureAerodrome: "EBAW", eobt: FPLTimeOfDay(hour: 10, minute: 0), cruisingSpeed: .knots(105),
                       cruisingLevel: .vfr, route: "DCT KOK DCT", destinationAerodrome: "EBKT",
                       totalEET: FPLDuration(totalMinutes: 35), alternateAerodromes: ["EBOS"],
                       otherInformation: [FPLItem18Entry(.dof, "261215"), FPLItem18Entry(.reg, "OOABC")],
                       supplementary: FPLSupplementaryInformation(endurance: FPLDuration(hours: 4, minutes: 30),
                                                                  personsOnBoard: .count(2), emergencyRadios: [.vhf, .elt],
                                                                  aircraftColourAndMarkings: "WHITE BLUE", pilotInCommand: "DUPONT"))
    }
}
