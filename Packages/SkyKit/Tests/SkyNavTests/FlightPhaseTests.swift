import Foundation
import Testing
import SkyCore
@testable import SkyNav

private typealias F = NavFixtures
private typealias Kind = FlightPhaseDetector.Event.Kind

/// Synthetic once-per-second fixes from a ground-speed and altitude profile, moving north
/// from `start` at the given speed.
private func fixes(seconds: ClosedRange<Int>, start: Coordinate = F.ebaw.coordinate, t0: Date = F.t0,
                   gs: (Int) -> Double, alt: (Int) -> Double = { _ in 50 }) -> [PositionFix] {
    var lat = start.latitude
    var result: [PositionFix] = []
    for t in seconds {
        let v = gs(t)
        if t > seconds.lowerBound { lat += v / 3600 / nmPerDegreeLatitude }
        result.append(PositionFix(timestamp: t0.addingTimeInterval(Double(t)), coordinate: Coordinate(lat, start.longitude),
                                  altitudeFt: alt(t), groundSpeedKt: v, trackTrue: 0))
    }
    return result
}

private func run(_ fixes: [PositionFix], _ detector: inout FlightPhaseDetector) -> [FlightPhaseDetector.Event] {
    var events: [FlightPhaseDetector.Event] = []
    for f in fixes { events += detector.update(fix: f) }
    return events
}

/// Parked 60 s, taxi 120 s at 8 kt, run-up stop 30 s, take-off roll at 3 kt/s from t = 210 s
/// (30 kt at 220 s, 51 kt at 227 s), climb-out and cruise at 90 kt from 230 s, touchdown at
/// 60 kt at 1600 s braking 3 kt/s (33 kt at 1609 s), stopped 1620–1629 s, taxi in 1630–1699 s,
/// parked from 1700 s.
private func normalFlightGS(_ t: Int) -> Double {
    switch t {
    case ..<60: 0
    case 60..<180: 8
    case 180..<210: 0
    case 210..<230: 3 * Double(t - 210)
    case 230..<1600: 90
    case 1600..<1620: max(0, 60 - 3 * Double(t - 1600))
    case 1620..<1630: 0
    case 1630..<1700: 8
    default: 0
    }
}

private func normalFlightAltitude(_ t: Int) -> Double {
    switch t {
    case ..<230: 50
    case 230..<430: 50 + 10 * Double(t - 230)
    case 430..<1400: 2050
    case 1400..<1600: 2050 - 10 * Double(t - 1400)
    default: 50
    }
}

private func at(_ seconds: Double) -> Date { F.t0.addingTimeInterval(seconds) }

@Suite struct FlightPhaseDetectorTests {
    @Test func completeFlightProducesBackDatedEvents() {
        var d = FlightPhaseDetector()
        let events = run(fixes(seconds: 0...1800, gs: normalFlightGS, alt: normalFlightAltitude), &d)
        #expect(events.map(\.kind) == [.blockOff, .takeoff, .landing, .blockOn])
        #expect(events.map(\.time) == [at(60), at(227), at(1609), at(1700)])
        #expect(d.events == events)
        #expect(d.phase == .onGround)
        #expect(!d.isAirborne)
        #expect(!d.startedAirborne)
        #expect(events.first?.altitudeFt == 50)
        #expect(events.first?.id == "blockOff-\(at(60).timeIntervalSince1970)")
    }

    @Test func phasesAlongTheWay() {
        var d = FlightPhaseDetector()
        var phases: [Int: FlightPhaseDetector.Phase] = [:]
        for f in fixes(seconds: 0...1800, gs: normalFlightGS, alt: normalFlightAltitude) {
            d.update(fix: f)
            phases[Int(f.timestamp.timeIntervalSince(F.t0))] = d.phase
        }
        #expect(phases[30] == .onGround)
        #expect(phases[61] == .onGround, "movement must persist 2 s")
        #expect(phases[62] == .taxiing)
        #expect(phases[200] == .taxiing, "a 30 s run-up stop is not block-on")
        #expect(phases[221] == .takeoffRoll)
        #expect(phases[231] == .takeoffRoll)
        #expect(phases[232] == .airborne)
        #expect(phases[1000] == .airborne)
        #expect(phases[1618] == .airborne, "slow for only 9 s")
        #expect(phases[1619] == .taxiing, "landing confirmed and already below 15 kt")
        #expect(phases[1650] == .taxiing)
        #expect(phases[1759] == .taxiing)
        #expect(phases[1760] == .onGround)
    }

    @Test func touchAndGoThenFullStop() {
        // As the normal flight, but the first touchdown slows to 30 kt and accelerates again at
        // 3 kt/s from 1620 s (51 kt at 1627 s); the final landing happens 600 s later.
        func gs(_ t: Int) -> Double {
            switch t {
            case ..<1600: normalFlightGS(t)
            case 1600..<1610: 60 - 3 * Double(t - 1600)
            case 1610..<1620: 30
            case 1620..<1640: min(90, 30 + 3 * Double(t - 1620))
            case 1640..<2200: 90
            default: normalFlightGS(t - 600)
            }
        }
        func alt(_ t: Int) -> Double { t < 1640 ? normalFlightAltitude(t) : (t < 2200 ? 1050 : 50) }
        var d = FlightPhaseDetector()
        let events = run(fixes(seconds: 0...2400, gs: gs, alt: alt), &d)
        #expect(events.map(\.kind) == [.blockOff, .takeoff, .landing, .touchAndGo, .landing, .blockOn])
        #expect(events.map(\.time) == [at(60), at(227), at(1609), at(1627), at(2209), at(2300)])
    }

    @Test func startedInFlight() {
        var d = FlightPhaseDetector()
        let events = run(fixes(seconds: 1000...1800, gs: normalFlightGS, alt: normalFlightAltitude), &d)
        #expect(d.startedAirborne)
        #expect(events.map(\.kind) == [.landing, .blockOn])
        #expect(events.map(\.time) == [at(1609), at(1700)])
    }

    @Test func jitterAndRejectedTakeoffDoNotCreateFlights() {
        // GPS jitter: 4 kt for one second.
        var jitter = FlightPhaseDetector()
        #expect(run(fixes(seconds: 0...30, gs: { $0 == 10 ? 4 : 0 }), &jitter).isEmpty)
        #expect(jitter.phase == .onGround)

        // Take-off roll to 40 kt, abandoned (brake to 10 kt), back to the apron and parked.
        func gs(_ t: Int) -> Double {
            switch t {
            case ..<10: 0
            case 10..<60: 8
            case 60..<70: 8 + 3.2 * Double(t - 60)
            case 70..<80: max(10, 40 - 3 * Double(t - 70))
            case 80..<120: 10
            default: 0
            }
        }
        var rejected = FlightPhaseDetector()
        var phases: [FlightPhaseDetector.Phase] = []
        var events: [FlightPhaseDetector.Event] = []
        for f in fixes(seconds: 0...300, gs: gs) {
            events += rejected.update(fix: f)
            phases.append(rejected.phase)
        }
        #expect(events.map(\.kind) == [.blockOff], "no take-off, no block-on without a landing")
        #expect(phases.contains(.takeoffRoll))
        #expect(rejected.phase == .onGround)
    }

    @Test func lowPassIsNotALanding() {
        // Airborne at 90 kt, a go-around at 45 kt minimum: never below 35 kt.
        func gs(_ t: Int) -> Double { t < 100 ? 90 : (t < 130 ? 45 : 90) }
        var d = FlightPhaseDetector()
        #expect(run(fixes(seconds: 0...300, gs: gs, alt: { _ in 400 }), &d).isEmpty)
        #expect(d.isAirborne)
    }

    @Test func altitudeGainConfirmsTakeoffEarly() {
        // Short-field departure climbing 40 ft/s from 50 kt: 150 ft above the runway after 4 s,
        // before the 5 s speed confirmation.
        func gs(_ t: Int) -> Double { t < 5 ? 0 : min(55, 10 * Double(t - 5)) }
        func alt(_ t: Int) -> Double { t < 10 ? 50 : 50 + 40 * Double(t - 10) }
        var d = FlightPhaseDetector()
        let events = run(fixes(seconds: 0...20, gs: gs, alt: alt), &d)
        #expect(events.map(\.kind) == [.blockOff, .takeoff])
        // GS ≥ 50 from t = 10; 210 ft (> 150 ft gain) at t = 14 → take-off dated t = 10.
        #expect(events.last?.time == at(10))
        #expect(d.phase == .airborne)
    }

    @Test func groundSpeedDerivedFromPositionsAndBadFixesIgnored() {
        var d = FlightPhaseDetector()
        let base = fixes(seconds: 0...20, gs: { $0 < 5 ? 0 : 60 })
        let stripped = base.map {
            PositionFix(timestamp: $0.timestamp, coordinate: $0.coordinate, altitudeFt: $0.altitudeFt, groundSpeedKt: nil)
        }
        var events: [FlightPhaseDetector.Event] = []
        for f in stripped { events += d.update(fix: f) }
        #expect(near(d.lastGroundSpeedKt, 60, 1e-6))
        #expect(events.map(\.kind) == [.blockOff, .takeoff])
        // Invalid and out-of-order fixes change nothing.
        let before = d.events
        let fromInvalid = d.update(fix: F.fix(Coordinate(.nan, 4), 30, gs: 0))
        let fromOld = d.update(fix: F.fix(F.pointA, 1, gs: 0))
        #expect(fromInvalid.isEmpty)
        #expect(fromOld.isEmpty)
        #expect(d.events == before)
        d.clearEvents()
        #expect(d.events.isEmpty)
        #expect(d.phase == .airborne)
        d.reset()
        #expect(d.phase == .onGround)
        #expect(d.lastFix == nil)
    }

    @Test func titlesAndLenientConfiguration() throws {
        #expect(FlightPhaseDetector.Phase.landingRoll.title == "Landing roll")
        #expect(Kind.touchAndGo.title == "Touch-and-go")
        let json = #"{"airborneSpeedKt": 45, "landedSpeedKt": "slow"}"#
        let c = try JSONDecoder().decode(FlightPhaseDetector.Configuration.self, from: Data(json.utf8))
        #expect(c.airborneSpeedKt == 45)
        #expect(c.landedSpeedKt == 35)
        let event = FlightPhaseDetector.Event(kind: .landing, time: F.t0, coordinate: F.ebkt.coordinate, altitudeFt: 64)
        let decoded = try JSONDecoder().decode(FlightPhaseDetector.Event.self, from: JSONEncoder().encode(event))
        #expect(decoded == event)
    }
}

@Suite struct NavLogbookBuilderTests {
    let builder = NavLogbookBuilder(airports: F.airports)

    private func event(_ kind: Kind, _ t: Double, _ c: Coordinate, day: Date = F.t0) -> FlightPhaseDetector.Event {
        FlightPhaseDetector.Event(kind: kind, time: day.addingTimeInterval(t), coordinate: c)
    }

    @Test func dayFlightAntwerpToKortrijk() throws {
        let aircraft = AircraftProfile(registration: "OO-ABC", icaoType: "C172", model: "Cessna 172")
        let events = [event(.blockOff, 0, F.ebaw.coordinate), event(.takeoff, 300, F.ebaw.coordinate),
                      event(.landing, 2700, F.ebkt.coordinate), event(.blockOn, 3000, F.ebkt.coordinate)]
        let entries = builder.entries(from: events.reversed(), aircraft: aircraft)
        #expect(entries.count == 1)
        let e = try #require(entries.first)
        #expect(e.departure == "EBAW")
        #expect(e.arrival == "EBKT")
        #expect(e.date == F.t0)
        #expect(e.offBlock == F.t0)
        #expect(e.takeoff == at(300))
        #expect(e.landing == at(2700))
        #expect(e.onBlock == at(3000))
        #expect(e.blockTimeSeconds == 3000)
        #expect(e.flightTimeSeconds == 2400)
        #expect(e.landingsDay == 1 && e.landingsNight == 0)
        #expect(e.nightTimeSeconds == 0)
        #expect(e.aircraftRegistration == "OO-ABC")
        #expect(e.aircraftType == "C172")
        #expect(e.pilotInCommandName == "SELF")
        #expect(e.function == .pilotInCommand)
        #expect(e.remarks == "Auto-logged")
        #expect(e.isAutoGenerated)
    }

    @Test func nightFlightInDecember() throws {
        // 15 Dec 2026, 17:00–18:00 UTC: well after the end of civil twilight (~16:20 UTC).
        let evening = F.date(2026, 12, 15, 17, 0)
        let events = [event(.blockOff, 0, F.ebci.coordinate, day: evening), event(.takeoff, 300, F.ebci.coordinate, day: evening),
                      event(.landing, 3300, F.eblg.coordinate, day: evening), event(.blockOn, 3600, F.eblg.coordinate, day: evening)]
        let e = try #require(builder.entry(for: events))
        #expect(e.departure == "EBCI")
        #expect(e.arrival == "EBLG")
        #expect(e.landingsNight == 1 && e.landingsDay == 0)
        #expect(near(e.nightTimeSeconds, 3600, 1e-6))
        var airborne = NavLogbookBuilder.Options()
        airborne.nightTimeBasis = .airborne
        let e2 = try #require(NavLogbookBuilder(airports: F.airports, options: airborne).entry(for: events))
        #expect(near(e2.nightTimeSeconds, 3000, 1e-6))
    }

    @Test func duskFlightIsPartlyNight() throws {
        // 15 Dec 2026 15:30–16:50 UTC from Ostend: sunset ~15:40, civil twilight ends ~16:20.
        let dusk = F.date(2026, 12, 15, 15, 30)
        let events = [event(.blockOff, 0, F.ebos.coordinate, day: dusk), event(.takeoff, 300, F.ebos.coordinate, day: dusk),
                      event(.landing, 4500, F.ebos.coordinate, day: dusk), event(.blockOn, 4800, F.ebos.coordinate, day: dusk)]
        let e = try #require(builder.entry(for: events))
        #expect(e.nightTimeSeconds > 600 && e.nightTimeSeconds < 3600)
        #expect(e.landingsNight == 1)
        #expect(e.departure == "EBOS" && e.arrival == "EBOS")
    }

    @Test func touchAndGoesAndMissingEvents() throws {
        let events = [event(.takeoff, 0, F.ebgb.coordinate), event(.landing, 600, F.ebgb.coordinate),
                      event(.touchAndGo, 610, F.ebgb.coordinate), event(.landing, 1200, F.ebgb.coordinate),
                      event(.touchAndGo, 1210, F.ebgb.coordinate), event(.landing, 1800, F.ebgb.coordinate)]
        let e = try #require(builder.entry(for: events))
        #expect(e.landingsDay == 3)
        #expect(e.remarks == "Auto-logged · 2 touch-and-goes")
        #expect(e.offBlock == F.t0, "falls back to the take-off time")
        #expect(e.onBlock == at(1800), "falls back to the landing time")
        // Still flying: no landing yet.
        let open = try #require(builder.entry(for: [event(.blockOff, 0, F.ebgb.coordinate), event(.takeoff, 120, F.ebgb.coordinate)]))
        #expect(open.landing == nil)
        #expect(open.arrival == "")
        #expect(open.remarks == "Auto-logged · no landing detected")
        // A taxi without take-off is not a flight.
        #expect(builder.entry(for: [event(.blockOff, 0, F.ebgb.coordinate), event(.blockOn, 300, F.ebgb.coordinate)]) == nil)
        #expect(builder.entries(from: []).isEmpty)
    }

    @Test func splitsSeveralFlights() {
        let events = [event(.blockOff, 0, F.ebaw.coordinate), event(.takeoff, 120, F.ebaw.coordinate),
                      event(.landing, 1800, F.ebgb.coordinate), event(.blockOn, 1900, F.ebgb.coordinate),
                      event(.blockOff, 3600, F.ebgb.coordinate), event(.takeoff, 3700, F.ebgb.coordinate),
                      event(.landing, 5400, F.ebaw.coordinate), event(.blockOn, 5500, F.ebaw.coordinate)]
        let entries = builder.entries(from: events)
        #expect(entries.map(\.departure) == ["EBAW", "EBGB"])
        #expect(entries.map(\.arrival) == ["EBGB", "EBAW"])
    }

    @Test func placeNames() {
        #expect(builder.placeName(near: Geodesy.destination(from: F.ebkt.coordinate, bearing: 45, distanceNM: 1)) == "EBKT")
        // An out-landing in a field: ICAO-style coordinates.
        #expect(builder.placeName(near: Coordinate(50.70, 3.90)) == "5042N00354E")
        let named = NavLogbookBuilder(airports: [F.heliport])
        #expect(named.placeName(near: F.heliport.coordinate) == "Hospital heliport")
    }

    @Test func nightTimeFollowsTheTrack() {
        // A track sitting at Ostend; the period crosses the end of civil twilight.
        let start = F.date(2026, 12, 15, 16, 0)
        let track = RecordedTrack(points: [PositionFix(timestamp: start, coordinate: F.ebos.coordinate),
                                           PositionFix(timestamp: start.addingTimeInterval(3600), coordinate: F.ebos.coordinate)])
        let night = builder.nightSeconds(from: start, to: start.addingTimeInterval(3600), track: track,
                                         departure: F.ebci.coordinate, arrival: F.ebci.coordinate)
        #expect(night > 1200 && night < 3600)
        #expect(builder.nightSeconds(from: start, to: start, track: nil, departure: F.ebos.coordinate,
                                     arrival: F.ebos.coordinate) == 0)
        #expect(NavLogbookBuilder.position(at: start.addingTimeInterval(-10), in: track.points) == F.ebos.coordinate)
        #expect(NavLogbookBuilder.position(at: start, in: []) == nil)
    }

    @Test func optionsDecodeLeniently() throws {
        let json = #"{"pilotInCommandName": "J. Peeters", "function": "XYZ", "nightTimeBasis": "airborne"}"#
        let o = try JSONDecoder().decode(NavLogbookBuilder.Options.self, from: Data(json.utf8))
        #expect(o.pilotInCommandName == "J. Peeters")
        #expect(o.function == .pilotInCommand)
        #expect(o.nightTimeBasis == .airborne)
        #expect(o.airportSearchRadiusNM == 3)
    }
}
