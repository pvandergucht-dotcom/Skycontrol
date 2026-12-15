import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

/// Synthetic 20 NM route due east of `Fixtures.origin` at 2000 ft; x/y are NM east/north of the origin.
/// Frequencies are illustrative test values — NOT for navigation.
@Suite struct RouteAirspaceBriefingTests {
    let builder = RouteAirspaceBriefingBuilder()

    func box(_ xMin: Double, _ xMax: Double, _ yMin: Double = -3, _ yMax: Double = 3) -> [Coordinate] {
        Fixtures.rectangle(center: Fixtures.origin, xMin: xMin, xMax: xMax, yMin: yMin, yMax: yMax)
    }

    var route: Route {
        var r = Fixtures.eastRoute(legs: [20], cruise: 2000)
        r.alternates = [RouteWaypoint(name: "Grimbergen", identifier: "EBGB", kind: .airport, coordinate: Fixtures.ebgb.coordinate)]
        return r
    }

    var fir: Airspace {
        Fixtures.airspace("EBBU FIR", .fir, .g, lower: .ground, upper: .flightLevel(195), ring: box(-50, 50, -50, 50),
                          frequencies: [Frequency(mhz: 126.9, type: .information, name: "Brussels Information"),
                                        Frequency(mhz: 121.5, type: .emergency, name: "Guard")])
    }
    var ctr: Airspace {
        Fixtures.airspace("EBXX CTR", .ctr, .d, lower: .ground, upper: .feetMSL(1500), ring: box(5, 10),
                          frequencies: [Frequency(mhz: 118.7, type: .tower, name: "Test Tower")])
    }
    var tma: Airspace {
        Fixtures.airspace("EBXX TMA", .tma, .d, lower: .feetMSL(1500), upper: .flightLevel(55), ring: box(8, 15),
                          frequencies: [Frequency(mhz: 118.25, type: .approach, name: "Test Approach")])
    }
    var danger: Airspace {
        Fixtures.airspace("EBD99", .danger, .unclassified, lower: .ground, upper: .feetMSL(3000), ring: box(16, 18),
                          frequencies: [Frequency(mhz: 126.9, type: .information, name: "Duplicate of FIS")],
                          activation: AirspaceActivation(kind: .aup, schedule: "AUP"))
    }
    var highTMA: Airspace {
        Fixtures.airspace("EBYY TMA", .tma, .c, lower: .feetMSL(3000), upper: .flightLevel(95), ring: box(2, 4))
    }
    var northArea: Airspace { // 1 NM north of the route
        Fixtures.airspace("EBR1N", .restricted, .unclassified, lower: .ground, upper: .feetMSL(1000), ring: box(6, 9, 1, 3))
    }
    var southArea: Airspace { // 1.5 NM south of the route
        Fixtures.airspace("EBD2S", .danger, .unclassified, lower: .ground, upper: .feetMSL(2500), ring: box(12, 13, -3, -1.5))
    }
    var farArea: Airspace { // 4 NM north: outside the 2 NM buffer
        Fixtures.airspace("FAR", .danger, .unclassified, lower: .ground, upper: .feetMSL(2500), ring: box(6, 9, 4, 6))
    }

    func lookup(_ w: RouteWaypoint) -> Airport? {
        switch w.identifier ?? "" {
        case "DEP": Fixtures.ebaw
        case "DEST": Fixtures.ebkt
        default: nil
        }
    }

    @Test func crossingsAndVerticalRelations() throws {
        let briefing = builder.build(route: route, airspaces: [danger, tma, ctr, fir, highTMA, northArea, southArea, farArea])
        #expect(briefing.crossings.map(\.airspace.id) == ["EBBU FIR", "EBYY TMA", "EBXX CTR", "EBXX TMA", "EBD99"])

        let firCrossing = briefing.crossings[0]
        #expect(firCrossing.startsInside && firCrossing.endsInside)
        #expect(firCrossing.relation == .inside && !firCrossing.requiresClearance)

        let high = briefing.crossings[1]
        #expect(high.relation == .below(byFt: 1000))
        #expect(high.relation.displayText == "1000 ft below" && high.relation.marginFt == 1000)
        #expect(high.penetrationIntervals.isEmpty)

        let ctrCrossing = briefing.crossings[2]
        #expect(ctrCrossing.relation == .above(byFt: 500))
        #expect(ctrCrossing.relation.displayText == "500 ft above")
        #expect(approx(ctrCrossing.entryDistanceNM, 5, 0.03) && approx(ctrCrossing.exitDistanceNM, 10, 0.03))
        #expect(approx(ctrCrossing.lengthNM, 5, 0.05))
        #expect(!ctrCrossing.startsInside && !ctrCrossing.endsInside)
        #expect(ctrCrossing.limitsText == "GND – 1500 ft")
        #expect(ctrCrossing.estimatedEntryTime == nil) // no NavLog

        let tmaCrossing = briefing.crossings[3]
        #expect(tmaCrossing.relation.isInside && tmaCrossing.requiresClearance)
        #expect(approx(tmaCrossing.upperFt, 5500) && approx(tmaCrossing.lowerFt, 1500))
        #expect(tmaCrossing.plannedAltitudeRange == 2000...2000)
        #expect(!tmaCrossing.needsActivationCheck && !tmaCrossing.isSpecialUse)

        let d = briefing.crossings[4]
        #expect(d.isSpecialUse && d.needsActivationCheck && !d.requiresClearance)
        #expect(d.activation.kind == .aup)

        #expect(briefing.penetrations.map(\.airspace.id) == ["EBBU FIR", "EBXX TMA", "EBD99"])
        #expect(briefing.clearancesRequired.map(\.airspace.id) == ["EBXX TMA"])

        // Nearby: the restricted area 1 NM north (left) and the danger area 1.5 NM south (right); not the one 4 NM away.
        #expect(briefing.nearby.map(\.airspace.id) == ["EBR1N", "EBD2S"])
        let north = briefing.nearby[0]
        #expect(north.side == .left)
        #expect(north.lateralDistanceNM > 0.95 && north.lateralDistanceNM < 1.1)
        #expect(north.alongRouteDistanceNM > 5.9 && north.alongRouteDistanceNM < 9.1)
        #expect(north.relation == .above(byFt: 1000)) // 2000 ft vs 1000 ft top
        let south = briefing.nearby[1]
        #expect(south.side == .right)
        #expect(south.lateralDistanceNM > 1.4 && south.lateralDistanceNM < 1.6)
        #expect(south.relation == .inside) // vertically within its band, laterally clear

        // A wider buffer picks up the far area too; a zero buffer keeps none.
        let wide = RouteAirspaceBriefingBuilder(nearbyBufferNM: 5).build(route: route, airspaces: [northArea, farArea])
        #expect(Set(wide.nearby.map(\.airspace.id)) == ["EBR1N", "FAR"])
        let none = RouteAirspaceBriefingBuilder(nearbyBufferNM: 0).build(route: route, airspaces: [northArea])
        #expect(none.nearby.isEmpty)

        // FIRs can be hidden from the crossings list.
        let noFIR = RouteAirspaceBriefingBuilder(includeFIRsInCrossings: false).build(route: route, airspaces: [fir, tma])
        #expect(noFIR.crossings.map(\.airspace.id) == ["EBXX TMA"])
        #expect(noFIR.frequencies.contains { $0.frequency.formatted == "126.900" && $0.role == .information })
    }

    @Test func frequenciesAreOrderedAndDeduplicated() throws {
        let briefing = builder.build(route: route, airspaces: [danger, tma, ctr, fir], airports: [Fixtures.ebgb],
                                     airportLookup: lookup)
        let freqs = briefing.frequencies.map(\.frequency.formatted)
        // EBAW ATIS, GND, TWR → FIS (entered at 0 NM) → TMA approach (8 NM) → EBKT TWR → alternate EBGB radio.
        // The CTR (overflown above its top) adds nothing; the danger-area duplicate of 126.900 and the 121.5 guard are dropped.
        #expect(freqs == ["120.575", "121.875", "119.705", "126.900", "118.250", "120.250", "122.105"])
        #expect(briefing.frequencies.map(\.role) == [.departure, .departure, .departure, .information, .enRoute, .destination, .alternate])
        #expect(briefing.frequencies[0].stationName == "EBAW")
        #expect(briefing.frequencies[0].displayText == "Antwerp ATIS 120.575")
        #expect(briefing.frequencies[3].stationName == "EBBU FIR")
        #expect(approx(briefing.frequencies[4].distanceNM, 8, 0.03))
        #expect(approx(briefing.frequencies[5].distanceNM, 20, 1e-6))
        #expect(RouteFrequencyEntry.Role.information.displayName == "FIS")

        // Unnamed frequency falls back to "station type".
        let unnamed = RouteFrequencyEntry(frequency: Frequency(mhz: 123.5, type: .radio), role: .enRoute, stationName: "EBZZ", distanceNM: 1)
        #expect(unnamed.displayText == "EBZZ RADIO 123.500")
    }

    @Test func navLogTimesAndProfile() throws {
        let log = NavLogCalculator(aircraft: Fixtures.c172, magneticModel: FixedMagneticModel(0))
            .calculate(route: route, departureTime: Fixtures.summerMorning)
        let briefing = builder.build(route: route, navLog: log, airspaces: [tma, danger, ctr])
        let t = try #require(briefing.crossings.first { $0.airspace.id == "EBXX TMA" })
        let entry = try #require(t.estimatedEntryTime)
        let exit = try #require(t.estimatedExitTime)
        #expect(entry == log.eta(atDistanceNM: t.entryDistanceNM))
        #expect(entry > Fixtures.summerMorning && exit > entry)
        #expect(exit < log.arrivalTime)
        // With the climb (480 ft/NM from 0 ft) the TMA base of 1500 ft is passed at 3.125 NM, before the TMA at 8 NM.
        #expect(t.relation.isInside)
        // The danger area 16–18 NM is crossed in the descent (TOD ≈ 16.3 NM) and still inside 0–3000 ft.
        let d = try #require(briefing.crossings.first { $0.airspace.id == "EBD99" })
        #expect(d.relation.isInside)
        #expect(d.plannedAltitudeRange.lowerBound < 2000 && d.plannedAltitudeRange.upperBound <= 2000 + 1e-6)
    }

    @Test func terrainRaisesAGLLimits() throws {
        // A 1000–2500 ft AGL zone over a 900 ft ridge (12–14 NM) and a 100 ft plain.
        let rmz = Fixtures.airspace("RMZ", .rmz, .g, lower: .feetAGL(1000), upper: .feetAGL(2500), ring: box(10, 16))
        let terrain = RidgeElevationProvider(origin: Fixtures.origin, ridgeFt: 900, baseFt: 100)
        let briefing = builder.build(route: route, airspaces: [rmz], elevationProvider: terrain)
        let c = try #require(briefing.crossings.first)
        #expect(approx(c.lowerFt, 1100) && approx(c.upperFt, 3400))
        #expect(c.relation.isInside && c.isMandatoryZone && !c.requiresClearance)
    }

    @Test func airportMatching() throws {
        let airports = [Fixtures.ebaw, Fixtures.ebgb, Fixtures.ebbr]
        let byRef = RouteWaypoint(name: "x", kind: .airport, coordinate: Fixtures.origin, referenceID: "EBGB")
        #expect(RouteAirspaceBriefingBuilder.matchAirport(byRef, in: airports)?.id == "EBGB")
        let byIdent = RouteWaypoint(name: "Brussels", identifier: "ebbr", kind: .airport, coordinate: Fixtures.origin)
        #expect(RouteAirspaceBriefingBuilder.matchAirport(byIdent, in: airports)?.id == "EBBR")
        let nearby = RouteWaypoint(name: "Antwerp", kind: .airport, coordinate: Fixtures.point(Fixtures.ebaw.coordinate, 45, 0.6))
        #expect(RouteAirspaceBriefingBuilder.matchAirport(nearby, in: airports)?.id == "EBAW")
        let tooFar = RouteWaypoint(name: "Antwerp", kind: .airport, coordinate: Fixtures.point(Fixtures.ebaw.coordinate, 45, 1.5))
        #expect(RouteAirspaceBriefingBuilder.matchAirport(tooFar, in: airports) == nil)
        let notAirport = RouteWaypoint(name: "Antwerp VRP", kind: .coordinate, coordinate: Fixtures.ebaw.coordinate)
        #expect(RouteAirspaceBriefingBuilder.matchAirport(notAirport, in: airports) == nil)
    }

    @Test func degenerateInput() throws {
        let empty = builder.build(route: Route(), airspaces: [fir, tma])
        #expect(empty.crossings.isEmpty && empty.nearby.isEmpty && empty.frequencies.isEmpty)
        // Broken geometry and an invalid frequency are ignored.
        let broken = Airspace(id: "BROKEN", name: "Broken", type: .ctr, airspaceClass: .d, lower: .ground, upper: .feetMSL(1500),
                              polygons: [[], [Fixtures.origin]], frequencies: [Frequency(mhz: .nan, type: .tower)])
        let badFreq = Fixtures.airspace("BAD", .tma, .d, lower: .ground, upper: .feetMSL(5000), ring: box(1, 3),
                                        frequencies: [Frequency(mhz: -1, type: .approach), Frequency(mhz: .infinity, type: .approach)])
        let b = builder.build(route: route, airspaces: [broken, badFreq])
        #expect(b.crossings.map(\.airspace.id) == ["BAD"])
        #expect(b.frequencies.isEmpty)
    }
}
