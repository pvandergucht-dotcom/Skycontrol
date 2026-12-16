import Foundation
import Testing
import SkyCore
@testable import SkyNav

private typealias F = NavFixtures

/// Level at 2500 ft at 120 kt TAS everywhere (no climb or descent): the northbound route
/// (1.0° of latitude = 60.0405 NM) takes 60.0405 / 120 h = 1801.216 s in calm air.
private func levelConfiguration(wind: Wind = .calm) -> FlightSimulator.Configuration {
    var c = FlightSimulator.Configuration(cruiseTrueAirspeedKt: 120, climbTrueAirspeedKt: 120, descentTrueAirspeedKt: 120,
                                          windProvider: ConstantWindProvider(wind), startTime: F.t0)
    c.initialAltitudeFt = 2500
    c.arrivalHeightFt = 2500
    return c
}

@Suite struct FlightSimulatorTests {
    @Test func calmLevelFlightTiming() throws {
        let sim = FlightSimulator(route: F.northRoute, configuration: levelConfiguration())
        #expect(near(sim.totalDistanceNM, 60.040531, 1e-6))
        #expect(near(sim.duration, 1801.215916, 1e-6))
        #expect(sim.startTime == F.t0)
        let fix = try #require(sim.fix(at: 900))
        #expect(fix.timestamp == F.t0.addingTimeInterval(900))
        #expect(nearCoordinate(fix.coordinate, Coordinate(50.499662, 4.0), nm: 1e-4))
        #expect(fix.altitudeFt == 2500)
        #expect(fix.groundSpeedKt == 120)
        #expect(nearAngle(fix.trackTrue, 0, 1e-6))
        #expect(fix.verticalSpeedFpm == 0)
        #expect(fix.source == .simulator)
        #expect(sim.sample(at: 900)?.phase == .cruise)
        #expect(sim.sample(at: 900)?.legIndex == 0)
        #expect(sim.sample(at: 1000)?.legIndex == 1)
        // Seek by distance: halfway = 30.0203 NM after 900.608 s.
        #expect(near(sim.elapsed(atDistanceNM: 30.020265), 900.607958, 1e-4))
        #expect(near(sim.distanceNM(atElapsed: 600), 20, 1e-9))
        #expect(sim.elapsed(atDistanceNM: -5) == 0)
        #expect(near(sim.elapsed(atDistanceNM: 1000), sim.duration, 1e-9))
    }

    @Test func clampedBeforeAndAfterTheRun() throws {
        let sim = FlightSimulator(route: F.northRoute, configuration: levelConfiguration())
        let before = try #require(sim.fix(at: -10))
        #expect(before.coordinate == F.pointA)
        #expect(before.timestamp == F.t0)
        let after = try #require(sim.fix(at: 5000))
        #expect(nearCoordinate(after.coordinate, F.pointC, nm: 1e-6))
        #expect(after.timestamp == F.t0.addingTimeInterval(5000), "the clock keeps running")
        #expect(sim.fix(at: .nan)?.coordinate == F.pointA)
    }

    @Test func windChangesTheGroundSpeed() {
        // 20 kt headwind: 100 kt → 2161.459 s.
        let head = FlightSimulator(route: F.northRoute, configuration: levelConfiguration(wind: Wind(directionTrue: 360, speedKt: 20)))
        #expect(near(head.duration, 2161.459100, 1e-5))
        #expect(near(head.fix(at: 100)?.groundSpeedKt, 100, 1e-9))
        // 20 kt tailwind: 140 kt.
        let tail = FlightSimulator(route: F.northRoute, configuration: levelConfiguration(wind: Wind(directionTrue: 180, speedKt: 20)))
        #expect(near(tail.duration, 60.040531 / 140 * 3600, 1e-4))
        // 20 kt crosswind: √(120² − 20²) = 118.32 kt → 1826.766 s; the track is still made good.
        let cross = FlightSimulator(route: F.northRoute, configuration: levelConfiguration(wind: Wind(directionTrue: 90, speedKt: 20)))
        #expect(near(cross.duration, 1826.766354, 1e-4))
        #expect(nearAngle(cross.fix(at: 500)?.trackTrue, 0, 1e-6))
        // A wind stronger than the TAS: the simulation still progresses at the minimum GS.
        let gale = FlightSimulator(route: F.northRoute, configuration: levelConfiguration(wind: Wind(directionTrue: 360, speedKt: 150)))
        #expect(gale.fix(at: 100)?.groundSpeedKt == 5)
        #expect(near(gale.duration, 60.040531 / 5 * 3600, 1e-3))
    }

    @Test func climbCruiseDescent() throws {
        // From 0 ft at 600 ft/min and 75 kt to 2500 ft (250 s), cruise at 100 kt, then descend at
        // 500 ft/min and 100 kt to 1000 ft above the (0 ft) destination: 1500 ft take 3 min = 5 NM.
        var c = FlightSimulator.Configuration(startTime: F.t0)
        c.descentTrueAirspeedKt = 100
        let sim = FlightSimulator(route: F.northRoute, configuration: c)
        let climbing = try #require(sim.sample(at: 125))
        #expect(climbing.phase == .climb)
        #expect(near(climbing.altitudeFt, 1250, 1e-6))
        #expect(climbing.groundSpeedKt == 75)
        #expect(near(climbing.verticalSpeedFpm, 600, 1e-6))
        #expect(near(sim.sample(at: 250)?.altitudeFt, 2500, 1e-6))
        #expect(near(sim.distanceNM(atElapsed: 250), 75 * 250 / 3600.0, 1e-6))
        let cruise = try #require(sim.sample(at: 600))
        #expect(cruise.phase == .cruise)
        #expect(cruise.groundSpeedKt == 100)
        let last = try #require(sim.samples.last)
        #expect(last.phase == .descent)
        #expect(near(last.altitudeFt, 1000, 15))
        #expect(sim.samples.map(\.altitudeFt).max() == 2500)
        // The descent starts 5 NM before the end.
        let firstDescent = try #require(sim.samples.first { $0.phase == .descent })
        #expect(near(sim.totalDistanceNM - firstDescent.distanceNM, 5, 0.1))
    }

    @Test func legAltitudesAreFollowed() throws {
        var route = F.northRoute
        route.waypoints[1].legAltitudeFt = 3500
        var c = levelConfiguration()
        c.arrivalHeightFt = 3500
        let sim = FlightSimulator(route: route, configuration: c)
        #expect(sim.sample(at: 600)?.altitudeFt == 2500)
        let second = try #require(sim.sample(at: sim.elapsed(atDistanceNM: 31) + 120))
        #expect(second.altitudeFt == 3500)
    }

    @Test func degenerateRoutes() throws {
        let empty = FlightSimulator(route: Route(name: "Empty"), configuration: levelConfiguration())
        #expect(empty.fix(at: 0) == nil)
        #expect(empty.duration == 0)
        #expect(empty.elapsed(atDistanceNM: 5) == 0)
        var c = levelConfiguration()
        c.holdBeforeDepartureSeconds = 30
        let single = FlightSimulator(route: Route(name: "One", waypoints: [F.wpB]), configuration: c)
        #expect(single.duration == 30)
        #expect(single.fix(at: 10)?.coordinate == F.pointB)
        var broken = F.northRoute
        broken.waypoints.insert(F.waypoint("BAD", Coordinate(.nan, 4)), at: 1)
        let skipped = FlightSimulator(route: broken, configuration: levelConfiguration())
        #expect(near(skipped.totalDistanceNM, 60.040531, 1e-6))
        // Start time from the planned departure.
        var planned = F.northRoute
        planned.plannedDeparture = F.date(2026, 7, 1, 8, 30)
        #expect(FlightSimulator(route: planned).startTime == F.date(2026, 7, 1, 8, 30))
    }

    @Test func groundPhasesDriveTheDetectorAndLogbook() throws {
        // EBAW → EBKT with taxi-out hold, take-off roll, flight, landing roll and taxi-in hold.
        let route = Route(name: "EBAW-EBKT", waypoints: [.airport(F.ebaw), .airport(F.ebkt)], cruiseAltitudeFt: 2000)
        var c = FlightSimulator.Configuration(performance: AircraftPerformance(), startTime: F.t0, includeGroundPhases: true)
        c.holdBeforeDepartureSeconds = 60
        c.holdAfterArrivalSeconds = 120
        let sim = FlightSimulator(route: route, configuration: c)
        #expect(sim.samples.first?.phase == .holding)
        #expect(sim.samples.contains { $0.phase == .takeoffRoll })
        #expect(sim.samples.contains { $0.phase == .landingRoll })
        #expect(sim.samples.last?.phase == .arrived)
        #expect(sim.samples.last?.groundSpeedKt == 0)
        #expect(near(sim.samples.last?.altitudeFt, 64, 1e-9))
        #expect(near(sim.fix(at: 0)?.altitudeFt, 39, 1e-9))

        var detector = FlightPhaseDetector()
        var recorder = TrackRecorder(name: "EBAW-EBKT")
        var events: [FlightPhaseDetector.Event] = []
        var t = 0.0
        while t <= sim.duration {
            if let fix = sim.fix(at: t) {
                events += detector.update(fix: fix)
                recorder.record(fix)
            }
            t += 1
        }
        #expect(events.map(\.kind) == [.blockOff, .takeoff, .landing, .blockOn])
        let blockOff = try #require(events.first)
        #expect(near(blockOff.time.timeIntervalSince(F.t0), 62, 1e-9), "first fix above 3 kt (6 kt at 62 s)")
        let entry = try #require(NavLogbookBuilder(airports: F.airports)
            .entries(from: events, track: recorder.track(), aircraft: AircraftProfile(registration: "OO-ABC", icaoType: "C172",
                                                                                       model: "C172")).first)
        #expect(entry.departure == "EBAW")
        #expect(entry.arrival == "EBKT")
        #expect(entry.landingsDay == 1)
        #expect(entry.nightTimeSeconds == 0)
        #expect(entry.flightTimeSeconds > 0 && entry.blockTimeSeconds > entry.flightTimeSeconds)
        #expect(entry.aircraftRegistration == "OO-ABC")
        // The route length is ~45.6 NM.
        #expect(near(sim.totalDistanceNM, Geodesy.distanceNM(F.ebaw.coordinate, F.ebkt.coordinate), 1e-9))
        #expect(recorder.statistics.distanceNM > sim.totalDistanceNM)
    }
}

@Suite struct FlightSimulatorReplayTests {
    /// 2 NM north in 60 s, climbing 1000 → 1600 ft, then 2 NM east in 60 s, level.
    let corner = Geodesy.destination(from: F.pointA, bearing: 0, distanceNM: 2)
    var end: Coordinate { Geodesy.destination(from: corner, bearing: 90, distanceNM: 2) }
    var track: RecordedTrack {
        RecordedTrack(name: "Replay", points: [
            PositionFix(timestamp: F.t0.addingTimeInterval(60), coordinate: corner, altitudeFt: 1600),
            PositionFix(timestamp: F.t0, coordinate: F.pointA, altitudeFt: 1000),
            PositionFix(timestamp: F.t0.addingTimeInterval(60), coordinate: corner, altitudeFt: 1600),  // duplicate time
            PositionFix(timestamp: F.t0.addingTimeInterval(90), coordinate: Coordinate(.nan, 4)),          // invalid
            PositionFix(timestamp: F.t0.addingTimeInterval(120), coordinate: end, altitudeFt: 1600),
        ])
    }

    @Test func cleansAndInterpolates() throws {
        let replay = FlightSimulatorReplay(track: track)
        #expect(replay.points.count == 3)
        #expect(replay.duration == 120)
        #expect(near(replay.totalDistanceNM, 4, 1e-9))
        #expect(replay.startTime == F.t0)
        let climbing = try #require(replay.fix(at: 30))
        #expect(nearCoordinate(climbing.coordinate, Geodesy.destination(from: F.pointA, bearing: 0, distanceNM: 1), nm: 1e-6))
        #expect(near(climbing.altitudeFt, 1300, 1e-9))
        #expect(near(climbing.groundSpeedKt, 120, 1e-6))
        #expect(nearAngle(climbing.trackTrue, 0, 1e-6))
        #expect(near(climbing.verticalSpeedFpm, 600, 1e-9))
        #expect(climbing.source == .replay)
        #expect(climbing.timestamp == F.t0.addingTimeInterval(30))
        let level = try #require(replay.fix(at: 90))
        #expect(nearAngle(level.trackTrue, 90, 0.1))
        #expect(near(level.verticalSpeedFpm, 0, 1e-9))
        #expect(near(replay.elapsed(atDistanceNM: 3), 90, 1e-6))
        #expect(replay.elapsed(atDistanceNM: 99) == 120)
        #expect(replay.elapsed(atDistanceNM: -1) == 0)
    }

    @Test func clampsAndRestamps() throws {
        var replay = FlightSimulatorReplay(track: track)
        #expect(replay.fix(at: -5)?.coordinate == F.pointA)
        #expect(replay.fix(at: 500)?.coordinate == end)
        #expect(replay.fix(at: 500)?.timestamp == F.t0.addingTimeInterval(500))
        let now = F.date(2026, 12, 15, 12, 0)
        replay.timestampOrigin = now
        #expect(replay.fix(at: 30)?.timestamp == now.addingTimeInterval(30))
        #expect(FlightSimulatorReplay(track: RecordedTrack()).fix(at: 0) == nil)
        let single = FlightSimulatorReplay(track: RecordedTrack(points: [F.fix(F.pointB, 0)]))
        #expect(single.fix(at: 100)?.coordinate == F.pointB)
        #expect(single.duration == 0)
        #expect(single.elapsed(atDistanceNM: 1) == 0)
    }

    @Test func reportedValuesAreInterpolated() throws {
        let points = [F.fix(F.pointA, 0, alt: 1000, gs: 100, trk: 350, vs: 0),
                      F.fix(Geodesy.destination(from: F.pointA, bearing: 0, distanceNM: 1), 36, alt: 1000, gs: 110, trk: 10, vs: 200)]
        let replay = FlightSimulatorReplay(track: RecordedTrack(points: points))
        let mid = try #require(replay.fix(at: 18))
        #expect(near(mid.groundSpeedKt, 105, 1e-9))
        #expect(nearAngle(mid.trackTrue, 0, 1e-9))
        #expect(near(mid.verticalSpeedFpm, 100, 1e-9))
    }
}

@Suite struct FlightSimulatorClockTests {
    let w0 = F.t0

    @Test func speedUpPauseResumeSeek() throws {
        var clock = FlightSimulatorClock(speedFactor: 4)
        #expect(clock.elapsed(at: w0) == 0)
        #expect(!clock.isRunning)
        clock.start(at: w0)
        #expect(clock.isRunning)
        #expect(clock.elapsed(at: w0.addingTimeInterval(10)) == 40)
        clock.pause(at: w0.addingTimeInterval(10))
        #expect(clock.elapsed(at: w0.addingTimeInterval(100)) == 40)
        clock.resume(at: w0.addingTimeInterval(100))
        #expect(clock.elapsed(at: w0.addingTimeInterval(105)) == 60)
        clock.setSpeedFactor(100, at: w0.addingTimeInterval(105))
        #expect(clock.speedFactor == 64)
        #expect(clock.elapsed(at: w0.addingTimeInterval(106)) == 124)
        clock.seek(to: 900, at: w0.addingTimeInterval(106))
        #expect(clock.elapsed(at: w0.addingTimeInterval(107)) == 964)
        clock.start(at: w0.addingTimeInterval(200))  // already running: no effect
        #expect(clock.elapsed(at: w0.addingTimeInterval(107)) == 964)
        #expect(clock.elapsed(at: w0.addingTimeInterval(50)) == 900, "wall time before the anchor does not run backwards")
        let decoded = try JSONDecoder().decode(FlightSimulatorClock.self, from: JSONEncoder().encode(clock))
        #expect(decoded == clock)
        clock.reset()
        #expect(clock.elapsed(at: w0.addingTimeInterval(500)) == 0)
        #expect(!clock.isRunning)
    }

    @Test func pausedChangesAndInvalidInput() {
        var clock = FlightSimulatorClock(speedFactor: .nan, elapsed: -30)
        #expect(clock.speedFactor == 1)
        #expect(clock.elapsed(at: w0) == 0)
        clock.setSpeedFactor(0, at: w0)
        #expect(clock.speedFactor == 0.1)
        clock.seek(to: 120, at: w0)
        #expect(clock.elapsed(at: w0.addingTimeInterval(1000)) == 120, "paused")
        clock.start(at: w0)
        #expect(near(clock.elapsed(at: w0.addingTimeInterval(10)), 121, 1e-9))
    }

    @Test func clockDrivesTheSimulator() throws {
        let sim = FlightSimulator(route: F.northRoute, configuration: levelConfiguration())
        var clock = FlightSimulatorClock(speedFactor: 8)
        clock.start(at: w0)
        // 112.5 wall seconds at 8× = 900 simulated seconds.
        let fix = try #require(sim.fix(at: clock.elapsed(at: w0.addingTimeInterval(112.5))))
        #expect(nearCoordinate(fix.coordinate, Coordinate(50.499662, 4.0), nm: 1e-4))
        clock.seek(to: sim.elapsed(atDistanceNM: sim.totalDistanceNM / 2), at: w0.addingTimeInterval(112.5))
        #expect(near(clock.elapsed(at: w0.addingTimeInterval(112.5)), 900.607958, 1e-4))
    }
}
