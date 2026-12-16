import Foundation
import Testing
import SkyCore
@testable import SkyNav

private typealias F = NavFixtures

/// Just west of Brussels airport, north of the city.
private let overBrussels = Coordinate(50.90, 4.40)

private let finder = NearestAirportFinder(magneticModel: F.fixedVariation)

@Suite struct NearestAirportTests {
    @Test func sortedByDistanceWithDefaultFilter() throws {
        let list = finder.nearest(to: F.state(overBrussels, gs: 100, trk: 0), airports: F.airports)
        #expect(list.map(\.ident) == ["EBGB", "EBBR", "EBAW", "EBCI", "EBLG", "EBKT", "EBOS", "EBSP"])
        let gb = try #require(list.first)
        #expect(near(gb.distanceNM, 2.9317, 1e-3))
        #expect(nearAngle(gb.bearingTrue, 354.447, 0.01))
        #expect(nearAngle(gb.bearingMagnetic, 352.447, 0.01))
        #expect(near(gb.eteSeconds, gb.distanceNM / 100 * 3600, 1e-9))
        #expect(gb.speedUsedKt == 100)
        #expect(!gb.usesDefaultSpeed)
        #expect(gb.bearingText == "352°M")
        #expect(gb.distanceText == "2.9 NM")
        #expect(gb.eteText == "1:46")
        #expect(gb.runwayText == "600 m grass")
        #expect(gb.longestRunwayLengthM == 600)
        #expect(gb.longestRunwaySurface == .grass)
        #expect(gb.frequencyText == "Grimbergen Radio 122.105")
        #expect(gb.isWithinGlide == nil)
        #expect(gb.suggestedRunwayEnd == nil)
        #expect(gb.id == "EBGB")
        let sp = try #require(list.last)
        #expect(sp.frequencyText == "–")
        #expect(near(sp.distanceNM, 62.67, 0.01))
    }

    @Test func typeFilters() {
        let state = F.state(overBrussels)
        let all = finder.nearest(to: state, airports: F.airports,
                                 filter: .init(includeClosed: true, includeHeliports: true, includeMilitary: true))
        #expect(all.count == F.airports.count)
        #expect(all.prefix(4).map(\.id) == ["XCLOSED", "EBGB", "XHELI", "EBBR"])
        #expect(all.first?.ident == "OLD STRI", "no ICAO code: the first 8 letters of the name")
        #expect(all.first?.runwayText == "700 m grass")
        #expect(all[2].runwayText == "–")
        let water = Airport(id: "XWATER", name: "Seaplane base", type: .water, coordinate: Coordinate(50.91, 4.41),
                            elevationFt: 0)
        #expect(finder.nearest(to: state, airports: [water]).isEmpty)
        #expect(finder.nearest(to: state, airports: [water], filter: .init(includeWaterAerodromes: true)).count == 1)
    }

    @Test func runwayFilters() {
        let state = F.state(overBrussels)
        let long = finder.nearest(to: state, airports: F.airports, filter: .init(minimumRunwayLengthM: 800))
        #expect(long.map(\.ident) == ["EBBR", "EBAW", "EBCI", "EBLG", "EBKT", "EBOS"])
        let paved = finder.nearest(to: state, airports: F.airports, filter: .init(pavedOnly: true))
        #expect(!paved.map(\.ident).contains("EBGB"))
        #expect(paved.map(\.ident).contains("EBSP"))
        // Unknown runway length.
        let unknown = Airport(id: "XUNK", name: "Farm strip", type: .ulm, coordinate: Coordinate(50.91, 4.41), elevationFt: 50,
                              runways: [Runway(designator: "09/27", lengthM: nil, surface: .grass)])
        #expect(finder.nearest(to: state, airports: [unknown], filter: .init(minimumRunwayLengthM: 400)).isEmpty)
        #expect(finder.nearest(to: state, airports: [unknown],
                               filter: .init(minimumRunwayLengthM: 400, includeUnknownRunwayLength: true)).count == 1)
        #expect(finder.nearest(to: state, airports: [unknown]).first?.runwayText == "09/27 grass")
        let noRunways = Airport(id: "XNONE", name: "No runway data", type: .airfield, coordinate: Coordinate(50.91, 4.41),
                                elevationFt: 50)
        #expect(finder.nearest(to: state, airports: [noRunways], filter: .init(pavedOnly: true)).isEmpty)
        #expect(finder.nearest(to: state, airports: [noRunways]).count == 1)
    }

    @Test func distanceAndCountLimits() {
        let state = F.state(overBrussels)
        #expect(finder.nearest(to: state, airports: F.airports, filter: .init(maximumDistanceNM: 5)).map(\.ident) == ["EBGB", "EBBR"])
        #expect(finder.nearest(to: state, airports: F.airports, filter: .init(maximumCount: 1)).map(\.ident) == ["EBGB"])
        #expect(finder.nearest(to: state, airports: F.airports, filter: .init(maximumCount: -3)).isEmpty)
    }

    @Test func defaultSpeedOnTheGround() throws {
        let list = finder.nearest(to: F.state(overBrussels, alt: 100, gs: 3, trk: nil), airports: [F.ebgb])
        let c = try #require(list.first)
        #expect(c.usesDefaultSpeed)
        #expect(c.speedUsedKt == 90)
        #expect(near(c.eteSeconds, c.distanceNM / 90 * 3600, 1e-9))
    }

    @Test func windCorrectedETEWithTrueAirspeed() throws {
        // EBAW exactly 0.1° (6.0041 NM) due north; TAS 100 kt into a 20 kt northerly → GS 80 kt.
        let south = Coordinate(F.ebaw.coordinate.latitude - 0.1, F.ebaw.coordinate.longitude)
        let c = try #require(finder.nearest(to: F.state(south, gs: 120, trk: 0), airports: [F.ebaw], trueAirspeedKt: 100,
                                            windAloft: Wind(directionTrue: 360, speedKt: 20)).first)
        #expect(near(c.speedUsedKt, 80, 1e-9))
        #expect(near(c.eteSeconds, 0.1 * nmPerDegreeLatitude / 80 * 3600, 1e-6))
        #expect(!c.usesDefaultSpeed)
        // A wind the aircraft cannot fly into falls back to the current GS.
        let gale = try #require(finder.nearest(to: F.state(south, gs: 120, trk: 0), airports: [F.ebaw], trueAirspeedKt: 50,
                                               windAloft: Wind(directionTrue: 360, speedKt: 60)).first)
        #expect(gale.speedUsedKt == 120)
    }

    @Test func glideReachability() {
        let glide = NearestAirportFinder.GlideInput(
            calculator: GlideRangeCalculator(configuration: .init(bestGlideTASKt: 65, glideRatio: 9, safetyHeightFt: 1000)))
        let list = finder.nearest(to: F.state(overBrussels, alt: 4000, gs: 90, trk: 0), airports: F.airports, glide: glide)
        #expect(list.map(\.isWithinGlide).prefix(3) == [true, true, false])
        // EBGB 2.93 NM: 162.4 s at 65 kt → 1979 ft lost → arrive 1972 ft above the 49 ft field.
        #expect(near(list.first?.glideReach?.arrivalHeightFt, 4000 - 731.384271 * (2.9317 / 65 * 60) - 49, 2))
        // No altitude → no glide evaluation.
        let noAltitude = finder.nearest(to: F.state(overBrussels, alt: nil), airports: [F.ebgb], glide: glide)
        #expect(noAltitude.first?.glideReach == nil)
    }

    @Test func suggestedRunwayForTheSurfaceWind() throws {
        // EBAW 11 (112°T) / 29 (292°T), wind 270°/15: runway 29, headwind 15·cos 22° = 13.91 kt,
        // crosswind 15·sin(−22°) = −5.62 kt (from the left).
        let c = try #require(finder.nearest(to: F.state(overBrussels), airports: [F.ebaw],
                                            surfaceWind: Wind(directionTrue: 270, speedKt: 15)).first)
        #expect(c.suggestedRunwayEnd?.ident == "29")
        #expect(near(c.headwindKt, 13.907, 1e-3))
        #expect(near(c.crosswindKt, -5.619, 1e-3))
        // Designator-only ends: 07 → 070°M → 072°T with 2° E variation.
        let field = Airport(id: "XDES", name: "Designator field", type: .airfield, coordinate: Coordinate(50.95, 4.45),
                            elevationFt: 60,
                            runways: [Runway(designator: "07/25", lengthM: 700, surface: .grass,
                                             ends: [RunwayEnd(ident: "07"), RunwayEnd(ident: "25")])])
        let d = try #require(finder.nearest(to: F.state(overBrussels), airports: [field],
                                            surfaceWind: Wind(directionTrue: 252, speedKt: 10)).first)
        #expect(d.suggestedRunwayEnd?.ident == "25")
        #expect(near(d.headwindKt, 10, 1e-9))
        #expect(near(d.crosswindKt, 0, 1e-9))
    }

    @Test func invalidInputIsSkipped() {
        #expect(finder.nearest(to: F.state(Coordinate(.nan, 4)), airports: F.airports).isEmpty)
        let broken = Airport(id: "XBAD", name: "Bad", type: .airfield, coordinate: Coordinate(123, 4), elevationFt: 0)
        #expect(finder.nearest(to: F.state(overBrussels), airports: [broken]).isEmpty)
        #expect(finder.nearest(to: F.state(overBrussels), airports: []).isEmpty)
        // Overhead an aerodrome.
        let overhead = finder.nearest(to: F.state(F.ebgb.coordinate), airports: [F.ebgb])
        #expect(overhead.first?.distanceNM == 0)
        #expect(overhead.first?.eteSeconds == 0)
    }

    @Test func filterDecodesLeniently() throws {
        let json = #"{"minimumRunwayLengthM": 600, "pavedOnly": "yes", "maximumCount": "many"}"#
        let f = try JSONDecoder().decode(NearestAirportFinder.Filter.self, from: Data(json.utf8))
        #expect(f.minimumRunwayLengthM == 600)
        #expect(f.pavedOnly == false)
        #expect(f.maximumCount == 25)
        let round = try JSONDecoder().decode(NearestAirportFinder.Filter.self, from: JSONEncoder().encode(f))
        #expect(round == f)
    }
}
