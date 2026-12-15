import Foundation
import SkyCore

// =====================================================================================
//  PLACEHOLDER DATA — APPROXIMATE, NOT FOR NAVIGATION
//
//  A small hand-made Belgian data set so the map shell has something to draw before the
//  data layer exists. Positions, limits, runways and frequencies are rough and some are
//  deliberately simplified (airspaces are circles or boxes). Every record carries
//  `source == SampleAviationData.source`.
//
//  Phase 2: `DataController` (SkyData seed + openAIP + AIP imports) replaces this file;
//  delete it together with `AppModel.placeholderDatabase`.
// =====================================================================================

/// Approximate Belgian sample data for the app shell. **Not for navigation.**
nonisolated enum SampleAviationData {
    /// Source tag on every placeholder record.
    static let source = "Seed (approx.) — not for navigation"

    /// The whole placeholder database.
    static let database = AviationDatabase(
        airports: airports,
        navaids: navaids,
        airspaces: airspaces,
        reportingPoints: reportingPoints,
        obstacles: obstacles,
        airacCycle: nil,
        provenance: "Placeholder sample data bundled with the app shell. Approximate. Not for navigation.",
        generatedAt: nil
    )

    /// A short demo route: Grimbergen → Chièvres VOR → Spa (placeholder).
    static var sampleRoute: Route {
        let byID = Dictionary(airports.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var waypoints: [RouteWaypoint] = []
        if let grimbergen = byID["EBGB"] { waypoints.append(.airport(grimbergen)) }
        if let civ = navaids.first(where: { $0.ident == "CIV" }) { waypoints.append(.navaid(civ)) }
        if let spa = byID["EBSP"] { waypoints.append(.airport(spa)) }
        var alternates: [RouteWaypoint] = []
        if let liege = byID["EBLG"] { alternates.append(.airport(liege)) }
        return Route(name: "Sample route (placeholder)", waypoints: waypoints, cruiseAltitudeFt: 2500,
                     alternates: alternates)
    }

    // MARK: Aerodromes

    static let airports: [Airport] = [
        airport("EBBR", iata: "BRU", "Brussels", city: "Zaventem", .international, 50.9014, 4.4844, 184,
                runways: [runway("07L/25R", 3638, 45, 65), runway("07R/25L", 3211, 45, 65), runway("01/19", 2987, 50, 15)],
                frequencies: [Frequency(mhz: 118.605, type: .tower, name: "Brussels Tower"),
                              Frequency(mhz: 118.250, type: .approach, name: "Brussels Approach")],
                customs: true),
        airport("EBAW", iata: "ANR", "Antwerp", city: "Deurne", .regional, 51.1894, 4.4603, 39,
                runways: [runway("11/29", 1510, 45, 106)],
                frequencies: [Frequency(mhz: 119.700, type: .tower, name: "Antwerpen Tower")],
                customs: true, circuitAltitudeFt: 1000),
        airport("EBOS", iata: "OST", "Ostend-Bruges", city: "Oostende", .regional, 51.1989, 2.8622, 13,
                runways: [runway("08/26", 3200, 45, 77)],
                frequencies: [Frequency(mhz: 118.180, type: .tower, name: "Oostende Tower")],
                customs: true),
        airport("EBKT", iata: "KJK", "Kortrijk-Wevelgem", city: "Wevelgem", .regional, 50.8172, 3.2047, 64,
                runways: [runway("06/24", 1499, 45, 62)],
                frequencies: [Frequency(mhz: 120.255, type: .tower, name: "Kortrijk Tower")],
                circuitAltitudeFt: 1000),
        airport("EBLG", iata: "LGG", "Liège", city: "Bierset", .international, 50.6374, 5.4432, 659,
                runways: [runway("04L/22R", 3690, 45, 45), runway("04R/22L", 2340, 45, 45)],
                frequencies: [Frequency(mhz: 118.000, type: .tower, name: "Liège Tower")],
                customs: true),
        airport("EBCI", iata: "CRL", "Brussels South Charleroi", city: "Gosselies", .international, 50.4592, 4.4538, 614,
                runways: [runway("07/25", 3200, 45, 68)],
                frequencies: [Frequency(mhz: 121.275, type: .tower, name: "Charleroi Tower")],
                customs: true),
        airport("EBGB", "Grimbergen", city: "Grimbergen", .airfield, 50.9478, 4.3922, 49,
                runways: [runway("01/19", 650, 30, 6, surface: .asphalt, lighted: false)],
                frequencies: [Frequency(mhz: 122.105, type: .radio, name: "Grimbergen Radio")],
                ppr: false, circuitAltitudeFt: 1000),
        airport("EBSP", "Spa-La Sauvenière", city: "Spa", .airfield, 50.4825, 5.9103, 1581,
                runways: [runway("05/23", 800, 23, 49, surface: .asphalt, lighted: false)],
                frequencies: [Frequency(mhz: 122.505, type: .radio, name: "Spa Radio")],
                circuitAltitudeFt: 2500),
        airport("EBZH", "Kiewit", city: "Hasselt", .airfield, 50.9700, 5.3750, 141,
                runways: [runway("05/23", 700, 30, 50, surface: .grass, lighted: false)],
                frequencies: [Frequency(mhz: 120.430, type: .radio, name: "Kiewit Radio")],
                circuitAltitudeFt: 1000),
        airport("EBNM", "Namur-Temploux", city: "Namur", .airfield, 50.4833, 4.7667, 594,
                runways: [runway("06/24", 750, 18, 62, surface: .asphalt, lighted: false)],
                frequencies: [Frequency(mhz: 123.505, type: .radio, name: "Namur Radio")]),
        airport("EBDT", "Diest-Schaffen", city: "Diest", .glider, 50.9958, 5.0631, 112,
                runways: [runway("04/22", 800, 40, 45, surface: .grass, lighted: false)],
                frequencies: [Frequency(mhz: 122.480, type: .gliding, name: "Schaffen")]),
        airport("EBBE", "Beauvechain", city: "Beauvechain", .military, 50.7586, 4.7683, 370,
                runways: [runway("04L/22R", 3050, 45, 39)],
                frequencies: [Frequency(mhz: 122.100, type: .tower, name: "Beauvechain Tower")],
                ppr: true),
    ]

    // MARK: Navaids

    static let navaids: [Navaid] = [
        Navaid(id: "BUB", ident: "BUB", name: "Brussels", type: .dvorDME, frequency: 114.600,
               coordinate: Coordinate(latitude: 50.9036, longitude: 4.5375), country: "BE", source: source),
        Navaid(id: "KOK", ident: "KOK", name: "Koksy", type: .vorDME, frequency: 114.500,
               coordinate: Coordinate(latitude: 51.0944, longitude: 2.6528), country: "BE", source: source),
        Navaid(id: "CIV", ident: "CIV", name: "Chièvres", type: .vorDME, frequency: 113.200,
               coordinate: Coordinate(latitude: 50.5733, longitude: 3.8311), country: "BE", source: source),
    ]

    // MARK: Reporting points

    static let reportingPoints: [ReportingPoint] = [
        ReportingPoint(id: "EBAW-N", ident: "N", name: "Antwerp November (sample)",
                       coordinate: Coordinate(latitude: 51.2900, longitude: 4.4700), compulsory: true,
                       airportICAO: "EBAW", country: "BE", source: source),
        ReportingPoint(id: "EBAW-S", ident: "S", name: "Antwerp Sierra (sample)",
                       coordinate: Coordinate(latitude: 51.0900, longitude: 4.4300), compulsory: true,
                       airportICAO: "EBAW", country: "BE", source: source),
        ReportingPoint(id: "EBKT-W", ident: "W", name: "Kortrijk Whiskey (sample)",
                       coordinate: Coordinate(latitude: 50.8100, longitude: 3.0600), compulsory: false,
                       airportICAO: "EBKT", country: "BE", source: source),
    ]

    // MARK: Obstacles

    static let obstacles: [Obstacle] = [
        Obstacle(id: "OBS-SPL", type: .mast, coordinate: Coordinate(latitude: 50.7860, longitude: 4.2440),
                 elevationFt: 1150, heightAGLFt: 990, lighted: true, name: "TV mast (sample)", source: source),
        Obstacle(id: "OBS-WT1", type: .windTurbine, coordinate: Coordinate(latitude: 51.2500, longitude: 4.3300),
                 elevationFt: 500, heightAGLFt: 490, lighted: true, name: "Wind turbines (sample)", source: source),
        Obstacle(id: "OBS-CH1", type: .chimney, coordinate: Coordinate(latitude: 50.4300, longitude: 4.5000),
                 elevationFt: 900, heightAGLFt: 400, lighted: true, name: "Chimney (sample)", source: source),
    ]

    // MARK: Airspaces (simplified shapes)

    static let airspaces: [Airspace] = [
        circleAirspace("SAMPLE-EBBR-CTR", "Brussels CTR", .ctr, .c, center: (50.9014, 4.4844), radiusNM: 8,
                       lower: .ground, upper: .feetMSL(2500),
                       frequencies: [Frequency(mhz: 118.605, type: .tower, name: "Brussels Tower")]),
        boxAirspace("SAMPLE-EBBR-TMA1", "Brussels TMA 1", .tma, .c,
                    south: 50.60, west: 4.05, north: 51.15, east: 4.95,
                    lower: .feetMSL(2500), upper: .flightLevel(195),
                    frequencies: [Frequency(mhz: 118.250, type: .approach, name: "Brussels Approach")]),
        circleAirspace("SAMPLE-EBAW-CTR", "Antwerp CTR", .ctr, .d, center: (51.1894, 4.4603), radiusNM: 6,
                       lower: .ground, upper: .feetMSL(2000),
                       frequencies: [Frequency(mhz: 119.700, type: .tower, name: "Antwerpen Tower")]),
        circleAirspace("SAMPLE-EBOS-CTR", "Oostende CTR", .ctr, .d, center: (51.1989, 2.8622), radiusNM: 7,
                       lower: .ground, upper: .feetMSL(1500)),
        circleAirspace("SAMPLE-EBKT-CTR", "Kortrijk CTR", .ctr, .d, center: (50.8172, 3.2047), radiusNM: 6,
                       lower: .ground, upper: .feetMSL(2500)),
        circleAirspace("SAMPLE-EBLG-CTR", "Liège CTR", .ctr, .c, center: (50.6374, 5.4432), radiusNM: 8,
                       lower: .ground, upper: .feetMSL(2500)),
        circleAirspace("SAMPLE-EBCI-CTR", "Charleroi CTR", .ctr, .d, center: (50.4592, 4.4538), radiusNM: 8,
                       lower: .ground, upper: .feetMSL(2500)),
        circleAirspace("SAMPLE-EBBE-MCTR", "Beauvechain CTR", .militaryCTR, .d, center: (50.7586, 4.7683), radiusNM: 6,
                       lower: .ground, upper: .feetMSL(2500),
                       activation: AirspaceActivation(kind: .militaryHours, schedule: "MON-FRI 0700-1700 (0600-1600)"),
                       remarks: "Class G outside military hours (sample)."),
        circleAirspace("SAMPLE-DOEL-P", "Doel nuclear plant", .prohibited, .unclassified,
                       center: (51.3240, 4.2590), radiusNM: 1.5, lower: .ground, upper: .feetMSL(3500)),
        boxAirspace("SAMPLE-HELCHTEREN-D", "Helchteren range", .danger, .unclassified,
                    south: 51.02, west: 5.30, north: 51.10, east: 5.45,
                    lower: .ground, upper: .flightLevel(95),
                    activation: AirspaceActivation(kind: .aup, schedule: "Activated by AUP")),
        boxAirspace("SAMPLE-TRA-S", "TRA South (sample)", .tra, .unclassified,
                    south: 49.80, west: 4.80, north: 50.15, east: 5.60,
                    lower: .flightLevel(65), upper: .flightLevel(195),
                    activation: AirspaceActivation(kind: .aup)),
    ]

    // MARK: Builders

    private static func airport(_ icao: String, iata: String? = nil, _ name: String, city: String,
                                _ type: AirportType, _ latitude: Double, _ longitude: Double, _ elevationFt: Double,
                                runways: [Runway], frequencies: [Frequency], ppr: Bool = false, customs: Bool = false,
                                circuitAltitudeFt: Double? = nil) -> Airport {
        Airport(id: icao, icao: icao, iata: iata, name: name, city: city, country: "BE", type: type,
                coordinate: Coordinate(latitude: latitude, longitude: longitude), elevationFt: elevationFt,
                runways: runways, frequencies: frequencies, fuel: type == .airfield ? [.avgas100LL] : [],
                ppr: ppr, customs: customs, circuitAltitudeFt: circuitAltitudeFt,
                remarks: "Approximate placeholder data — not for navigation.", source: source)
    }

    /// Runway with two ends whose true headings follow `trueHeading` of the first end.
    private static func runway(_ designator: String, _ lengthM: Double, _ widthM: Double, _ trueHeading: Double,
                               surface: RunwaySurface = .asphalt, lighted: Bool = true) -> Runway {
        let idents = designator.split(separator: "/").map(String.init)
        var ends: [RunwayEnd] = []
        if let first = idents.first {
            ends.append(RunwayEnd(ident: first, trueHeading: trueHeading))
        }
        if idents.count > 1 {
            ends.append(RunwayEnd(ident: idents[1], trueHeading: Geodesy.normalize(trueHeading + 180)))
        }
        return Runway(designator: designator, lengthM: lengthM, widthM: widthM, surface: surface,
                      lighted: lighted, ends: ends)
    }

    private static func circleAirspace(_ id: String, _ name: String, _ type: AirspaceType, _ airspaceClass: AirspaceClass,
                                       center: (Double, Double), radiusNM: Double,
                                       lower: VerticalLimit, upper: VerticalLimit,
                                       frequencies: [Frequency] = [], activation: AirspaceActivation = .permanent,
                                       remarks: String? = nil) -> Airspace {
        let ring = Geodesy.circle(center: Coordinate(latitude: center.0, longitude: center.1), radiusNM: radiusNM,
                                  segments: 48)
        return Airspace(id: id, name: name, type: type, airspaceClass: airspaceClass, lower: lower, upper: upper,
                        polygons: [ring], frequencies: frequencies, activation: activation, country: "BE",
                        remarks: remarks ?? "Simplified placeholder shape — not for navigation.", source: source)
    }

    private static func boxAirspace(_ id: String, _ name: String, _ type: AirspaceType, _ airspaceClass: AirspaceClass,
                                    south: Double, west: Double, north: Double, east: Double,
                                    lower: VerticalLimit, upper: VerticalLimit,
                                    frequencies: [Frequency] = [], activation: AirspaceActivation = .permanent) -> Airspace {
        let ring = [
            Coordinate(latitude: south, longitude: west),
            Coordinate(latitude: north, longitude: west),
            Coordinate(latitude: north, longitude: east),
            Coordinate(latitude: south, longitude: east),
            Coordinate(latitude: south, longitude: west),
        ]
        return Airspace(id: id, name: name, type: type, airspaceClass: airspaceClass, lower: lower, upper: upper,
                        polygons: [ring], frequencies: frequencies, activation: activation, country: "BE",
                        remarks: "Simplified placeholder shape — not for navigation.", source: source)
    }
}
