import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

/// Hand computations use the default C172 performance:
/// climb 600 fpm at 75 kt → 600·60/75 = 480 ft/NM, 40 L/h;
/// descent 500 fpm at 110 kt → 500·60/110 = 272.73 ft/NM, 22 L/h; cruise 105 kt, 30 L/h.
@Suite struct NavLogTests {
    let calc = NavLogCalculator(aircraft: Fixtures.c172, magneticModel: FixedMagneticModel(2))

    @Test func singleLegClimbCruiseDescentCalm() throws {
        let route = Fixtures.eastRoute(legs: [60])
        let log = calc.calculate(route: route, departureTime: Fixtures.summerMorning)
        let leg = try #require(log.legs.first)
        #expect(approx(leg.distanceNM, 60, 1e-6))
        #expect(approx(leg.trueCourse, 90, 1e-6))
        #expect(approx(leg.magneticCourse, 88, 1e-6))
        #expect(approx(leg.magneticVariation, 2))
        // Climb 0 → 3000 ft: 3000/480 = 6.25 NM, 5 min, 3.333 L.
        #expect(approx(leg.climbDistanceNM, 6.25, 1e-6))
        // Descent 3000 → 1000 ft (pattern 1000 ft AAL): 2000/272.73 = 7.3333 NM, 4 min, 1.4667 L.
        #expect(approx(leg.descentDistanceNM, 22.0 / 3.0, 1e-6))
        #expect(approx(leg.cruiseDistanceNM, 60 - 6.25 - 22.0 / 3.0, 1e-6))
        // Cruise 46.4167 NM at 105 kt = 1591.43 s, 13.2619 L.
        let expectedTime = 300 + 240 + (60 - 6.25 - 22.0 / 3.0) / 105 * 3600
        #expect(approx(leg.timeSeconds, expectedTime, 1e-3))
        #expect(approx(expectedTime, 2131.43, 0.01))
        #expect(approx(leg.fuelL, 18.0619, 1e-3))
        #expect(approx(log.totalFuelL, 18.0619, 1e-3))
        #expect(approx(log.totalTimeSeconds, expectedTime, 1e-3))
        #expect(log.arrivalTime == Fixtures.summerMorning.addingTimeInterval(log.totalTimeSeconds))
        #expect(leg.eta == log.arrivalTime)
        #expect(leg.isFlyable && !log.hasUnflyableLegs)

        // Segments.
        #expect(leg.segments.map(\.phase) == [.climb, .cruise, .descent])
        #expect(approx(leg.segments[0].timeSeconds, 300, 1e-6))
        #expect(approx(leg.segments[0].fuelL, 10.0 / 3.0, 1e-6))
        #expect(approx(leg.segments[2].timeSeconds, 240, 1e-6))
        #expect(approx(leg.segments[2].fuelL, 22.0 * 4 / 60, 1e-6))

        // TOC / TOD.
        #expect(log.verticalPoints.count == 2)
        let toc = try #require(log.verticalPoints.first { $0.kind == .topOfClimb })
        #expect(approx(toc.distanceFromDepartureNM, 6.25, 1e-6))
        #expect(approx(toc.altitudeFt, 3000) && toc.reachesPlannedAltitude)
        #expect(approx(toc.timeFromDepartureSeconds, 300, 1e-6))
        #expect(approx(Geodesy.distanceNM(toc.coordinate, route.waypoints[0].coordinate), 6.25, 1e-3))
        #expect(toc.label == "TOC")
        let tod = try #require(log.verticalPoints.first { $0.kind == .topOfDescent })
        #expect(approx(tod.distanceFromDepartureNM, 60 - 22.0 / 3.0, 1e-6))
        #expect(approx(tod.altitudeFt, 3000))
        #expect(approx(log.descentTargetAltitudeFt, 1000))

        // Profile & interpolation helpers.
        #expect(approx(log.altitudeProfile.altitude(atDistanceNM: 0), 0))
        #expect(approx(log.altitudeProfile.altitude(atDistanceNM: 3.125), 1500, 1e-6))
        #expect(approx(log.altitudeProfile.altitude(atDistanceNM: 30), 3000))
        #expect(approx(log.altitudeProfile.altitude(atDistanceNM: 60), 1000, 1e-6))
        #expect(approx(log.timeFromDeparture(atDistanceNM: 6.25), 300, 1e-6))
        #expect(approx(log.fuelUsed(atDistanceNM: 6.25), 10.0 / 3.0, 1e-6))
        #expect(approx(log.timeFromDeparture(atDistanceNM: 60), log.totalTimeSeconds, 1e-6))
        #expect(log.eta(atDistanceNM: 0) == Fixtures.summerMorning)
    }

    @Test func topOfClimbSpansLegs() throws {
        // First leg 4 NM is shorter than the 6.25 NM climb: TOC falls 2.25 NM into leg 2.
        let route = Fixtures.eastRoute(legs: [4, 20, 36])
        let log = calc.calculate(route: route, departureTime: Fixtures.summerMorning)
        #expect(log.legs.count == 3)
        let first = log.legs[0]
        #expect(approx(first.climbDistanceNM, 4, 1e-6) && approx(first.cruiseDistanceNM, 0, 1e-9))
        #expect(approx(first.endAltitudeFt, 1920, 1e-6))          // 4 NM · 480 ft/NM
        #expect(approx(first.timeSeconds, 192, 1e-6))             // 4 NM at 75 kt
        #expect(approx(first.fuelL, 40 * 192 / 3600, 1e-6))
        let toc = try #require(log.verticalPoints.first { $0.kind == .topOfClimb })
        #expect(toc.legIndex == 1)
        #expect(approx(toc.distanceIntoLegNM, 2.25, 1e-6))
        #expect(approx(toc.distanceFromDepartureNM, 6.25, 1e-6))
        #expect(approx(log.legs[1].climbDistanceNM, 2.25, 1e-6))
        let tod = try #require(log.verticalPoints.first { $0.kind == .topOfDescent })
        #expect(tod.legIndex == 2)
        // Same totals as one straight 60 NM leg in calm air.
        #expect(approx(log.totalDistanceNM, 60, 1e-6))
        #expect(approx(log.totalTimeSeconds, 2131.43, 0.01))
        #expect(approx(log.legs[2].cumulativeDistanceNM, 60, 1e-6))
        #expect(approx(log.legs[1].cumulativeTimeSeconds, 192 + 108 + 17.75 / 105 * 3600, 1e-3))
    }

    @Test func midRouteClimb() throws {
        // 20 NM at 2000 ft then 20 NM at 3000 ft: climb starts AT the waypoint.
        let route = Fixtures.eastRoute(legs: [20, 20], altitudes: [2000, 3000])
        let log = calc.calculate(route: route, departureTime: Fixtures.summerMorning)
        let tocs = log.verticalPoints.filter { $0.kind == .topOfClimb }
        #expect(tocs.count == 2)
        #expect(approx(tocs[0].distanceFromDepartureNM, 2000.0 / 480, 1e-6))   // 4.1667
        #expect(approx(tocs[1].distanceFromDepartureNM, 20 + 1000.0 / 480, 1e-6)) // 22.0833
        #expect(approx(log.altitudeProfile.altitude(atDistanceNM: 20), 2000, 1e-6))
        #expect(approx(log.altitudeProfile.altitude(atDistanceNM: 21), 2480, 1e-6))
        let tod = try #require(log.verticalPoints.first { $0.kind == .topOfDescent })
        #expect(approx(tod.distanceFromDepartureNM, 40 - 22.0 / 3.0, 1e-6))
        #expect(log.legs[0].altitudeFt == 2000 && log.legs[1].altitudeFt == 3000)
    }

    @Test func midRouteDescentReachesLowerLevelAtWaypoint() throws {
        // 20 NM at 3000 ft then 20 NM at 2000 ft (e.g. under a TMA): be at 2000 ft over the waypoint.
        let route = Fixtures.eastRoute(legs: [20, 20], altitudes: [3000, 2000])
        let log = calc.calculate(route: route, departureTime: Fixtures.summerMorning)
        let tods = log.verticalPoints.filter { $0.kind == .topOfDescent }
        #expect(tods.count == 2)
        #expect(approx(tods[0].distanceFromDepartureNM, 20 - 1000.0 / (30000.0 / 110), 1e-6))   // 16.3333
        #expect(approx(tods[1].distanceFromDepartureNM, 40 - 1000.0 / (30000.0 / 110), 1e-6))   // 36.3333
        #expect(approx(log.altitudeProfile.altitude(atDistanceNM: 20), 2000, 1e-6))
        #expect(approx(log.altitudeProfile.altitude(atDistanceNM: 18), 2000 + 2 * 30000.0 / 110, 1e-6))
        #expect(approx(log.legs[0].endAltitudeFt, 2000, 1e-6))
        #expect(approx(log.legs[1].startAltitudeFt, 2000, 1e-6))
    }

    @Test func shortRouteClimbMeetsDescent() throws {
        // 8 NM: 480·s = 1000 + 272.73·(8 − s) → s = 4.2271 NM at 2029 ft — cruise altitude not reached.
        let route = Fixtures.eastRoute(legs: [8])
        let log = calc.calculate(route: route, departureTime: Fixtures.summerMorning)
        let gd = 30000.0 / 110
        let s = (1000 + 8 * gd) / (480 + gd)
        let toc = try #require(log.verticalPoints.first { $0.kind == .topOfClimb })
        let tod = try #require(log.verticalPoints.first { $0.kind == .topOfDescent })
        #expect(approx(s, 4.22705, 1e-4))
        #expect(approx(toc.distanceFromDepartureNM, s, 1e-6))
        #expect(approx(tod.distanceFromDepartureNM, s, 1e-6))
        #expect(approx(toc.altitudeFt, 480 * s, 1e-6))
        #expect(!toc.reachesPlannedAltitude)
        #expect(log.legs[0].cruiseDistanceNM < 1e-9)
    }

    @Test func headwindShortensClimbGradientDistance() throws {
        // Wind 090/15 on an eastbound route: climb GS 60 → 600 ft/NM → TOC at 5 NM;
        // descent GS 95 → 315.79 ft/NM → 6.3333 NM; cruise GS 90.
        let windCalc = NavLogCalculator(aircraft: Fixtures.c172,
                                        windProvider: ConstantWindProvider(Wind(directionTrue: 90, speedKt: 15)),
                                        magneticModel: FixedMagneticModel(0))
        let log = windCalc.calculate(route: Fixtures.eastRoute(legs: [60]), departureTime: Fixtures.summerMorning)
        let leg = try #require(log.legs.first)
        #expect(approx(leg.climbDistanceNM, 5, 1e-6))
        #expect(approx(leg.descentDistanceNM, 2000.0 / (30000.0 / 95), 1e-6))
        #expect(approx(leg.groundSpeedKt, 90, 1e-6))
        #expect(approx(leg.headwindKt, 15, 1e-6))
        let cruise = 60 - 5 - 2000.0 / (30000.0 / 95)
        #expect(approx(leg.timeSeconds, 300 + 240 + cruise / 90 * 3600, 1e-3))
        #expect(approx(leg.wind.speedKt, 15))
    }

    @Test func windIsSampledAtTheRightAltitude() throws {
        // Calm below 2500 ft, 090/15 above: climb (mean 1500 ft) and descent (mean 2000 ft) are calm,
        // cruise at 3000 ft has a 15 kt headwind.
        let provider = LayeredWindProvider(splitFt: 2500, low: .calm, high: Wind(directionTrue: 90, speedKt: 15))
        let windCalc = NavLogCalculator(aircraft: Fixtures.c172, windProvider: provider, magneticModel: FixedMagneticModel(0))
        let leg = try #require(windCalc.calculate(route: Fixtures.eastRoute(legs: [60]), departureTime: Fixtures.summerMorning).legs.first)
        #expect(approx(leg.climbDistanceNM, 6.25, 1e-6))
        #expect(approx(leg.descentDistanceNM, 22.0 / 3.0, 1e-6))
        #expect(approx(leg.groundSpeedKt, 90, 1e-6))
        #expect(approx(leg.timeSeconds, 300 + 240 + (60 - 6.25 - 22.0 / 3.0) / 90 * 3600, 1e-3))
    }

    @Test func crosswindHeadingsAndMagnetic() throws {
        let opts = NavLogOptions(modelClimbAndDescent: false)
        let c = NavLogCalculator(aircraft: Fixtures.c172, windProvider: ConstantWindProvider(Wind(directionTrue: 360, speedKt: 20)),
                                 magneticModel: FixedMagneticModel(2), options: opts)
        var ac = Fixtures.c172
        ac.performance.cruiseTASKt = 100
        let log = NavLogCalculator(aircraft: ac, windProvider: c.windProvider, magneticModel: c.magneticModel, options: opts)
            .calculate(route: Fixtures.eastRoute(legs: [60]), departureTime: Fixtures.summerMorning)
        let leg = try #require(log.legs.first)
        #expect(approx(leg.windCorrectionAngle, -11.537, 1e-3))
        #expect(approx(leg.groundSpeedKt, 97.980, 1e-3))
        #expect(approx(leg.trueHeading, 78.463, 1e-3))
        #expect(approx(leg.magneticHeading, 76.463, 1e-3))
        #expect(approx(leg.timeSeconds, 60 / 97.97959 * 3600, 0.1))
        #expect(log.verticalPoints.isEmpty)
        #expect(leg.segments.count == 1 && leg.segments[0].phase == .cruise)
    }

    @Test func remainingFuelAndElevations() throws {
        let c = NavLogCalculator(aircraft: Fixtures.c172, magneticModel: FixedMagneticModel(0),
                                 options: NavLogOptions(fuelAtTakeoffL: 100))
        let log = c.calculate(route: Fixtures.eastRoute(legs: [30, 30]), departureTime: Fixtures.summerMorning)
        #expect(approx(log.legs[1].remainingFuelL ?? 0, 100 - 18.0619, 1e-3))
        #expect(approx(log.landingFuelL ?? 0, 100 - 18.0619, 1e-3))
        #expect(approx((log.legs[0].remainingFuelL ?? 0) - (log.legs[1].remainingFuelL ?? 0), log.legs[1].fuelL, 1e-9))

        // Elevated aerodromes: climb from 1000 ft (2000 ft → 4.1667 NM), descend to 500 + 1000 ft (1500 ft → 5.5 NM).
        let high = calc.calculate(route: Fixtures.eastRoute(legs: [60], depElevation: 1000, destElevation: 500),
                                  departureTime: Fixtures.summerMorning)
        #expect(approx(high.legs[0].climbDistanceNM, 2000.0 / 480, 1e-6))
        #expect(approx(high.legs[0].descentDistanceNM, 1500.0 / (30000.0 / 110), 1e-6))
        #expect(high.departureElevationFt == 1000 && high.destinationElevationFt == 500)

        // Option overrides win over the waypoint elevations.
        let over = NavLogCalculator(aircraft: Fixtures.c172, options: NavLogOptions(patternAltitudeAboveDestinationFt: 1500,
                                                                                     departureElevationFt: 200, destinationElevationFt: 0))
            .calculate(route: Fixtures.eastRoute(legs: [60], depElevation: 1000, destElevation: 500), departureTime: Fixtures.summerMorning)
        #expect(approx(over.legs[0].climbDistanceNM, 2800.0 / 480, 1e-6))
        #expect(approx(over.descentTargetAltitudeFt, 1500))
    }

    @Test func climbModellingOff() throws {
        let c = NavLogCalculator(aircraft: Fixtures.c172, options: NavLogOptions(modelClimbAndDescent: false))
        let log = c.calculate(route: Fixtures.eastRoute(legs: [60]), departureTime: Fixtures.summerMorning)
        #expect(approx(log.totalTimeSeconds, 60.0 / 105 * 3600, 1e-3))
        #expect(approx(log.totalFuelL, 60.0 / 105 * 30, 1e-6))
        #expect(log.verticalPoints.isEmpty)
        #expect(approx(log.altitudeProfile.altitude(atDistanceNM: 0), 3000))
    }

    @Test func emptySingleAndDegenerateRoutes() throws {
        let empty = calc.calculate(route: Route(), departureTime: Fixtures.summerMorning)
        #expect(empty.legs.isEmpty && empty.totalTimeSeconds == 0 && empty.arrivalTime == Fixtures.summerMorning)
        #expect(empty.altitudeProfile.points.isEmpty)

        let single = Route(waypoints: [RouteWaypoint.airport(Fixtures.ebaw)])
        let one = calc.calculate(route: single, departureTime: Fixtures.summerMorning)
        #expect(one.legs.isEmpty && one.totalDistanceNM == 0)
        #expect(approx(one.departureElevationFt, 39))

        // Duplicate point → zero-length leg: no NaN, no crash, zero time.
        let a = RouteWaypoint.airport(Fixtures.ebaw), b = RouteWaypoint.airport(Fixtures.ebkt)
        let dup = calc.calculate(route: Route(waypoints: [a, a, b]), departureTime: Fixtures.summerMorning)
        #expect(dup.legs.count == 2)
        #expect(dup.legs[0].distanceNM == 0 && dup.legs[0].timeSeconds == 0)
        #expect(dup.totalTimeSeconds.isFinite && dup.totalTimeSeconds > 0)
        #expect(dup.legs.allSatisfy { $0.trueHeading.isFinite && $0.groundSpeedKt.isFinite })
    }

    @Test func realBelgianRouteEBAWtoEBKT() throws {
        // EBAW → EBKT ≈ 52.4 NM on a true course of ~245°.
        let route = Route(waypoints: [RouteWaypoint.airport(Fixtures.ebaw), RouteWaypoint.airport(Fixtures.ebkt)], cruiseAltitudeFt: 2500)
        let log = NavLogCalculator(aircraft: Fixtures.c172, windProvider: ConstantWindProvider(Wind(directionTrue: 240, speedKt: 20)))
            .calculate(route: route, departureTime: Fixtures.summerMorning)
        let leg = try #require(log.legs.first)
        #expect(leg.distanceNM > 51 && leg.distanceNM < 54)
        #expect(leg.trueCourse > 240 && leg.trueCourse < 250)
        #expect(approx(leg.magneticCourse, Geodesy.normalize(leg.trueCourse - leg.magneticVariation), 1e-9))
        #expect(leg.magneticVariation > 0 && leg.magneticVariation < 5)   // easterly variation in Belgium
        #expect(leg.groundSpeedKt < 105 && leg.groundSpeedKt > 80)        // mostly headwind
        // Climb from 39 ft to 2500 ft and descend to 64 + 1000 ft.
        #expect(approx(log.departureElevationFt, 39) && approx(log.descentTargetAltitudeFt, 1064))
        #expect(log.verticalPoints.count == 2)
        #expect(route.title == "EBAW – EBKT" && log.routeTitle == "EBAW – EBKT")
    }

    @Test func unflyableLegsAreFlaggedNotInfinite() throws {
        var slow = Fixtures.c172
        slow.performance.cruiseTASKt = 50
        slow.performance.climbTASKt = 45
        slow.performance.descentTASKt = 55
        let log = NavLogCalculator(aircraft: slow, windProvider: ConstantWindProvider(Wind(directionTrue: 90, speedKt: 60)))
            .calculate(route: Fixtures.eastRoute(legs: [20]), departureTime: Fixtures.summerMorning)
        #expect(log.hasUnflyableLegs)
        #expect(!log.legs[0].isFlyable)
        #expect(log.totalTimeSeconds.isFinite && log.totalFuelL.isFinite)
        #expect(NavLogExporter.plainText(log).contains("!"))
    }

    @Test func brokenWindProviderFallsBackToCalm() {
        let broken = NavLogCalculator(aircraft: Fixtures.c172, windProvider: BrokenWindProvider())
            .calculate(route: Fixtures.eastRoute(legs: [60]), departureTime: Fixtures.summerMorning)
        let calm = NavLogCalculator(aircraft: Fixtures.c172)
            .calculate(route: Fixtures.eastRoute(legs: [60]), departureTime: Fixtures.summerMorning)
        #expect(approx(broken.totalTimeSeconds, calm.totalTimeSeconds, 1e-9))
    }

    @Test func zeroClimbRateMeansInstantClimb() {
        var ac = Fixtures.c172
        ac.performance.climbRateFpm = 0
        ac.performance.descentRateFpm = -5
        let log = NavLogCalculator(aircraft: ac).calculate(route: Fixtures.eastRoute(legs: [30]), departureTime: Fixtures.summerMorning)
        #expect(log.totalTimeSeconds.isFinite)
        #expect(approx(log.legs[0].cruiseDistanceNM, 30, 1e-9))
        #expect(approx(log.altitudeProfile.altitude(atDistanceNM: 0.001), 3000, 1e-6))
    }

    @Test func altitudeProfileHelpers() {
        let profile = NavLogAltitudeProfile(points: [
            NavLogProfilePoint(distanceNM: 0, altitudeFt: 0), NavLogProfilePoint(distanceNM: 10, altitudeFt: 3000),
            NavLogProfilePoint(distanceNM: 20, altitudeFt: 3000), NavLogProfilePoint(distanceNM: 20, altitudeFt: 2000),
            NavLogProfilePoint(distanceNM: 30, altitudeFt: 2000),
        ])
        #expect(approx(profile.altitude(atDistanceNM: 5), 1500))
        #expect(approx(profile.altitude(atDistanceNM: 20), 2000))           // value after the step
        #expect(approx(profile.altitude(atDistanceNM: -5), 0))
        #expect(approx(profile.altitude(atDistanceNM: 99), 2000))
        #expect(profile.altitudeRange(fromNM: 5, toNM: 25) == 1500...3000)
        // Between 1500 and 2500 ft: climbing 5…8.333 NM, then level at 2000 from 20 NM.
        let inside = profile.intervals(withinLowerFt: 1500, upperFt: 2500, fromNM: 0, toNM: 30)
        #expect(inside.count == 2)
        #expect(approx(inside[0].lowerBound, 5, 1e-9) && approx(inside[0].upperBound, 25.0 / 3, 1e-9))
        #expect(approx(inside[1].lowerBound, 20, 1e-9) && approx(inside[1].upperBound, 30, 1e-9))
        // Unlimited upper limit.
        let above = profile.intervals(withinLowerFt: 2900, upperFt: .infinity, fromNM: 0, toNM: 30)
        #expect(above.count == 1 && approx(above[0].lowerBound, 29.0 / 3, 1e-9) && approx(above[0].upperBound, 20, 1e-9))
        #expect(NavLogAltitudeProfile(points: []).altitude(atDistanceNM: 3) == 0)
    }
}
