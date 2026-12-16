import Foundation
import Testing
import SkyCore
@testable import SkyNav

private typealias F = NavFixtures

private func makeEngine(smoothing: Double = 0, fuel: NavEngine.FuelState? = nil) -> NavEngine {
    var c = NavEngine.Configuration()
    c.smoothingTimeConstantSeconds = smoothing
    return NavEngine(configuration: c, magneticModel: F.fixedVariation, fuel: fuel)
}

/// Point on the 004°E meridian at `latitude`, offset `eastNM` along a great circle due east.
private func meridianPoint(_ latitude: Double, eastNM: Double = 0) -> Coordinate {
    let p = Coordinate(latitude, 4.0)
    return eastNM == 0 ? p : Geodesy.destination(from: p, bearing: eastNM > 0 ? 90 : 270, distanceNM: abs(eastNM))
}

@Suite struct NavEngineSnapshotTests {
    @Test func onCourseMidLeg() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        let sFix = nav.update(fix: F.fix(meridianPoint(50.25), 0, alt: 2500, gs: 120, trk: 0))
        let s = try #require(sFix)
        // 0.25° of latitude = 15.0101 NM to BRAVO; 0.75° = 45.0304 NM to CHARLIE.
        let toNext = 0.25 * nmPerDegreeLatitude
        #expect(s.mode == .route)
        #expect(s.activeLegIndex == 0)
        #expect(s.nextWaypoint == F.wpB)
        #expect(s.nextWaypointIndex == 1)
        #expect(near(s.distanceToNextNM, toNext, 1e-6))
        #expect(near(toNext, 15.010133, 1e-5))
        #expect(nearAngle(s.bearingToNextTrue, 0, 1e-9))
        #expect(nearAngle(s.bearingToNextMagnetic, 358, 1e-9))
        #expect(nearAngle(s.desiredTrackTrue, 0, 1e-9))
        #expect(nearAngle(s.desiredTrackMagnetic, 358, 1e-9))
        #expect(near(s.trackMagnetic, 358, 1e-9))
        #expect(near(s.crossTrackErrorNM, 0, 1e-9))
        #expect(near(s.trackAngleErrorDegrees, 0, 1e-9))
        #expect(nearAngle(s.steerToTrue, 0, 1e-6))
        // ETE = 15.0101 NM / 120 kt = 450.30 s.
        #expect(near(s.eteToNextSeconds, toNext / 120 * 3600, 1e-6))
        #expect(near(s.eteToNextSeconds, 450.304, 1e-3))
        #expect(near(s.etaAtNext?.timeIntervalSince(F.t0), toNext / 120 * 3600, 1e-6))
        #expect(s.destination == F.wpC)
        #expect(near(s.distanceToDestinationNM, 3 * toNext, 1e-6))
        #expect(near(s.eteToDestinationSeconds, 3 * toNext / 120 * 3600, 1e-6))
        #expect(near(s.legProgress, 0.5, 1e-9))
        #expect(near(s.alongTrackDistanceNM, toNext, 1e-6))
        #expect(near(s.legDistanceNM, 2 * toNext, 1e-6))
        #expect(s.activeLegStart == F.pointA)
        #expect(s.events.isEmpty)
        #expect(!s.isArrived)
        #expect(s.magneticVariation == 2)
    }

    @Test func crossTrackErrorIsPositiveRightOfCourse() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        // 1 NM east of a northbound course = right of course → steer left.
        let rightFix = nav.update(fix: F.fix(meridianPoint(50.25, eastNM: 1), 0, gs: 120, trk: 10))
        let right = try #require(rightFix)
        #expect(near(right.crossTrackErrorNM, 1.0, 1e-3))
        #expect(right.crossTrackSide == "R")
        #expect(near(right.trackAngleErrorDegrees, 10, 1e-6))
        // Look-ahead = max(0.5 NM, 120 kt × 60 s) = 2 NM → intercept atan(1/2) = 26.565°.
        #expect(nearAngle(right.steerToTrue, 360 - 26.565, 0.01))
        #expect(nearAngle(right.steerToMagnetic, 360 - 28.565, 0.01))

        let leftFix = nav.update(fix: F.fix(meridianPoint(50.26, eastNM: -1), 1, gs: 120, trk: 350))

        let left = try #require(leftFix)
        #expect(near(left.crossTrackErrorNM, -1.0, 1e-3))
        #expect(left.crossTrackSide == "L")
        #expect(near(left.trackAngleErrorDegrees, -10, 1e-6))
        #expect(nearAngle(left.steerToTrue, 26.565, 0.01))
    }

    @Test func steeringAngleIsCappedFarOffCourse() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        // 10 NM right: atan(10/2) = 78.7° → capped at 45°.
        let sFix = nav.update(fix: F.fix(meridianPoint(50.2, eastNM: 10), 0, gs: 120, trk: 0))
        let s = try #require(sFix)
        #expect(nearAngle(s.steerToTrue, 315, 1e-6))
    }

    @Test func instrumentReadings() throws {
        var nav = makeEngine(fuel: .init(startFuelL: 100, burnRateLph: 30))
        nav.activate(route: F.northRoute)
        let sFix = nav.update(fix: F.fix(meridianPoint(50.25, eastNM: 0.5), 0, alt: 2500, gs: 120, trk: 0))
        let s = try #require(sFix)
        let r = Dictionary(uniqueKeysWithValues: s.instrumentReadings(NavInstrumentKind.allCases).map { ($0.kind, $0.value) })
        #expect(r[.groundSpeed] == "120 kt")
        #expect(r[.track] == "358°M")
        #expect(r[.altitude] == "2500 ft")
        #expect(r[.verticalSpeed] == "---")
        #expect(r[.nextWaypoint] == "BRAVO")
        #expect(r[.distance] == "15 NM")
        #expect(r[.ete] == "7:31", "15.0185 NM at 120 kt = 450.55 s")
        #expect(r[.eta] == "10:07Z")
        #expect(r[.crossTrack] == "0.50 NM R")
        #expect(r[.fuel] == "100 L")
        #expect(r[.endurance] == "3h20")
        #expect(s.instrumentReading(.track, magnetic: false).value == "360°T")
        #expect(s.instrumentReading(.groundSpeed).title == "GS")
        #expect(NavInstrumentKind.defaultStrip.count == 12)
        #expect(s.trackVectorEnd(minutes: 1).map { Geodesy.distanceNM(s.position, $0) }.map { near($0, 2, 1e-6) } == true)
    }
}

@Suite struct NavEngineSequencingTests {
    @Test func sequencesWithinArrivalRadius() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        let beforeFix = nav.update(fix: F.fix(meridianPoint(50.5 - 0.6 / nmPerDegreeLatitude), 0, gs: 120, trk: 0))
        let before = try #require(beforeFix)
        #expect(before.events.isEmpty)
        #expect(before.nextWaypoint == F.wpB)
        let sFix = nav.update(fix: F.fix(meridianPoint(50.5 - 0.45 / nmPerDegreeLatitude), 5, gs: 120, trk: 0))
        let s = try #require(sFix)
        #expect(s.events == [.waypointPassed(F.wpB, next: F.wpC)])
        #expect(s.nextWaypoint == F.wpC)
        #expect(s.activeLegIndex == 1)
        #expect(nav.routeLegIndex == 1)
        // Now 0.45 NM behind BRAVO on leg 1.
        #expect(near(s.alongTrackDistanceNM, -0.45, 1e-6))
    }

    @Test func sequencesAbeamWithHysteresis() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        // 2 NM east of the course: never within the 0.5 NM arrival radius.
        let aFix = nav.update(fix: F.fix(meridianPoint(50.5 + 0.03 / nmPerDegreeLatitude, eastNM: 2), 0, gs: 120, trk: 0))
        let a = try #require(aFix)
        #expect(a.events.isEmpty, "0.03 NM past abeam is inside the 0.05 NM hysteresis")
        #expect(near(a.alongTrackDistanceNM.map { $0 - (a.legDistanceNM ?? 0) }, 0.03, 1e-6))
        let bFix = nav.update(fix: F.fix(meridianPoint(50.5 + 0.06 / nmPerDegreeLatitude, eastNM: 2), 1, gs: 120, trk: 0))
        let b = try #require(bFix)
        #expect(b.events == [.waypointPassed(F.wpB, next: F.wpC)])
        #expect(b.nextWaypoint == F.wpC)
    }

    @Test func arrivesAtDestinationOnce() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute, legIndex: 1)
        let sFix = nav.update(fix: F.fix(meridianPoint(51.0 - 0.3 / nmPerDegreeLatitude), 0, gs: 100, trk: 0))
        let s = try #require(sFix)
        #expect(s.events == [.destinationReached(F.wpC)])
        #expect(s.isArrived)
        #expect(nav.hasArrived)
        let afterFix = nav.update(fix: F.fix(meridianPoint(51.0 + 0.3 / nmPerDegreeLatitude), 10, gs: 100, trk: 0))
        let after = try #require(afterFix)
        #expect(after.events.isEmpty)
        #expect(after.isArrived)
        #expect(after.nextWaypoint == F.wpC)
        #expect(near(after.distanceToNextNM, 0.3, 1e-6))
    }

    @Test func manualNextAndPrevious() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        _ = nav.update(fix: F.fix(meridianPoint(50.1), 0, gs: 120, trk: 0))
        nav.skipToNextWaypoint()
        #expect(nav.snapshot?.nextWaypoint == F.wpC)
        nav.skipToNextWaypoint()  // already at the last waypoint: stays
        #expect(nav.snapshot?.nextWaypoint == F.wpC)
        nav.backToPreviousWaypoint()
        #expect(nav.snapshot?.nextWaypoint == F.wpB)
        nav.backToPreviousWaypoint()  // the first target is BRAVO (leg 0)
        #expect(nav.snapshot?.nextWaypoint == F.wpB)
        #expect(nav.routeLegIndex == 0)
        nav.activateLeg(1)
        #expect(nav.snapshot?.activeLegIndex == 1)
        nav.activateLeg(99)
        #expect(nav.routeLegIndex == 1)
    }

    @Test func activatesNearestLegInFlight() {
        var nav = makeEngine()
        _ = nav.update(fix: F.fix(meridianPoint(50.7, eastNM: 1), 0, gs: 100, trk: 0))
        nav.activate(route: F.northRoute)
        #expect(nav.routeLegIndex == 1)
        #expect(nav.snapshot?.nextWaypoint == F.wpC)
    }

    @Test func replaceRouteKeepsTarget() {
        var nav = makeEngine()
        nav.activate(route: F.northRoute, legIndex: 1)
        _ = nav.update(fix: F.fix(meridianPoint(50.7), 0, gs: 100, trk: 0))
        var edited = F.northRoute
        edited.waypoints.insert(F.waypoint("DELTA", Coordinate(50.25, 4.1)), at: 1)
        nav.replaceRoute(edited)
        #expect(nav.routeLegIndex == 2)
        #expect(nav.snapshot?.nextWaypoint == F.wpC)
    }

    @Test func belgianRouteFlownBySimulatorSequencesInOrder() {
        // EBAW → Oudenaarde (approx.) → EBKT, simulated at 100 kt TAS in calm air.
        let oudenaarde = F.waypoint("OUD", Coordinate(50.85, 3.60))
        let route = Route(name: "EBAW-EBKT", waypoints: [.airport(F.ebaw), oudenaarde, .airport(F.ebkt)], cruiseAltitudeFt: 2000)
        var config = FlightSimulator.Configuration(startTime: F.t0)
        config.initialAltitudeFt = 2000
        let sim = FlightSimulator(route: route, configuration: config)
        var nav = makeEngine(smoothing: 2)
        nav.activate(route: route)
        var events: [NavEngine.Event] = []
        var t = 0.0
        while t <= sim.duration + 10 {
            if let fix = sim.fix(at: t), let s = nav.update(fix: fix) { events += s.events }
            t += 5
        }
        #expect(events == [.waypointPassed(oudenaarde, next: route.waypoints[2]), .destinationReached(route.waypoints[2])])
    }
}

@Suite struct NavEngineDirectToTests {
    @Test func directToOffRoutePoint() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        let origin = meridianPoint(50.25)
        _ = nav.update(fix: F.fix(origin, 0, gs: 120, trk: 0))
        nav.directTo(coordinate: F.ebgb.coordinate, name: "EBGB")
        let s = try #require(nav.snapshot)
        let bearing = Geodesy.initialBearing(origin, F.ebgb.coordinate)
        let distance = Geodesy.distanceNM(origin, F.ebgb.coordinate)
        let target = try #require(s.nextWaypoint)
        #expect(s.mode == .directTo(target))
        #expect(s.nextWaypoint?.name == "EBGB")
        #expect(s.nextWaypointIndex == nil)
        #expect(s.activeLegIndex == nil)
        #expect(s.activeLegStart == origin)
        #expect(nearAngle(s.desiredTrackTrue, bearing, 1e-6))
        #expect(near(s.crossTrackErrorNM, 0, 1e-9))
        #expect(near(s.distanceToDestinationNM, distance, 1e-9))
        #expect(s.destination?.name == "EBGB")
        #expect(near(distance, 44.5315, 1e-3))
        // Reaching the target.
        let arrival = Geodesy.destination(from: F.ebgb.coordinate, bearing: 200, distanceNM: 0.3)
        let rFix = nav.update(fix: F.fix(arrival, 1300, gs: 120, trk: 20))
        let r = try #require(rFix)
        #expect(r.events.count == 1)
        if case .directToReached(let w) = r.events.first { #expect(w.name == "EBGB") } else { Issue.record("expected directToReached") }
        let laterFix = nav.update(fix: F.fix(F.ebgb.coordinate, 1310, gs: 120, trk: 20))
        let later = try #require(laterFix)
        #expect(later.events.isEmpty)
        // Cancel resumes the route at the active leg.
        nav.cancelDirectTo()
        #expect(nav.mode == .route)
        #expect(nav.snapshot?.nextWaypoint == F.wpB)
    }

    @Test func directToRouteWaypointKeepsRemainingRoute() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        let p = meridianPoint(50.2, eastNM: 3)
        _ = nav.update(fix: F.fix(p, 0, gs: 120, trk: 0))
        nav.directTo(routeWaypointAt: 1)
        let s = try #require(nav.snapshot)
        #expect(s.nextWaypointIndex == 1)
        #expect(near(s.distanceToDestinationNM, Geodesy.distanceNM(p, F.pointB) + 0.5 * nmPerDegreeLatitude, 1e-6))
        #expect(nearAngle(s.desiredTrackTrue, Geodesy.initialBearing(p, F.pointB), 1e-6))
        let rFix = nav.update(fix: F.fix(meridianPoint(50.5 - 0.2 / nmPerDegreeLatitude), 600, gs: 120, trk: 0))
        let r = try #require(rFix)
        #expect(r.events == [.waypointPassed(F.wpB, next: F.wpC)])
        #expect(r.mode == .route)
        #expect(r.activeLegIndex == 1)
    }

    @Test func directToDestinationSkipsIntermediate() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        _ = nav.update(fix: F.fix(meridianPoint(50.25), 0, gs: 120, trk: 0))
        nav.directTo(F.wpC)
        let s = try #require(nav.snapshot)
        #expect(s.nextWaypoint == F.wpC)
        #expect(near(s.distanceToDestinationNM, 0.75 * nmPerDegreeLatitude, 1e-6))
        let rFix = nav.update(fix: F.fix(meridianPoint(51.0 - 0.1 / nmPerDegreeLatitude), 1400, gs: 120, trk: 0))
        let r = try #require(rFix)
        #expect(r.events == [.destinationReached(F.wpC)])
        #expect(r.isArrived)
    }

    @Test func directToWithoutRouteAndBeforeFirstFix() throws {
        var nav = makeEngine()
        nav.directTo(.airport(F.ebgb))
        #expect(nav.snapshot == nil)
        let start = F.ebbr.coordinate
        let sFix = nav.update(fix: F.fix(start, 0, gs: 100, trk: 315))
        let s = try #require(sFix)
        #expect(s.activeLegStart == start, "the origin is taken from the first fix")
        #expect(s.nextWaypoint?.identifier == "EBGB")
        #expect(near(s.distanceToNextNM, Geodesy.distanceNM(start, F.ebgb.coordinate), 1e-9))
        #expect(s.nextWaypointIndex == nil)
    }

    @Test func rejoinDirectToNextWaypoint() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        let p = meridianPoint(50.2, eastNM: 3)
        _ = nav.update(fix: F.fix(p, 0, gs: 120, trk: 90))
        nav.rejoinRoute(.directToNextWaypoint)
        let s = try #require(nav.snapshot)
        #expect(s.mode == .rejoin(.directToNextWaypoint))
        #expect(s.nextWaypoint == F.wpB)
        #expect(nearAngle(s.desiredTrackTrue, Geodesy.initialBearing(p, F.pointB), 1e-6))
        #expect(near(s.crossTrackErrorNM, 0, 1e-9))
        let rFix = nav.update(fix: F.fix(meridianPoint(50.5 - 0.3 / nmPerDegreeLatitude, eastNM: 0.1), 600, gs: 120, trk: 0))
        let r = try #require(rFix)
        #expect(r.mode == .route)
        #expect(r.events == [.waypointPassed(F.wpB, next: F.wpC)])
        #expect(r.nextWaypoint == F.wpC)
    }

    @Test func rejoinByIntercept45() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        _ = nav.update(fix: F.fix(meridianPoint(50.1, eastNM: 2), 0, gs: 120, trk: 0))
        nav.rejoinRoute(.intercept45)
        let s = try #require(nav.snapshot)
        #expect(s.mode == .rejoin(.intercept(angleDegrees: 45)))
        #expect(nearAngle(s.steerToTrue, 315, 1e-6))
        // Intercept point: 2 NM further along the leg (xte / tan 45°).
        let along = 0.1 * nmPerDegreeLatitude + 2
        #expect(nearCoordinate(s.interceptPoint, Coordinate(50.0 + along / nmPerDegreeLatitude, 4.0), nm: 0.005))
        // Halfway: still intercepting.
        let midFix = nav.update(fix: F.fix(meridianPoint(50.12, eastNM: 1), 40, gs: 120, trk: 315))
        let mid = try #require(midFix)
        #expect(mid.mode == .rejoin(.intercept(angleDegrees: 45)))
        #expect(mid.events.isEmpty)
        // Captured within 0.1 NM.
        let capturedFix = nav.update(fix: F.fix(meridianPoint(50.14, eastNM: 0.05), 80, gs: 120, trk: 315))
        let captured = try #require(capturedFix)
        #expect(captured.mode == .route)
        #expect(captured.events == [.routeRejoined(legIndex: 0)])
        #expect(nearAngle(captured.steerToTrue, 0, 2))
    }

    @Test func rejoinByIntercept30CapturesWhenCrossing() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        _ = nav.update(fix: F.fix(meridianPoint(50.1, eastNM: -2), 0, gs: 120, trk: 0))
        nav.rejoinRoute(.intercept30)
        let s = try #require(nav.snapshot)
        #expect(nearAngle(s.steerToTrue, 30, 1e-6), "left of course → steer right")
        let along = 0.1 * nmPerDegreeLatitude + 2 / tan(30 * Double.pi / 180)
        #expect(nearCoordinate(s.interceptPoint, Coordinate(50.0 + along / nmPerDegreeLatitude, 4.0), nm: 0.005))
        // A coarse fix rate: the next fix is already 0.3 NM right of course.
        let crossedFix = nav.update(fix: F.fix(meridianPoint(50.16, eastNM: 0.3), 120, gs: 120, trk: 30))
        let crossed = try #require(crossedFix)
        #expect(crossed.mode == .route)
        #expect(crossed.events == [.routeRejoined(legIndex: 0)])
    }
}

@Suite struct NavEngineMotionTests {
    @Test func trackSmoothingHandlesNorthWrap() throws {
        var nav = makeEngine(smoothing: 2)
        _ = nav.update(fix: F.fix(meridianPoint(50.0), 0, gs: 100, trk: 359))
        let sFix = nav.update(fix: F.fix(meridianPoint(50.0005), 1, gs: 100, trk: 1))
        let s = try #require(sFix)
        // Vector EMA with α = 1 − e^(−0.5) = 0.39347: east = −1.74524 + α·3.49048 = −0.37184, north = 99.98477
        // → track = atan2(−0.37184, 99.98477) = −0.21308° = 359.787°.
        #expect(near(s.trackTrue, 359.786918, 1e-4))
        #expect(near(s.groundSpeedKt, 100, 1e-9))
        var worst = 0.0
        for i in 2..<20 {
            let rFix = nav.update(fix: F.fix(meridianPoint(50.0 + Double(i) * 0.0005), Double(i), gs: 100,
                                             trk: i % 2 == 0 ? 358 : 2))
            let r = try #require(rFix)
            worst = max(worst, abs(Geodesy.angleDifference(0, try #require(r.trackTrue))))
        }
        #expect(worst < 2.0, "averaging 358°/002° must stay near 000°, never 180°")
    }

    @Test func groundSpeedSmoothing() throws {
        var nav = makeEngine(smoothing: 2)
        _ = nav.update(fix: F.fix(meridianPoint(50.0), 0, gs: 100, trk: 0))
        let sFix = nav.update(fix: F.fix(meridianPoint(50.0005), 2, gs: 120, trk: 0))
        let s = try #require(sFix)
        // α = 1 − e^(−1) = 0.63212 → 100 + 0.63212 × 20 = 112.642.
        #expect(near(s.groundSpeedKt, 112.642411, 1e-5))
    }

    @Test func verticalSpeedFromAltitudeHistory() throws {
        var nav = makeEngine()
        var last: NavSnapshot?
        for i in 0..<8 {
            last = nav.update(fix: F.fix(meridianPoint(50.0 + Double(i) * 0.0005), Double(i), alt: 1000 + 10 * Double(i), gs: 100, trk: 0))
        }
        // 10 ft/s = 600 ft/min.
        #expect(near(try #require(last).verticalSpeedFpm, 600, 1e-6))
        // A reported vertical speed wins.
        let rFix = nav.update(fix: F.fix(meridianPoint(50.005), 8, alt: 1080, gs: 100, trk: 0, vs: -300))
        let r = try #require(rFix)
        #expect(near(r.verticalSpeedFpm, -300, 1e-9))
    }

    @Test func derivesSpeedAndTrackFromPositions() throws {
        var nav = makeEngine()
        let step = 120.0 / 3600 / nmPerDegreeLatitude  // 120 kt northbound, 1 s apart
        _ = nav.update(fix: F.fix(meridianPoint(50.0), 0, gs: nil, trk: nil))
        let sFix = nav.update(fix: F.fix(meridianPoint(50.0 + step), 1, gs: nil, trk: nil))
        let s = try #require(sFix)
        #expect(near(s.groundSpeedKt, 120, 1e-6))
        #expect(nearAngle(s.trackTrue, 0, 1e-6))
    }

    @Test func zeroGroundSpeedHasNoETE() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        let sFix = nav.update(fix: F.fix(F.pointA, 0, alt: 39, gs: 0, trk: nil))
        let s = try #require(sFix)
        #expect(s.eteToNextSeconds == nil)
        #expect(s.etaAtNext == nil)
        #expect(s.eteToDestinationSeconds == nil)
        #expect(near(s.distanceToNextNM, 0.5 * nmPerDegreeLatitude, 1e-6))
        #expect(s.trackTrue == nil)
        #expect(nearAngle(s.steerToTrue, 0, 1e-6))
    }
}

@Suite struct NavEngineFuelTests {
    @Test func fuelFromAirborneTime() throws {
        var nav = makeEngine(fuel: .init(startFuelL: 100, burnRateLph: 30, reserveL: 22.5))
        _ = nav.update(fix: F.fix(F.pointA, 0, gs: 0))
        _ = nav.update(fix: F.fix(F.pointA, 60, gs: 0))
        var last: NavSnapshot?
        for k in 0..<30 {
            let lat = 50.0 + Double(k + 1) * 2 / nmPerDegreeLatitude
            last = nav.update(fix: F.fix(meridianPoint(lat), 120 + Double(k) * 60, gs: 120, trk: 0))
        }
        let s = try #require(last)
        // 30 airborne minutes at 30 L/h = 15 L.
        #expect(near(s.airborneSeconds, 1800, 1e-9))
        #expect(near(s.fuelRemainingL, 85, 1e-9))
        #expect(near(s.enduranceSeconds, 85.0 / 30 * 3600, 1e-6))
        #expect(near(s.enduranceSeconds, 10_200, 1e-6))
        #expect(near(s.enduranceToReserveSeconds, 7_500, 1e-6))
        #expect(s.fuelAtDestinationL == nil, "no route → no destination")
    }

    @Test func fuelAtDestinationAndOverride() throws {
        var nav = makeEngine(fuel: .init(startFuelL: 60, burnRateLph: 30))
        nav.activate(route: F.northRoute)
        nav.isAirborneOverride = false
        _ = nav.update(fix: F.fix(meridianPoint(50.25), 0, gs: 120, trk: 0))
        let sFix = nav.update(fix: F.fix(meridianPoint(50.25), 600, gs: 120, trk: 0))
        let s = try #require(sFix)
        #expect(s.airborneSeconds == 0)
        #expect(near(s.fuelRemainingL, 60, 1e-9))
        // ETE to destination 45.03 NM at 120 kt = 1350.9 s → 11.26 L burnt.
        let ete = 0.75 * nmPerDegreeLatitude / 120 * 3600
        #expect(near(s.fuelAtDestinationL, 60 - 30 * ete / 3600, 1e-9))
        let fromAircraft = NavEngine.FuelState(aircraft: AircraftProfile(registration: "OO-ABC", icaoType: "C172", model: "C172"))
        #expect(fromAircraft.startFuelL == 140 && fromAircraft.burnRateLph == 30)
    }
}

@Suite struct NavEngineEdgeCaseTests {
    @Test func emptyAndSinglePointRoutes() throws {
        var nav = makeEngine()
        nav.activate(route: Route(name: "Empty"))
        #expect(nav.mode == .none)
        let sFix = nav.update(fix: F.fix(F.pointA, 0, gs: 100, trk: 0))
        let s = try #require(sFix)
        #expect(s.nextWaypoint == nil)
        #expect(s.distanceToNextNM == nil)
        #expect(near(s.groundSpeedKt, 100))

        nav.activate(route: Route(name: "One", waypoints: [F.wpB]))
        #expect(nav.mode == .directTo(F.wpB))
        let one = try #require(nav.snapshot)
        #expect(one.nextWaypoint == F.wpB)
        #expect(near(one.distanceToDestinationNM, 0.5 * nmPerDegreeLatitude, 1e-6))
        let arrivedFix = nav.update(fix: F.fix(F.pointB, 900, gs: 100, trk: 0))
        let arrived = try #require(arrivedFix)
        #expect(arrived.events == [.destinationReached(F.wpB)])
        #expect(arrived.isArrived)
    }

    @Test func rejectsInvalidAndOutOfOrderFixes() throws {
        var nav = makeEngine()
        let outOfRange = nav.update(fix: F.fix(Coordinate(95, 4), 0))
        let notANumber = nav.update(fix: F.fix(Coordinate(.nan, 4), 0))
        #expect(outOfRange == nil)
        #expect(notANumber == nil)
        let sFix = nav.update(fix: F.fix(F.pointA, 10, gs: 90, trk: 0))
        let s = try #require(sFix)
        let oldFix = nav.update(fix: F.fix(F.pointB, 5, gs: 90, trk: 0))
        let old = try #require(oldFix)
        #expect(old == s)
        #expect(nav.lastFix?.coordinate == F.pointA)
    }

    @Test func deactivateClearsGuidance() throws {
        var nav = makeEngine()
        nav.activate(route: F.northRoute)
        _ = nav.update(fix: F.fix(F.pointA, 0, gs: 90, trk: 0))
        nav.deactivate()
        #expect(nav.route == nil)
        #expect(nav.snapshot?.nextWaypoint == nil)
        nav.skipToNextWaypoint()  // no route: no-op
        nav.rejoinRoute(.intercept45)
        #expect(nav.mode == .none)
    }

    @Test func modeTitles() {
        #expect(NavEngine.Mode.route.title == "Route")
        #expect(NavEngine.Mode.directTo(F.wpB).title == "Direct to BRAVO")
        #expect(NavEngine.Mode.rejoin(.intercept30).title == "Rejoin (30° intercept)")
        #expect(NavEngine.Mode.none.title == "Off")
    }

    @Test func configurationDecodesLeniently() throws {
        let json = #"{"arrivalRadiusNM": 1.0, "abeamHysteresisNM": "bad"}"#
        let c = try JSONDecoder().decode(NavEngine.Configuration.self, from: Data(json.utf8))
        #expect(c.arrivalRadiusNM == 1.0)
        #expect(c.abeamHysteresisNM == 0.05)
        #expect(c.maximumInterceptAngleDegrees == 45)
        let round = try JSONDecoder().decode(NavEngine.Configuration.self, from: JSONEncoder().encode(c))
        #expect(round == c)
    }
}
