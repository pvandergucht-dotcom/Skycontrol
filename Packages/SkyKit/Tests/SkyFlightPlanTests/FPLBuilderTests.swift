import Foundation
import Testing
import SkyCore
@testable import SkyFlightPlan

@Suite struct FPLBuilderTests {
    func build(_ route: Route = FPLFixtures.ebawKokEbkt, aircraft: AircraftProfile = FPLFixtures.c172,
               options: ICAOFlightPlanBuilder.Options = .init(), eet: TimeInterval = 2100, persons: Int? = 2,
               pilot: String = "Dupont", times: [TimeInterval]? = nil,
               firs: [FPLFIRBoundary] = []) -> ICAOFlightPlanBuilder.Output {
        ICAOFlightPlanBuilder(options: options).build(route: route, aircraft: aircraft, eobt: FPLFixtures.eobt,
                                                      totalEETSeconds: eet, personsOnBoard: persons, pilotInCommand: pilot,
                                                      elapsedSecondsAtWaypoints: times, firBoundaries: firs)
    }

    @Test func producesTheSpecificationExampleExactly() throws {
        let output = build()
        #expect(output.plan.message() == FPLFixtures.exampleMessage)
        #expect(output.firCrossings.isEmpty)
        #expect(output.notes.contains { $0.contains("No FIR boundary data") })
        #expect(output.notes.contains { $0.hasPrefix("Endurance 4:30 = (139 L − 4 L taxi) ÷ 30.0 L/h") })
        // Round trip through the parser.
        let parsed = try ICAOFlightPlan.parse(output.plan.message())
        #expect(parsed.message() == FPLFixtures.exampleMessage)
        #expect(parsed.supplementary.endurance == FPLDuration(hours: 4, minutes: 30))
        // And the validator is happy (the day before).
        let report = output.plan.validate(options: .init(referenceDate: FPLFixtures.date(2026, 12, 14, 12, 0)))
        #expect(report.isFileable && report.warnings.isEmpty)
    }

    @Test func firEstimatesFromBoundaries() throws {
        let route = Route(waypoints: [.airport(FPLFixtures.ebaw), FPLFixtures.point(51.45, 4.0, "WPT"), .airport(FPLFixtures.ehmz)])
        let output = build(route, eet: 1800, firs: FPLFixtures.syntheticBoundaries)
        let crossing = try #require(output.firCrossings.first)
        #expect(output.firCrossings.count == 1 && crossing.firIdentifier == "EHAA")
        #expect(output.plan.otherInformation(.eet) == crossing.text)
        #expect(output.plan.message().contains("-DOF/261215 REG/OOABC EET/EHAA"))
        #expect(output.notes.contains { $0.hasPrefix("FIR boundary estimates: EHAA at ") })
        // Waypoint times take precedence over proportional distribution.
        let timed = build(route, eet: 1800, times: [0, 600, 1800], firs: FPLFixtures.syntheticBoundaries)
        let t = try #require(timed.firCrossings.first)
        #expect(t.elapsedSeconds > 600 && t.elapsedSeconds < 1800)
        // A mismatched time list falls back to the total EET with a note.
        let fallback = build(route, eet: 1800, times: [0, 600], firs: FPLFixtures.syntheticBoundaries)
        #expect(fallback.firCrossings == output.firCrossings)
        #expect(fallback.notes.contains { $0.contains("do not match the route") })
        // Disabled.
        let none = build(route, options: .init(includeFIREstimates: false), eet: 1800, firs: FPLFixtures.syntheticBoundaries)
        #expect(none.firCrossings.isEmpty && none.plan.otherInformation(.eet) == nil)
    }

    @Test func aerodromesWithoutLocationIndicator() {
        let route = Route(waypoints: [FPLFixtures.ulmField, .navaid(FPLFixtures.kok), .airport(FPLFixtures.ebkt)],
                          alternates: [FPLFixtures.point(50.95, 3.1, "FIELD")])
        let output = build(route)
        let plan = output.plan
        let pos = CoordinateFormat.icaoMinutes(FPLFixtures.ulmField.coordinate)
        #expect(plan.departureAerodrome == "ZZZZ")
        #expect(plan.otherInformation(.dep) == "MOORSELE ULM \(pos)")
        #expect(plan.alternateAerodromes == ["ZZZZ"])
        #expect(plan.otherInformation(.altn) == CoordinateFormat.icaoMinutes(Coordinate(50.95, 3.1)))
        #expect(output.notes.contains { $0.contains("DEP/MOORSELE ULM") })
        #expect(!plan.validate().contains(.departureZZZZWithoutDEP))
        // Names can be left out.
        let bare = build(route, options: .init(includeNamesForZZZZ: false))
        #expect(bare.plan.otherInformation(.dep) == pos)
    }

    @Test func unlistedAircraftType() {
        var aircraft = FPLFixtures.c172
        aircraft.icaoType = ""
        aircraft.model = "Savannah S"
        let plan = build(aircraft: aircraft).plan
        #expect(plan.aircraftType == "ZZZZ" && plan.otherInformation(.typ) == "SAVANNAH S")
        #expect(plan.hasUnlistedAircraftType)
        #expect(plan.item9Text == "ZZZZ/L")
        aircraft.model = ""
        let output = build(aircraft: aircraft)
        #expect(output.plan.otherInformation(.typ) == nil)
        #expect(output.notes.contains { $0.contains("enter the type in TYP/") })
        #expect(output.plan.validate().contains(.aircraftTypeZZZZWithoutTYP))
    }

    @Test func routeAltitudesAndLevelChanges() {
        var kok = RouteWaypoint.navaid(FPLFixtures.kok)
        kok.legAltitudeFt = 3500
        var hul = RouteWaypoint.navaid(FPLFixtures.hul)
        hul.legAltitudeFt = 5500
        var ebaw = RouteWaypoint.airport(FPLFixtures.ebaw)
        ebaw.legAltitudeFt = 2500
        let route = Route(waypoints: [ebaw, kok, hul, .airport(FPLFixtures.ebkt)])
        let plan = build(route, options: .init(levelMode: .routeAltitudes)).plan
        #expect(plan.cruisingLevel == .altitude(hundredsOfFeet: 25))
        #expect(plan.route == "DCT KOK/N0105A035 DCT HUL/N0105F055 DCT")
        #expect(plan.item15Text == "N0105A025 DCT KOK/N0105A035 DCT HUL/N0105F055 DCT")
        #expect(!plan.validate().contains(.routeInvalidToken))
        let flat = build(route, options: .init(levelMode: .routeAltitudes, includeLevelChanges: false)).plan
        #expect(flat.route == "DCT KOK DCT HUL DCT")
        let fixed = build(route, options: .init(levelMode: .fixed(.altitude(hundredsOfFeet: 20)))).plan
        #expect(fixed.item15Text == "N0105A020 DCT KOK DCT HUL DCT")
        // Same level as before: no change element.
        kok.legAltitudeFt = 2500
        let same = build(Route(waypoints: [ebaw, kok, .airport(FPLFixtures.ebkt)]), options: .init(levelMode: .routeAltitudes)).plan
        #expect(same.route == "DCT KOK DCT")
    }

    @Test func pointNotations() {
        let vrp = ReportingPoint(id: "EBAW-N", ident: "N", name: "November", coordinate: Coordinate(51.25, 4.45), airportICAO: "EBAW")
        let route = Route(waypoints: [.airport(FPLFixtures.ebaw), .reportingPoint(vrp), .navaid(FPLFixtures.kok),
                                      .airport(FPLFixtures.ebgb), .airport(FPLFixtures.ebkt)])
        let n = CoordinateFormat.icaoMinutes(vrp.coordinate)
        let k = CoordinateFormat.icaoMinutes(FPLFixtures.kok.coordinate)
        let g = CoordinateFormat.icaoMinutes(FPLFixtures.ebgb.coordinate)
        #expect(build(route).plan.route == "DCT \(n) DCT KOK DCT \(g) DCT")
        #expect(build(route, options: .init(pointNotation: .identifiers)).plan.route == "DCT \(n) DCT KOK DCT EBGB DCT")
        #expect(build(route, options: .init(pointNotation: .coordinates)).plan.route == "DCT \(n) DCT \(k) DCT \(g) DCT")
        // Repeated consecutive points are written once.
        let repeated = Route(waypoints: [.airport(FPLFixtures.ebaw), .navaid(FPLFixtures.kok), .navaid(FPLFixtures.kok),
                                         .airport(FPLFixtures.ebkt)])
        #expect(build(repeated).plan.route == "DCT KOK DCT")
        // Direct route.
        let direct = Route(waypoints: [.airport(FPLFixtures.ebaw), .airport(FPLFixtures.ebkt)])
        #expect(build(direct).plan.route == "DCT")
    }

    @Test func enduranceAndPersons() {
        #expect(build(options: .init(fuelOnBoardL: 100)).plan.supplementary.endurance == FPLDuration(totalMinutes: 192))
        let capped = build(options: .init(fuelOnBoardL: 500))
        #expect(capped.plan.supplementary.endurance == FPLDuration(hours: 4, minutes: 30))
        #expect(capped.notes.contains { $0.contains("exceeds the usable capacity") })
        #expect(build(options: .init(enduranceOverride: FPLDuration(hours: 3, minutes: 0))).plan.supplementary.endurance?.hhmm == "0300")
        var thirsty = FPLFixtures.c172
        thirsty.performance.cruiseFuelLph = 0
        let unknown = build(aircraft: thirsty)
        #expect(unknown.plan.supplementary.endurance == nil)
        #expect(unknown.notes.contains { $0.contains("enter the endurance") })
        let tbn = build(persons: nil).plan
        #expect(tbn.supplementary.personsOnBoard == .toBeNotified)
        #expect(tbn.item19Text.contains("P/TBN"))
    }

    @Test func optionsAndExtras() {
        var aircraft = FPLFixtures.c172
        aircraft.equipment.pbn = "B2"
        aircraft.equipment.comNav = "SDFGRY"
        aircraft.equipment.item18Extras = "NAV/SBAS RMK/TOW"
        aircraft.equipment.survivalEquipment = "M"
        aircraft.equipment.jackets = "LF"
        aircraft.equipment.dinghyCount = 1
        aircraft.equipment.dinghyCapacity = 4
        aircraft.equipment.dinghyCovered = true
        aircraft.equipment.dinghyColour = "orange"
        let options = ICAOFlightPlanBuilder.Options(
            flightType: .other, aircraftIdentification: "bel-01", numberOfAircraft: 2, speedInKilometresPerHour: true,
            includeRegistration: true, specialHandling: ["hosp", ""], operatorName: "Aéroclub (Antwerp)",
            aircraftAddressHex: "44a1b2", remarks: "Training / circuits", additionalOtherInformation: [FPLItem18Entry(.rmk, "PPR OK")],
            supplementaryRemarks: "Pilot mobile 0470")
        let plan = build(aircraft: aircraft, options: options).plan
        #expect(plan.item7Text == "BEL01")
        #expect(plan.item8Text == "VX")
        #expect(plan.item9Text == "2C172/L")
        #expect(plan.cruisingSpeed == .kilometresPerHour(194))
        #expect(plan.item18Text == "STS/HOSP PBN/B2 NAV/SBAS DOF/261215 REG/OOABC CODE/44A1B2 OPR/AEROCLUB ANTWERP RMK/TOW TRAINING CIRCUITS PPR OK")
        #expect(plan.item19Text == "E/0430 P/2 R/VE S/M J/LF D/1 4 C ORANGE A/WHITE BLUE N/PILOT MOBILE 0470 C/DUPONT")
        let noExtras = build(options: .init(includeDateOfFlight: false, includeRegistration: false)).plan
        #expect(noExtras.item18Text == "0")
    }

    @Test func alternatesAndDegenerateRoutes() {
        var route = FPLFixtures.ebawKokEbkt
        route.alternates = [.airport(FPLFixtures.ebos), .airport(FPLFixtures.eblg), .airport(FPLFixtures.ebci)]
        let output = build(route)
        #expect(output.plan.alternateAerodromes == ["EBOS", "EBLG"])
        #expect(output.notes.contains { $0.contains("EBCI was left out") })

        let empty = build(Route())
        #expect(empty.plan.departureAerodrome.isEmpty && empty.plan.destinationAerodrome.isEmpty)
        #expect(empty.plan.route == "DCT")
        #expect(empty.notes.contains { $0.contains("no waypoints") })
        #expect(empty.plan.validate().contains(.departureMissing))

        let single = build(Route(waypoints: [.airport(FPLFixtures.ebaw)]))
        #expect(single.plan.departureAerodrome == "EBAW" && single.plan.destinationAerodrome.isEmpty)
        #expect(single.notes.contains { $0.contains("single waypoint") })

        let badEET = build(eet: .nan)
        #expect(badEET.plan.totalEET == .zero)
        #expect(badEET.notes.contains { $0.contains("total EET was invalid") })
        #expect(build(eet: 2129).plan.totalEET.hhmm == "0035")
        #expect(build(eet: 2131).plan.totalEET.hhmm == "0036")
    }
}
