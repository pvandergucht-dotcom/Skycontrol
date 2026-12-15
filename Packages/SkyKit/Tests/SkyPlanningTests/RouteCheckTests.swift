import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

@Suite struct RouteCheckTests {
    let checker = RouteChecker(magneticModel: FixedMagneticModel(0))
    let calc = NavLogCalculator(aircraft: Fixtures.c172, magneticModel: FixedMagneticModel(0))

    func box(_ xMin: Double, _ xMax: Double, _ yMin: Double = -3, _ yMax: Double = 3) -> [Coordinate] {
        Fixtures.rectangle(center: Fixtures.origin, xMin: xMin, xMax: xMax, yMin: yMin, yMax: yMax)
    }

    var antwerpKortrijk: Route {
        Route(name: "EBAW-EBKT", waypoints: [
            RouteWaypoint(name: "Antwerp", identifier: "EBAW", kind: .airport, coordinate: Fixtures.ebaw.coordinate, elevationFt: 39),
            RouteWaypoint(name: "Kortrijk", identifier: "EBKT", kind: .airport, coordinate: Fixtures.ebkt.coordinate, elevationFt: 64),
        ], cruiseAltitudeFt: 2500)
    }

    @Test func plainDayTripIsClear() {
        let route = antwerpKortrijk
        let log = calc.calculate(route: route, departureTime: Fixtures.summerMorning)
        let fuel = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100)
        let daylight = RouteDaylightReport.make(route: route, navLog: log)
        let report = checker.check(route: route, aircraft: Fixtures.c172, navLog: log, fuelPlan: fuel, daylight: daylight,
                                   airports: [Fixtures.ebaw, Fixtures.ebkt])
        #expect(report.findings.isEmpty, "\(report.findings.map(\.title))")
        #expect(report.isClear && report.highestSeverity == nil)
    }

    @Test func routeStructure() {
        let empty = checker.check(route: Route())
        #expect(empty.contains(.routeIncomplete) && empty.highestSeverity == .warning && !empty.isClear)

        var route = Fixtures.eastRoute(legs: [10, 0.5, 10], cruise: 2500)
        route.waypoints.insert(route.waypoints[1], at: 1) // duplicate WP1
        let report = checker.check(route: route)
        let dup = report.findings(of: .duplicateWaypoint)
        #expect(dup.count == 1 && dup.first?.severity == .caution && dup.first?.legIndex == 1)
        #expect(dup.first?.title == "Duplicate waypoint WP1")
        let short = report.findings(of: .shortLeg)
        #expect(short.count == 1 && short.first?.severity == .info && short.first?.legIndex == 2)
    }

    @Test func cruisingLevels() throws {
        // Due east (MC 090), ground at sea level.
        let wrong = checker.check(route: Fixtures.eastRoute(legs: [40], cruise: 4000))
        let s = try #require(wrong.findings(of: .semicircularRule).first)
        #expect(s.severity == .caution && s.legIndex == 0)
        #expect(s.title == "Semicircular rule: DEP → DEST at 4000 ft")
        #expect(checker.check(route: Fixtures.eastRoute(legs: [40], cruise: 3500)).findings.isEmpty)
        // Below 3000 ft AGL the rule does not apply.
        #expect(checker.check(route: Fixtures.eastRoute(legs: [40], cruise: 2000)).findings.isEmpty)
        // Over 1500 ft terrain, 4000 ft is only 2500 ft AGL: not applicable.
        let high = Fixtures.eastRoute(legs: [40], cruise: 4000, depElevation: 1500, destElevation: 1600)
        #expect(!checker.check(route: high).contains(.semicircularRule))
        // The rule can be switched off.
        let off = RouteChecker(options: RouteCheckOptions(checkSemicircularRule: false), magneticModel: FixedMagneticModel(0))
        #expect(off.check(route: Fixtures.eastRoute(legs: [40], cruise: 4000)).findings.isEmpty)

        // Above the transition altitude: info for a whole flight level, caution otherwise.
        let fl55 = checker.check(route: Fixtures.eastRoute(legs: [40], cruise: 5500))
        let ta = try #require(fl55.findings(of: .aboveTransitionAltitude).first)
        #expect(ta.severity == .info && ta.detail.contains("FL055"))
        #expect(!fl55.contains(.semicircularRule) && fl55.isClear)
        let odd = checker.check(route: Fixtures.eastRoute(legs: [40], cruise: 5550))
        #expect(odd.findings(of: .aboveTransitionAltitude).first?.severity == .caution)

        // Service ceiling.
        var ac = Fixtures.c172
        ac.performance.serviceCeilingFt = 4000
        let ceiling = checker.check(route: Fixtures.eastRoute(legs: [40], cruise: 5500), aircraft: ac)
        #expect(ceiling.findings(of: .aboveServiceCeiling).first?.severity == .warning)
    }

    @Test func navLogFindings() throws {
        // 5 NM at 5500 ft: the climb cannot reach the planned altitude.
        let shortRoute = Fixtures.eastRoute(legs: [5], cruise: 5500)
        let shortLog = calc.calculate(route: shortRoute, departureTime: Fixtures.summerMorning)
        let r1 = checker.check(route: shortRoute, navLog: shortLog)
        #expect(r1.findings(of: .cruiseAltitudeNotReached).first?.severity == .info)
        // No cruise segment → the semicircular rule is not applied to that leg.
        #expect(!r1.contains(.semicircularRule))

        // 150 kt headwind: unflyable.
        let route = Fixtures.eastRoute(legs: [30], cruise: 2500)
        let stormy = NavLogCalculator(aircraft: Fixtures.c172, windProvider: ConstantWindProvider(Wind(directionTrue: 90, speedKt: 150)),
                                      magneticModel: FixedMagneticModel(0))
            .calculate(route: route, departureTime: Fixtures.summerMorning)
        let r2 = checker.check(route: route, navLog: stormy)
        #expect(r2.findings(of: .unflyableWind).first?.severity == .warning)

        // Endurance: 300 NM (≈ 2 h 55 min) with 60 L usable at 30 L/h (2 h).
        var ac = Fixtures.c172
        ac.fuel.usableL = 60
        let long = Fixtures.eastRoute(legs: [150, 150], cruise: 2500)
        let longLog = NavLogCalculator(aircraft: ac, magneticModel: FixedMagneticModel(0))
            .calculate(route: long, departureTime: Fixtures.summerMorning)
        let r3 = checker.check(route: long, aircraft: ac, navLog: longLog)
        let e = try #require(r3.findings(of: .enduranceExceeded).first)
        #expect(e.severity == .warning && e.detail.contains("2:00"))
        // Enough fuel: no finding.
        #expect(!checker.check(route: long, aircraft: Fixtures.c172, navLog: longLog).contains(.enduranceExceeded))
    }

    @Test func fuelFindings() throws {
        let route = antwerpKortrijk
        let log = calc.calculate(route: route, departureTime: Fixtures.summerMorning)
        let low = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 30)
        let r1 = checker.check(route: route, navLog: log, fuelPlan: low)
        let f = try #require(r1.findings(of: .fuelInsufficient).first)
        #expect(f.severity == .warning && f.detail.hasPrefix("INSUFFICIENT FUEL"))
        let full = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 200)
        let r2 = checker.check(route: route, navLog: log, fuelPlan: full)
        #expect(r2.findings(of: .fuelExceedsCapacity).first?.severity == .warning)
        #expect(!r2.contains(.fuelInsufficient))
    }

    @Test func airspaceFindingsFromTheBriefing() throws {
        let route = Fixtures.eastRoute(legs: [40], cruise: 2000)
        let airspaces = [
            Fixtures.airspace("EBP01", .prohibited, .unclassified, lower: .ground, upper: .feetMSL(3000), ring: box(2, 4)),
            Fixtures.airspace("EBR02", .restricted, .unclassified, lower: .ground, upper: .feetMSL(3000), ring: box(6, 8)),
            Fixtures.airspace("EBD03", .danger, .unclassified, lower: .ground, upper: .feetMSL(3000), ring: box(10, 12),
                              activation: AirspaceActivation(kind: .aup, schedule: "AUP/UUP")),
            Fixtures.airspace("EBXX TMA", .tma, .d, lower: .feetMSL(1500), upper: .flightLevel(55), ring: box(14, 18),
                              frequencies: [Frequency(mhz: 118.25, type: .approach, name: "Test Approach")]),
            Fixtures.airspace("EBXX RMZ", .rmz, .g, lower: .ground, upper: .feetMSL(3000), ring: box(20, 22)),
            Fixtures.airspace("EBXX CTR", .ctr, .d, lower: .ground, upper: .feetMSL(1500), ring: box(24, 26)), // overflown
            Fixtures.airspace("PARA", .parachuting, .unclassified, lower: .ground, upper: .flightLevel(100), ring: box(28, 30),
                              activation: .permanent),
            Fixtures.airspace("NOTAM1", .notam, .unclassified, lower: .ground, upper: .feetMSL(2500), ring: box(32, 34)),
        ]
        let briefing = RouteAirspaceBriefingBuilder().build(route: route, airspaces: airspaces)
        let report = checker.check(route: route, airspaceBriefing: briefing)
        #expect(report.findings(of: .airspaceProhibited).map(\.relatedID) == ["EBP01"])
        #expect(report.findings(of: .airspaceProhibited).first?.severity == .warning)
        let r = try #require(report.findings(of: .airspaceRestricted).first)
        #expect(r.relatedID == "EBR02" && r.severity == .warning && r.detail.contains("active H24"))
        let special = report.findings(of: .airspaceSpecialUse)
        #expect(special.map(\.relatedID) == ["EBD03", "PARA", "NOTAM1"])
        #expect(special[0].severity == .caution && special[0].detail.contains("Check activation (AUP/UUP)"))
        #expect(special[1].severity == .caution) // permanent, but a drop zone is not a "major" area
        #expect(special[2].detail.contains("Read the NOTAM"))
        let clearance = try #require(report.findings(of: .airspaceClearanceRequired).first)
        #expect(clearance.relatedID == "EBXX TMA" && clearance.detail.contains("Contact Test Approach on 118.250"))
        #expect(report.findings(of: .mandatoryZone).first?.severity == .info)
        #expect(!report.findings.contains { $0.relatedID == "EBXX CTR" })
        // Ordered by severity, then along the route.
        #expect(report.findings.first?.relatedID == "EBP01")
        #expect(report.warnings.map(\.relatedID) == ["EBP01", "EBR02"])
        #expect(report.cautions.count == 4 && report.infos.count == 1)

        // Without a briefing the vertical-profile conflicts are used.
        let profile = VerticalProfileBuilder().build(route: route, airspaces: airspaces)
        let fromProfile = checker.check(route: route, verticalProfile: profile)
        #expect(fromProfile.findings(of: .airspaceProhibited).count == 1)
        #expect(fromProfile.findings(of: .airspaceRestricted).first?.severity == .warning)
        #expect(fromProfile.findings(of: .airspaceClearanceRequired).first?.relatedID == "EBXX TMA")
        #expect(!fromProfile.contains(.mandatoryZone))
    }

    @Test func terrainAndMSA() throws {
        let route = Fixtures.eastRoute(legs: [20], cruise: 2500)
        let profile = VerticalProfileBuilder().build(route: route, elevationProvider: RidgeElevationProvider(origin: Fixtures.origin))
        let report = checker.check(route: route, verticalProfile: profile)
        let t = try #require(report.findings(of: .terrainClearance).first)
        #expect(t.severity == .warning && (t.distanceNM ?? 0) >= 12 - 1e-6)
        let msa = try #require(report.findings(of: .belowMinimumSafeAltitude).first)
        #expect(msa.severity == .caution && msa.detail.contains("3300 ft"))
    }

    @Test func daylightFindings() throws {
        let route = antwerpKortrijk
        let sunTimes = SunCalculator.sunTimes(on: Fixtures.date(2026, 12, 15, 12), at: Fixtures.ebkt.coordinate)
        let dusk = try #require(sunTimes.civilDusk)
        let sunset = try #require(sunTimes.sunset)
        let late = calc.calculate(route: route, departureTime: dusk.addingTimeInterval(-10 * 60))
        let r1 = checker.check(route: route, navLog: late, daylight: RouteDaylightReport.make(route: route, navLog: late))
        let n = try #require(r1.findings(of: .nightArrival).first)
        #expect(n.severity == .warning && n.title == "Arrival in EASA night")

        // Arrival ≈ 15 min before sunset: reported with the default 30 min margin, not with a 10 min margin.
        let tight = calc.calculate(route: route, departureTime: sunset.addingTimeInterval(-15 * 60 - 1800))
        let day = try #require(RouteDaylightReport.make(route: route, navLog: tight))
        #expect(checker.check(route: route, navLog: tight, daylight: day).contains(.smallDaylightMargin))
        let lenient = RouteChecker(options: RouteCheckOptions(daylightMarginMinutes: 10), magneticModel: FixedMagneticModel(0))
        #expect(!lenient.check(route: route, navLog: tight, daylight: day).contains(.smallDaylightMargin))
    }

    @Test func aerodromeFindings() throws {
        func route(to dest: Airport, from dep: Airport = Fixtures.ebaw, alternate: Airport? = nil) -> Route {
            Route(name: "", waypoints: [
                RouteWaypoint(name: dep.name, identifier: dep.icao, kind: .airport, coordinate: dep.coordinate, referenceID: dep.id),
                RouteWaypoint(name: dest.name, identifier: dest.icao, kind: .airport, coordinate: dest.coordinate, referenceID: dest.id),
            ], cruiseAltitudeFt: 2500,
                  alternates: alternate.map { [RouteWaypoint(name: $0.name, kind: .airport, coordinate: $0.coordinate, referenceID: $0.id)] } ?? [])
        }
        let military = Airport(id: "EBBE", icao: "EBBE", name: "Beauvechain", type: .military,
                               coordinate: Coordinate(50.7586, 4.7683), elevationFt: 370)
        let airports = [Fixtures.ebaw, Fixtures.ebgb, Fixtures.closedField, military, Fixtures.ebkt]

        let ppr = checker.check(route: route(to: Fixtures.ebgb), airports: airports)
        let p = try #require(ppr.findings(of: .destinationPPR).first)
        #expect(p.severity == .caution && p.detail.contains("+32 0 000 00 00") && p.title == "PPR at EBGB")

        let closed = checker.check(route: route(to: Fixtures.closedField), airports: airports)
        #expect(closed.findings(of: .destinationClosed).first?.detail == "Closed for works")
        let closedDep = checker.check(route: route(to: Fixtures.ebkt, from: Fixtures.closedField), airports: airports)
        #expect(closedDep.findings(of: .departureClosed).first?.severity == .warning)
        let mil = checker.check(route: route(to: military), airports: airports)
        #expect(mil.findings(of: .destinationMilitary).first?.severity == .caution)
        let alt = checker.check(route: route(to: Fixtures.ebkt, alternate: Fixtures.closedField), airports: airports)
        #expect(alt.findings(of: .alternateClosed).first?.severity == .caution)
    }

    @Test func externalFindingsAndOrdering() {
        let external = PlanningCheck(id: "notam-1", kind: .external, severity: .warning, title: "NOTAM: crane", distanceNM: 5)
        let info = PlanningCheck(kind: .external, severity: .info, title: "Note", distanceNM: 1)
        let early = PlanningCheck(kind: .external, severity: .warning, title: "Early", distanceNM: 2)
        let report = checker.check(route: Fixtures.eastRoute(legs: [20], cruise: 2000),
                                   additionalFindings: [info, external, external, early])
        #expect(report.findings.map(\.title) == ["Early", "NOTAM: crane", "Note"])
        #expect(report.highestSeverity == .warning)
        #expect(PlanningCheck.Severity.warning > .caution && PlanningCheck.Severity.caution > .info)
        #expect(PlanningCheck.Severity.caution.displayName == "Caution")
        #expect(info.id == "external|-|-|1.00")
        #expect(RouteCheckReport(findings: [info]).isClear)
    }
}
