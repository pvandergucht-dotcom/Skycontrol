import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

/// Diversion from overhead Vilvoorde (50.95 N, 4.45 E), C172 at 105 kt / 30 L/h.
/// Approximate distances: EBGB 2.2, EBBR 3.2, EBAW 14.4, EBCI 29.5, EBLG 42, EBKT 47.7, EBSP 55, EBOS 60 NM.
@Suite struct DiversionTests {
    let position = Coordinate(50.95, 4.45)
    let planner = DiversionPlanner(magneticModel: FixedMagneticModel(2))
    let military = Airport(id: "EBBE", icao: "EBBE", name: "Beauvechain", type: .military,
                           coordinate: Coordinate(50.7586, 4.7683), elevationFt: 370,
                           runways: [Runway(designator: "04L/22R", lengthM: 3070, surface: .concrete)])
    var airports: [Airport] {
        [Fixtures.ebkt, Fixtures.ebci, Fixtures.ebaw, Fixtures.ebbr, Fixtures.ebgb, Fixtures.eblg, Fixtures.ebsp, Fixtures.ebos,
         Fixtures.closedField, military]
    }

    func candidates(_ p: DiversionPlanner? = nil, time: Date = Fixtures.summerMorning, fuel: Double? = nil,
                    wind: (any WindProvider)? = nil, surfaceWind: ((Airport) -> Wind?)? = nil) -> [DiversionCandidate] {
        (p ?? planner).candidates(from: position, altitudeFt: 2000, time: time, aircraft: Fixtures.c172, fuelOnBoardL: fuel,
                                  windProvider: wind, airports: airports, surfaceWind: surfaceWind)
    }

    @Test func calmCandidatesSortedByTime() throws {
        let list = candidates()
        #expect(list.map(\.airport.id) == ["EBGB", "EBBR", "EBAW", "EBBE", "EBCI", "EBLG", "EBKT"])
        let gb = list[0]
        #expect(gb.distanceNM > 2.0 && gb.distanceNM < 2.4)
        #expect(approx(gb.groundSpeedKt, 105, 1e-9) && approx(gb.timeSeconds, gb.distanceNM / 105 * 3600, 1e-6))
        #expect(approx(gb.fuelRequiredL, gb.distanceNM / 105 * 30, 1e-9))
        #expect(gb.fuelRemainingL == nil && gb.reserveCovered == nil)
        #expect(approx(gb.magneticCourse, Geodesy.normalize(gb.trueCourse - 2), 1e-9))
        #expect(approx(gb.magneticHeading, gb.magneticCourse, 1e-9)) // calm: no correction
        #expect(gb.eta == Fixtures.summerMorning.addingTimeInterval(gb.timeSeconds))
        #expect(gb.remarks.contains("PPR") && gb.remarks.contains("RADIO 122.105"))
        #expect(gb.isRecommended && !gb.arrivalIsNight)
        #expect(gb.summary.hasPrefix("EBGB 2.2 NM MH "))
        let aw = try #require(list.first { $0.airport.id == "EBAW" })
        #expect(aw.remarks.contains("Customs") && aw.remarks.contains("TWR 119.705"))
        #expect(aw.distanceNM > 14 && aw.distanceNM < 14.8)
        #expect(aw.trueCourse < 5 || aw.trueCourse > 355) // almost due north
        #expect(list.first { $0.airport.id == "EBBE" }?.remarks.contains("Military") == true)

        // Fewer candidates, shorter range, no military.
        let limited = DiversionPlanner(options: .init(maximumDistanceNM: 20, maximumCandidates: 2, includeMilitary: false),
                                       magneticModel: FixedMagneticModel(2))
        #expect(candidates(limited).map(\.airport.id) == ["EBGB", "EBBR"])
        let noMil = DiversionPlanner(options: .init(includeMilitary: false), magneticModel: FixedMagneticModel(2))
        #expect(!candidates(noMil).contains { $0.airport.id == "EBBE" })
    }

    @Test func runwayRequirements() throws {
        let long = DiversionPlanner(options: .init(minimumRunwayLengthM: 800), magneticModel: FixedMagneticModel(2))
        let gb = try #require(candidates(long).first)
        #expect(gb.airport.id == "EBGB" && !gb.runway.meetsMinimumLength && !gb.isRecommended)
        #expect(candidates(long).first { $0.airport.id == "EBBR" }?.isRecommended == true)

        let paved = DiversionPlanner(options: .init(allowUnpavedRunways: false), magneticModel: FixedMagneticModel(2))
        let gb2 = try #require(candidates(paved).first)
        #expect(!gb2.runway.surfaceAcceptable && !gb2.runway.isSuitable)

        // Direct runway checks: the longest acceptable runway, LDA before length.
        let mixed = Airport(id: "XMIX", name: "Mixed", type: .airfield, coordinate: position, elevationFt: 100, runways: [
            Runway(designator: "08/26", lengthM: 900, surface: .grass),
            Runway(designator: "02/20", lengthM: 600, surface: .asphalt),
        ])
        let any = DiversionPlanner(options: .init(minimumRunwayLengthM: 800)).runwaySuitability(mixed)
        #expect(any.bestRunway?.designator == "08/26" && any.meetsMinimumLength && any.isSuitable)
        let hard = DiversionPlanner(options: .init(minimumRunwayLengthM: 800, allowUnpavedRunways: false)).runwaySuitability(mixed)
        #expect(hard.bestRunway?.designator == "02/20" && !hard.meetsMinimumLength && hard.surfaceAcceptable)
        let displaced = Airport(id: "XLDA", name: "LDA", type: .airfield, coordinate: position, elevationFt: 100, runways: [
            Runway(designator: "09/27", lengthM: 1510, surface: .asphalt,
                   ends: [RunwayEnd(ident: "09", trueHeading: 90, ldaM: 1400), RunwayEnd(ident: "27", trueHeading: 270, ldaM: 1300)]),
        ])
        #expect(planner.runwaySuitability(displaced).availableLengthM == 1400)
        let seaplane = Airport(id: "XWTR", name: "Lake", type: .airfield, coordinate: position, elevationFt: 100,
                               runways: [Runway(designator: "WTR", lengthM: 2000, surface: .water)])
        #expect(!planner.runwaySuitability(seaplane).surfaceAcceptable)
        let none = planner.runwaySuitability(Airport(id: "XNON", name: "None", type: .airfield, coordinate: position, elevationFt: 100))
        #expect(none.bestRunway == nil && !none.isSuitable && none.summary == "No runway data")
    }

    @Test func surfaceWindPicksTheRunwayEnd() throws {
        let list = candidates(surfaceWind: { $0.id == "EBAW" ? Wind(directionTrue: 290, speedKt: 15) : nil })
        let aw = try #require(list.first { $0.airport.id == "EBAW" })
        #expect(aw.runway.bestEndIdent == "29")
        #expect(approx(aw.runway.headwindKt ?? 0, 15 * cos(2 * .pi / 180), 1e-6))
        #expect(approx(aw.runway.crosswindKt ?? 0, 15 * sin(2 * .pi / 180), 1e-6))
        #expect(aw.runway.summary == "11/29 1510 m asphalt · RWY 29 HW 15 XW 1 kt")
        // Without wind no end is chosen.
        #expect(list.first { $0.airport.id == "EBBR" }?.runway.bestEndIdent == nil)
    }

    @Test func windChangesTheOrder() throws {
        // 60 kt from the east: Kortrijk (west, tailwind) becomes quicker than Liège (east, headwind).
        let east = candidates(wind: ConstantWindProvider(Wind(directionTrue: 90, speedKt: 60)))
        let ids = east.map(\.airport.id)
        let kt = try #require(ids.firstIndex(of: "EBKT")), lg = try #require(ids.firstIndex(of: "EBLG"))
        #expect(kt < lg)
        let ebkt = east[kt]
        #expect(ebkt.groundSpeedKt > 150 && ebkt.wind.speedKt == 60)

        // 20 kt from the west on the way south to Charleroi (TC ≈ 180°): WCA ≈ +11°, GS ≈ 103 kt.
        let west = candidates(wind: ConstantWindProvider(Wind(directionTrue: 270, speedKt: 20)))
        let ci = try #require(west.first { $0.airport.id == "EBCI" })
        #expect(abs(ci.trueCourse - 180) < 1.5)
        #expect(ci.groundSpeedKt > 102.4 && ci.groundSpeedKt < 103.6)
        #expect(approx(Geodesy.angleDifference(ci.magneticCourse, ci.magneticHeading), 11, 0.6))

        // 150 kt from the east: Liège cannot be reached and goes to the end of the list.
        let storm = candidates(wind: ConstantWindProvider(Wind(directionTrue: 90, speedKt: 150)))
        #expect(storm.last?.airport.id == "EBLG" && storm.last?.isFlyable == false && storm.last?.isRecommended == false)
        // Garbage wind is treated as calm.
        #expect(candidates(wind: BrokenWindProvider()).map(\.airport.id) == candidates().map(\.airport.id))
    }

    @Test func fuelReserve() {
        // 25 L on board, 15 L final reserve (30 min at 30 L/h): Liège (≈12 L) and Kortrijk (≈13.6 L) are too far.
        let list = candidates(fuel: 25)
        for c in list {
            #expect(approx(c.fuelRemainingL ?? 0, 25 - c.fuelRequiredL, 1e-9))
            #expect(c.reserveCovered == (25 - c.fuelRequiredL >= 15))
        }
        #expect(list.filter { $0.reserveCovered == false }.map(\.airport.id) == ["EBLG", "EBKT"])
        #expect(list.first { $0.airport.id == "EBKT" }?.isRecommended == false)
    }

    @Test func nightAndClosedFields() throws {
        // 15 December 17:00Z is after civil dusk in Belgium.
        let night = candidates(time: Fixtures.date(2026, 12, 15, 17, 0))
        #expect(night.allSatisfy { $0.arrivalIsNight && !$0.isRecommended })
        #expect(night.allSatisfy { ($0.minutesBeforeCivilDusk ?? 0) < 0 })
        let day = candidates(time: Fixtures.date(2026, 12, 15, 14, 0))
        let gb = try #require(day.first)
        #expect(!gb.arrivalIsNight && (gb.minutesBeforeCivilDusk ?? 0) > 120)

        let withClosed = DiversionPlanner(options: .init(includeClosed: true), magneticModel: FixedMagneticModel(2))
        let closed = try #require(candidates(withClosed).first)
        #expect(closed.airport.id == "XXCL" && closed.remarks.first == "CLOSED" && !closed.isRecommended)
    }

    @Test func degenerateInput() {
        #expect(planner.candidates(from: Coordinate(latitude: .nan, longitude: 4), altitudeFt: 2000, time: Fixtures.summerMorning,
                                   trueAirspeedKt: 105, fuelBurnLph: 30, airports: airports).isEmpty)
        // Zero TAS: nothing is flyable except an aerodrome right below.
        let overhead = Airport(id: "HERE", name: "Here", type: .airfield, coordinate: position, elevationFt: 100)
        let list = planner.candidates(from: position, altitudeFt: 2000, time: Fixtures.summerMorning, trueAirspeedKt: 0,
                                      fuelBurnLph: .nan, airports: [Fixtures.ebgb, overhead])
        #expect(list.map(\.airport.id) == ["HERE", "EBGB"])
        #expect(list[0].isFlyable && list[0].timeSeconds == 0 && list[0].fuelRequiredL == 0)
        #expect(!list[1].isFlyable && list[1].timeSeconds.isFinite)
        #expect(planner.candidates(from: position, altitudeFt: 2000, time: Fixtures.summerMorning, trueAirspeedKt: 105,
                                   fuelBurnLph: 30, airports: []).isEmpty)
    }
}
