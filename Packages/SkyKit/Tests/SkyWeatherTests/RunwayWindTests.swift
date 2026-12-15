import Foundation
import Testing
import SkyCore
@testable import SkyWeather

/// Runway layouts for tests. True headings are illustrative (close to, but not taken from,
/// the AIP) — the maths is what is under test.
enum TestRunways {
    /// EBBR 07L/25R, 07R/25L, 01/19 with true headings.
    static let brussels: [RunwayEnd] = [
        RunwayEnd(ident: "07L", trueHeading: 65), RunwayEnd(ident: "25R", trueHeading: 245),
        RunwayEnd(ident: "07R", trueHeading: 65), RunwayEnd(ident: "25L", trueHeading: 245),
        RunwayEnd(ident: "01", trueHeading: 15), RunwayEnd(ident: "19", trueHeading: 195),
    ]
    /// EBAW 11/29 without true headings (designator-derived).
    static let antwerp: [RunwayEnd] = [RunwayEnd(ident: "11"), RunwayEnd(ident: "29")]
    /// EBGB (Grimbergen) 01/19 grass.
    static let grimbergen: [RunwayEnd] = [RunwayEnd(ident: "01", trueHeading: 12), RunwayEnd(ident: "19", trueHeading: 192)]
}

@Suite struct RunwayWindTests {
    @Test func brusselsWesterly() throws {
        let a = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 240, speedKt: 15, gustKt: 25), runwayEnds: TestRunways.brussels)
        #expect(a.components.count == 6)
        let best = try #require(a.best)
        #expect(best.runwayIdent == "25R")
        #expect(approx(best.headwindKt, 14.94, 0.01))
        #expect(approx(best.crosswindKt, 1.31, 0.01))
        #expect(best.crosswindSide == .left)
        #expect(approx(best.gustHeadwindKt, 24.90, 0.01))
        #expect(approx(best.gustCrosswindKt, 2.18, 0.01))
        #expect(!best.isTailwind)
        let opposite = try #require(a.components.first { $0.runwayIdent == "07L" })
        #expect(opposite.isTailwind)
        #expect(approx(opposite.tailwindKt, 14.94, 0.01))
        #expect(opposite.crosswindSide == .right)
        #expect(approx(opposite.maximumTailwindKt, 24.90, 0.01))
        #expect(a.ranked.first?.headwindKt == a.ranked[1].headwindKt) // 25R and 25L are parallel
        #expect(a.ranked.last?.isTailwind == true)
        #expect(best.summary == "RWY 25R: headwind 15 kt, crosswind 1 kt from the left (gusts: headwind 25 kt, crosswind 2 kt)")
    }

    @Test func crosswindSidesAndWrapAround() {
        let rw = [RunwayEnd(ident: "36", trueHeading: 0), RunwayEnd(ident: "18", trueHeading: 180)]
        let east = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 90, speedKt: 10), runwayEnds: rw)
        let r36 = east.components[0], r18 = east.components[1]
        #expect(abs(r36.headwindKt) < 1e-9 && approx(r36.crosswindKt, 10) && r36.crosswindSide == .right)
        #expect(approx(r18.crosswindKt, 10) && r18.crosswindSide == .left)

        let wrap = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 350, speedKt: 10),
                                      runwayEnds: [RunwayEnd(ident: "01", trueHeading: 10)])
        #expect(approx(wrap.components[0].headwindKt, 9.40, 0.01))
        #expect(approx(wrap.components[0].crosswindKt, 3.42, 0.01))
        #expect(wrap.components[0].crosswindSide == .left)

        let wrap2 = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 10, speedKt: 10),
                                       runwayEnds: [RunwayEnd(ident: "35", trueHeading: 350)])
        #expect(wrap2.components[0].crosswindSide == .right)
        #expect(approx(wrap2.components[0].headwindKt, 9.40, 0.01))

        let straight = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 360, speedKt: 12),
                                          runwayEnds: [RunwayEnd(ident: "36", trueHeading: 360)])
        #expect(approx(straight.components[0].headwindKt, 12) && straight.components[0].crosswindSide == .none)
        #expect(straight.components[0].summary == "RWY 36: headwind 12 kt, no crosswind")
    }

    @Test func designatorWithVariation() throws {
        #expect(WeatherRunwayWindAnalysis.runwayHeadingTrue(for: RunwayEnd(ident: "29"), magneticVariation: 2) == 292)
        #expect(WeatherRunwayWindAnalysis.runwayHeadingTrue(for: RunwayEnd(ident: "29"), magneticVariation: -3) == 287)
        #expect(WeatherRunwayWindAnalysis.runwayHeadingTrue(for: RunwayEnd(ident: "36"), magneticVariation: 2) == 2)
        #expect(WeatherRunwayWindAnalysis.runwayHeadingTrue(for: RunwayEnd(ident: "01", trueHeading: 12), magneticVariation: 2) == 12)
        #expect(WeatherRunwayWindAnalysis.runwayHeadingTrue(for: RunwayEnd(ident: "XX"), magneticVariation: 2) == nil)
        let a = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 292, speedKt: 10), runwayEnds: TestRunways.antwerp,
                                   magneticVariation: 2)
        let best = try #require(a.best)
        #expect(best.runwayIdent == "29" && best.headingFromDesignator)
        #expect(approx(best.headwindKt, 10) && best.crosswindKt < 1e-9)
    }

    @Test func runwayEndsWithoutHeadingAreSkipped() {
        let a = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 240, speedKt: 10),
                                   runwayEnds: [RunwayEnd(ident: "H1"), RunwayEnd(ident: "24", trueHeading: 240)])
        #expect(a.components.map(\.runwayIdent) == ["24"])
        #expect(WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 240, speedKt: 10), runwayEnds: []).best == nil)
    }

    @Test func variableCalmAndSector() throws {
        let vrb = try #require(MetarWind(code: "VRB05KT"))
        let a = WeatherRunwayWindAnalysis(metarWind: vrb, runwayEnds: TestRunways.grimbergen)
        #expect(a.best == nil && !a.hasRunwayPreference)
        #expect(a.components.allSatisfy { $0.isDirectionVariable && $0.maximumCrosswindKt == 5 && $0.maximumTailwindKt == 5 })
        #expect(a.components[0].summary.contains("variable wind"))

        let calm = WeatherRunwayWindAnalysis(metarWind: try #require(MetarWind(code: "00000KT")), runwayEnds: TestRunways.grimbergen)
        #expect(calm.best == nil)
        #expect(calm.components.allSatisfy { $0.headwindKt == 0 && $0.crosswindKt == 0 })

        var sectorWind = try #require(MetarWind(code: "24010KT"))
        sectorWind.variableFromTrue = 210
        sectorWind.variableToTrue = 270
        let s = WeatherRunwayWindAnalysis(metarWind: sectorWind, runwayEnds: [RunwayEnd(ident: "24", trueHeading: 240)])
        let c = try #require(s.best)
        #expect(c.crosswindKt < 1e-9)
        #expect(approx(c.maximumCrosswindKt, 5, 0.01))
        #expect(c.maximumTailwindKt == 0)
        // Sector across north: 340V020 on runway 36.
        var north = try #require(MetarWind(code: "36010G20KT"))
        north.variableFromTrue = 340
        north.variableToTrue = 20
        let n = WeatherRunwayWindAnalysis(metarWind: north, runwayEnds: [RunwayEnd(ident: "36", trueHeading: 0)])
        #expect(approx(n.components[0].maximumCrosswindKt, 20 * sin(20 * Double.pi / 180), 0.01))
    }

    @Test func airportConvenience() throws {
        let ebgb = Airport(id: "EBGB", icao: "EBGB", name: "Grimbergen", type: .airfield,
                           coordinate: Coordinate(50.9486, 4.3925), elevationFt: 194,
                           runways: [Runway(designator: "01/19", lengthM: 650, surface: .grass, ends: TestRunways.grimbergen)])
        let a = WeatherRunwayWindAnalysis(metarWind: try #require(MetarWind(code: "20012KT")), airport: ebgb)
        #expect(a.best?.runwayIdent == "19")
    }

    @Test func staticComponents() {
        let c = WeatherRunwayWindAnalysis.components(windDirectionTrue: 300, speedKt: 20, runwayHeadingTrue: 270)
        #expect(approx(c.headwind, 17.32, 0.01))
        #expect(approx(c.crosswind, 10, 0.01)) // from the right
    }
}
