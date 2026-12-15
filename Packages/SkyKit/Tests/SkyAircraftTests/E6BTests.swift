import Foundation
import Testing
import SkyCore
@testable import SkyAircraft

@Suite struct E6BWindTriangleTests {
    @Test func crosswindFromTheLeft() throws {
        // TC 090, TAS 100, wind 360/20: WCA = asin(−0.2) = −11.537°, TH 078.5, GS = 100·cos(11.537°) = 97.98.
        let w = try #require(E6B.windTriangle(trueCourse: 90, trueAirspeedKt: 100, wind: Wind(directionTrue: 360, speedKt: 20)))
        #expect(near(w.windCorrectionAngle, -11.536959, 1e-6))
        #expect(near(w.trueHeading, 78.463041, 1e-6))
        #expect(near(w.groundSpeedKt, 97.979590, 1e-6))
        #expect(near(w.crosswindKt, -20, 1e-9))
        #expect(near(w.headwindKt, 0, 1e-9))
        #expect(near(w.magneticHeading(variation: 2), 76.463041, 1e-6))
        #expect(near(w.time(forDistanceNM: 97.979590) ?? 0, 3600, 1e-3))
    }

    @Test func headAndTailWinds() throws {
        let head = try #require(E6B.windTriangle(trueCourse: 270, trueAirspeedKt: 100, wind: Wind(directionTrue: 270, speedKt: 20)))
        #expect(near(head.groundSpeedKt, 80, 1e-9) && near(head.windCorrectionAngle, 0, 1e-9))
        #expect(near(head.trueHeading, 270, 1e-9))
        let tail = try #require(E6B.windTriangle(trueCourse: 270, trueAirspeedKt: 100, wind: Wind(directionTrue: 90, speedKt: 20)))
        #expect(near(tail.groundSpeedKt, 120, 1e-9))
        #expect(near(tail.headwindKt, -20, 1e-9))
    }

    @Test func wrapAroundNorth() throws {
        // TC 359 with wind from the east → heading right of course, wrapping past 360.
        let w = try #require(E6B.windTriangle(trueCourse: 359, trueAirspeedKt: 100, wind: Wind(directionTrue: 90, speedKt: 20)))
        #expect(w.trueHeading < 20)
        #expect(near(w.trueHeading, Geodesy.normalize(359 + w.windCorrectionAngle), 1e-9))
        let zero = try #require(E6B.windTriangle(trueCourse: 360, trueAirspeedKt: 100, wind: .calm))
        #expect(zero.trueHeading == 0 && zero.trueCourse == 0)
        let negative = try #require(E6B.windTriangle(trueCourse: -90, trueAirspeedKt: 100, wind: .calm))
        #expect(near(negative.trueHeading, 270, 1e-9))
    }

    @Test func impossibleTriangles() {
        #expect(E6B.windTriangle(trueCourse: 90, trueAirspeedKt: 10, wind: Wind(directionTrue: 0, speedKt: 20)) == nil)
        #expect(E6B.windTriangle(trueCourse: 90, trueAirspeedKt: 0, wind: .calm) == nil)
        #expect(E6B.windTriangle(trueCourse: 90, trueAirspeedKt: -50, wind: .calm) == nil)
        #expect(E6B.windTriangle(trueCourse: 90, trueAirspeedKt: 20, wind: Wind(directionTrue: 90, speedKt: 30)) == nil)
        #expect(E6B.windTriangle(trueCourse: .nan, trueAirspeedKt: 100, wind: .calm) == nil)
    }

    /// Forward then inverse returns the wind — EBAW→EBKT-like and EBGB→EBSP-like legs.
    @Test(arguments: [
        (252.0, 105.0, 240.0, 18.0),   // Antwerp → Kortrijk, westerly wind
        (128.0, 95.0, 300.0, 25.0),    // Grimbergen → Spa, tailwind
        (2.0, 110.0, 350.0, 12.0),     // across north
        (180.0, 60.0, 90.0, 30.0),     // slow ULM, strong crosswind
        (45.0, 120.0, 0.0, 0.0),       // calm
    ])
    func forwardThenInverseReturnsWind(tc: Double, tas: Double, dir: Double, speed: Double) throws {
        let wind = Wind(directionTrue: dir, speedKt: speed)
        let tri = try #require(E6B.windTriangle(trueCourse: tc, trueAirspeedKt: tas, wind: wind))
        let found = try #require(E6B.wind(trueHeading: tri.trueHeading, trueAirspeedKt: tas, trackTrue: tc,
                                          groundSpeedKt: tri.groundSpeedKt))
        #expect(near(found.speedKt, speed, 1e-9))
        if speed > 0 { #expect(abs(Geodesy.angleDifference(found.directionTrue, dir)) < 1e-7) }
        // Dead reckoning from the heading gives back the course and ground speed.
        let dr = try #require(E6B.groundVector(trueHeading: tri.trueHeading, trueAirspeedKt: tas, wind: wind))
        #expect(abs(Geodesy.angleDifference(dr.trackTrue, tc)) < 1e-7)
        #expect(near(dr.groundSpeedKt, tri.groundSpeedKt, 1e-9))
        #expect(near(dr.driftAngle, -tri.windCorrectionAngle, 1e-7))
    }

    @Test func groundVectorEdgeCases() throws {
        // Hovering: TAS equals a direct headwind.
        let hover = try #require(E6B.groundVector(trueHeading: 90, trueAirspeedKt: 20, wind: Wind(directionTrue: 90, speedKt: 20)))
        #expect(near(hover.groundSpeedKt, 0, 1e-9))
        #expect(hover.trackTrue == 90)
        #expect(E6B.groundVector(trueHeading: 90, trueAirspeedKt: -1, wind: .calm) == nil)
        #expect(E6B.wind(trueHeading: 90, trueAirspeedKt: 100, trackTrue: 90, groundSpeedKt: 100) == .calm)
        #expect(E6B.wind(trueHeading: 90, trueAirspeedKt: 100, trackTrue: .nan, groundSpeedKt: 100) == nil)
    }

    @Test func windComponents() {
        // METAR 250/15G25 on runway 25 (true 250): straight headwind.
        let rw25 = E6B.windComponents(wind: Wind(directionTrue: 250, speedKt: 15, gustKt: 25), referenceDirection: 250)
        #expect(near(rw25.headwindKt, 15, 1e-9) && near(rw25.crosswindKt, 0, 1e-9))
        #expect(near(rw25.gustHeadwindKt ?? 0, 25, 1e-9))
        #expect(rw25.crosswindSide == .noCrosswind)
        #expect(rw25.summary == "H 15 · X 0")
        let gusty = E6B.windComponents(wind: Wind(directionTrue: 280, speedKt: 10, gustKt: 20), referenceDirection: 250)
        #expect(gusty.summary == "H 9 · X 5R (G 10R)")
        // Same wind on runway 07: tailwind.
        let rw07 = E6B.windComponents(wind: Wind(directionTrue: 250, speedKt: 15, gustKt: 25), referenceDirection: 70)
        #expect(near(rw07.tailwindKt, 15, 1e-9) && near(rw07.maxTailwindKt, 25, 1e-9))
        // 220/12 on runway 25: from the left, 30° off: H 10.4, X 6L.
        let left = E6B.windComponents(wind: Wind(directionTrue: 220, speedKt: 12), referenceDirection: 250)
        #expect(left.crosswindSide == .left)
        #expect(near(left.maxCrosswindKt, 6, 1e-9))
        #expect(left.summary == "H 10 · X 6L")
        // Calm with a gust value keeps the direction.
        let calmGust = E6B.windComponents(wind: Wind(directionTrue: 340, speedKt: 0, gustKt: 10), referenceDirection: 250)
        #expect(near(calmGust.gustCrosswindKt ?? 0, 10, 1e-9))
    }
}

@Suite struct E6BAtmosphereTests {
    @Test func airspeeds() {
        let tas = E6B.trueAirspeed(calibratedKt: 100, pressureAltitudeFt: 5000, oatC: 5.1)
        #expect(near(tas, 107.7, 0.5))
        #expect(near(E6B.calibratedAirspeed(trueKt: tas, pressureAltitudeFt: 5000, oatC: 5.1), 100, 1e-9))
        let fromIAS = E6B.trueAirspeed(indicatedKt: 97, instrumentCorrectionKt: 3, pressureAltitudeFt: 5000, oatC: 5.1)
        #expect(near(fromIAS, tas, 1e-9))
        // Sea level ISA: TAS = CAS.
        #expect(near(E6B.trueAirspeed(calibratedKt: 90, pressureAltitudeFt: 0, oatC: 15), 90, 1e-9))
    }

    @Test func pressureAltitudeExactVersusRuleOfThumb() {
        // QNH 1003 at sea level: exact ≈ 281 ft, "30 ft per hPa" gives 307.5 ft.
        #expect(near(E6B.pressureAltitude(elevationFt: 0, qnhHPa: 1003), 280.97, 0.05))
        #expect(near(E6B.pressureAltitudeRuleOfThumb(elevationFt: 0, qnhHPa: 1003), 307.5, 1e-9))
        #expect(near(E6B.pressureAltitudeRuleOfThumb(elevationFt: 100, qnhHPa: 1023.25, feetPerHPa: 27), -170, 1e-9))
        #expect(near(E6B.feetPerHectopascal(atPressureAltitudeFt: 0), 27.30, 0.01))
        #expect(near(E6B.feetPerHectopascal(atPressureAltitudeFt: 5000), 31.68, 0.01))
        #expect(near(E6B.feetPerHectopascal(atPressureAltitudeFt: 10_000), 36.97, 0.01))
    }

    @Test func densityAltitude() {
        let rule = E6B.densityAltitude(pressureAltitudeFt: 2000, oatC: 31.04)
        #expect(near(rule, 4376, 5))
        let exact = E6B.densityAltitudeExact(pressureAltitudeFt: 2000, oatC: 31.04)
        // Exact ≈ 4 274 ft: the rule of thumb is ~100 ft (≈ 2.3 %) high, i.e. conservative.
        #expect(near(exact, 4274, 10))
        #expect(exact < rule)
        #expect(abs(exact - rule) / rule < 0.03)
        // At ISA the two agree.
        let isaRule = E6B.densityAltitude(pressureAltitudeFt: 2000, oatC: 11.04)
        let isaExact = E6B.densityAltitudeExact(pressureAltitudeFt: 2000, oatC: 11.04)
        #expect(near(isaExact, isaRule, 5))
        // ISA sea level → 0 ft.
        #expect(near(E6B.densityAltitudeExact(pressureAltitudeFt: 0, oatC: 15), 0, 1))
        #expect(E6B.densityAltitudeExact(pressureAltitudeFt: 0, oatC: -300).isNaN)
    }

    @Test func cloudBase() {
        let b = E6B.cloudBase(temperatureC: 20, dewPointC: 12, stationElevationFt: 191)
        #expect(near(b.heightAGLFt, 3200, 1e-9))
        #expect(near(b.altitudeAMSLFt, 3391, 1e-9))
        // Dew point above temperature (bad data) → 0, never negative.
        #expect(E6B.cloudBase(temperatureC: 10, dewPointC: 12).heightAGLFt == 0)
    }
}

@Suite struct E6BComputerTests {
    @Test func timeSpeedDistance() throws {
        let t = try #require(E6B.solveTimeSpeedDistance(distanceNM: 120, speedKt: 100))
        #expect(near(t.timeSeconds, 4320, 1e-9))
        #expect(t.timeText == "1:12")
        let s = try #require(E6B.solveTimeSpeedDistance(distanceNM: 60, timeSeconds: 1800))
        #expect(near(s.speedKt, 120, 1e-9))
        let d = try #require(E6B.solveTimeSpeedDistance(speedKt: 90, timeSeconds: 2400))
        #expect(near(d.distanceNM, 60, 1e-9))
        #expect(E6B.solveTimeSpeedDistance(distanceNM: 60) == nil)
        #expect(E6B.solveTimeSpeedDistance(distanceNM: 60, speedKt: 0) == nil)
        #expect(E6B.solveTimeSpeedDistance(distanceNM: 60, timeSeconds: 0) == nil)
        #expect(E6B.solveTimeSpeedDistance(distanceNM: .nan, speedKt: 100) == nil)
        #expect(E6B.time(distanceNM: 0, speedKt: 100) == 0)
    }

    @Test func fuel() throws {
        #expect(near(E6B.fuelBurn(flowLph: 30, timeSeconds: 5400), 45, 1e-9))
        #expect(near(E6B.endurance(fuelL: 140, flowLph: 30) ?? 0, 140.0 / 30 * 3600, 1e-9))
        #expect(near(E6B.endurance(fuelL: 140, flowLph: 30, reserveL: 20) ?? 0, 4 * 3600, 1e-9))
        #expect(E6B.endurance(fuelL: 140, flowLph: 0) == nil)
        #expect(E6B.endurance(fuelL: 10, flowLph: 30, reserveL: 20) == 0)
        #expect(near(E6B.range(fuelL: 120, flowLph: 30, groundSpeedKt: 100) ?? 0, 400, 1e-9))
        #expect(near(E6B.fuelRequired(distanceNM: 150, groundSpeedKt: 100, flowLph: 32) ?? 0, 48, 1e-9))
        #expect(E6B.fuelRequired(distanceNM: 150, groundSpeedKt: 0, flowLph: 32) == nil)
        let f = try #require(E6B.solveFuel(fuelL: 45, timeSeconds: 5400))
        #expect(near(f.flowLph, 30, 1e-9))
        let g = try #require(E6B.solveFuel(flowLph: 30, timeSeconds: 3600))
        #expect(near(g.fuelL, 30, 1e-9))
        let h = try #require(E6B.solveFuel(fuelL: 60, flowLph: 30))
        #expect(near(h.timeSeconds, 7200, 1e-9))
        #expect(E6B.solveFuel(fuelL: 60) == nil)
        #expect(near(E6B.fuelMassKg(liters: 100), 72, 1e-9))
        #expect(near(E6B.fuelMassKg(liters: 100, fuelType: .jetA1), 80, 1e-9))
        #expect(near(E6B.fuelLiters(massKg: 84, densityKgPerL: 0.84) ?? 0, 100, 1e-9))
        #expect(E6B.fuelLiters(massKg: 10, fuelType: .electric) == nil)
    }

    @Test func oneInSixty() throws {
        // 2 NM right of track after 30 NM, 20 NM to go.
        let c = try #require(E6B.oneInSixty(offTrackNM: 2, distanceFlownNM: 30, distanceRemainingNM: 20))
        #expect(near(c.trackErrorDeg, 4, 1e-12))
        #expect(near(c.closingAngleDeg ?? 0, 6, 1e-12))
        #expect(near(c.headingChangeToDestinationDeg ?? 0, 10, 1e-12))
        #expect(near(c.headingChangeToRegainTrackDeg, 8, 1e-12))
        #expect(c.turnDirection == .left)
        #expect(near(c.exactTrackErrorDeg, 3.814075, 1e-6))
        let leftOff = try #require(E6B.oneInSixty(offTrackNM: -1, distanceFlownNM: 15))
        #expect(leftOff.turnDirection == .right && leftOff.closingAngleDeg == nil)
        #expect(E6B.oneInSixty(offTrackNM: 0, distanceFlownNM: 10)?.turnDirection == .onTrack)
        #expect(E6B.oneInSixty(offTrackNM: 1, distanceFlownNM: 0) == nil)
    }

    @Test func turns() throws {
        // 100 kt, 30° bank: r = 51.444² / (9.80665 · tan 30°) = 467.43 m, rate 6.31°/s.
        let t = try #require(E6B.turn(trueAirspeedKt: 100, bankAngleDeg: 30))
        #expect(near(t.radiusM, 467.430358, 1e-5))
        #expect(near(t.radiusNM, 0.252392, 1e-6))
        #expect(near(t.rateDegPerSecond, 6.305858, 1e-6))
        #expect(near(t.timeFor360Seconds, 360 / 6.305858, 1e-3))
        #expect(near(t.loadFactor, 1 / cos(30 * Double.pi / 180), 1e-12))
        #expect(near(t.stallSpeedFactor, 1.074570, 1e-6))
        #expect(E6B.turn(trueAirspeedKt: 100, bankAngleDeg: 0) == nil)
        #expect(E6B.turn(trueAirspeedKt: 100, bankAngleDeg: 90) == nil)
        #expect(E6B.turn(trueAirspeedKt: 0, bankAngleDeg: 30) == nil)
        // Rate-one bank at 100 kt: exact 15.36°, rule of thumb 17°.
        #expect(near(E6B.bankAngleForRateOneTurn(trueAirspeedKt: 100) ?? 0, 15.358847, 1e-6))
        #expect(E6B.bankAngleForRateOneTurnRuleOfThumb(trueAirspeedKt: 100) == 17)
        // Round trip: the bank for the computed rate gives back the bank.
        #expect(near(E6B.bankAngle(forTurnRateDegPerSecond: t.rateDegPerSecond, trueAirspeedKt: 100) ?? 0, 30, 1e-9))
        #expect(E6B.bankAngle(forTurnRateDegPerSecond: 0, trueAirspeedKt: 100) == nil)
    }

    @Test func descentPlanning() throws {
        // 3000 ft to lose at 120 kt GS and 500 ft/min: 6 min, 12 NM.
        let d = try #require(E6B.descent(altitudeToLoseFt: 3000, groundSpeedKt: 120, descentRateFpm: 500))
        #expect(near(d.timeSeconds, 360, 1e-9))
        #expect(near(d.distanceNM, 12, 1e-9))
        #expect(near(d.feetPerNM, 250, 1e-9))
        // 3° path: 318.4 ft/NM → 9.42 NM; ROD 636.9 ft/min at 120 kt.
        let p = try #require(E6B.descentOnPath(altitudeToLoseFt: 3000, groundSpeedKt: 120))
        #expect(near(p.distanceNM, 9.421054, 1e-6))
        #expect(near(p.descentRateFpm, 636.871439, 1e-5))
        #expect(near(p.pathAngleDeg, 3, 1e-9))
        #expect(E6B.descent(altitudeToLoseFt: 3000, groundSpeedKt: 0, descentRateFpm: 500) == nil)
        #expect(E6B.descent(altitudeToLoseFt: 3000, groundSpeedKt: 100, descentRateFpm: 0) == nil)
        #expect(E6B.descent(altitudeToLoseFt: -1, groundSpeedKt: 100, descentRateFpm: 500) == nil)
        let none = try #require(E6B.descent(altitudeToLoseFt: 0, groundSpeedKt: 100, descentRateFpm: 500))
        #expect(none.distanceNM == 0 && none.feetPerNM == 0)
        // Climb gradient helpers.
        #expect(near(E6B.climbRateRequired(gradientFtPerNM: 300, groundSpeedKt: 80), 400, 1e-9))
        #expect(near(E6B.climbGradient(rateFpm: 400, groundSpeedKt: 80) ?? 0, 300, 1e-9))
        #expect(E6B.climbGradient(rateFpm: 400, groundSpeedKt: 0) == nil)
        #expect(near(E6B.gradientPercent(feetPerNM: E6B.feetPerNauticalMile / 20), 5, 1e-9))
    }

    @Test func glide() {
        // 3000 ft at 1:9 → 27 000 ft = 4.44 NM.
        #expect(near(E6B.glideDistanceNM(heightFt: 3000, glideRatio: 9), 4.443629, 1e-6))
        #expect(near(E6B.glideDistanceNM(heightFt: 3000, glideRatio: 9, glideTrueAirspeedKt: 70, headwindKt: 20) ?? 0,
                     4.443629 * 50 / 70, 1e-6))
        #expect(near(E6B.glideDistanceNM(heightFt: 3000, glideRatio: 9, glideTrueAirspeedKt: 70, headwindKt: -14) ?? 0,
                     4.443629 * 84 / 70, 1e-6))
        #expect(E6B.glideDistanceNM(heightFt: 3000, glideRatio: 9, glideTrueAirspeedKt: 40, headwindKt: 60) == 0)
        #expect(E6B.glideDistanceNM(heightFt: -100, glideRatio: 9) == 0)
        #expect(E6B.glideDistanceNM(heightFt: 1000, glideRatio: 9, glideTrueAirspeedKt: 0, headwindKt: 0) == nil)
    }

    @Test func conversions() {
        #expect(near(E6B.convert(1, .nauticalMilesToKilometres), 1.852, 1e-12))
        #expect(near(E6B.convert(100, .knotsToKilometresPerHour), 185.2, 1e-9))
        #expect(near(E6B.convert(1013.25, .hectopascalsToInchesOfMercury), 29.92, 0.005))
        #expect(near(E6B.convert(0, .celsiusToFahrenheit), 32, 1e-12))
        #expect(near(E6B.convert(1000, .feetToMetres), 304.8, 1e-9))
        #expect(near(E6B.convert(1, .usGallonsToLitres), 3.785411784, 1e-12))
        #expect(near(E6B.convert(100, .kilogramsToPounds), 220.462262, 1e-6))
        #expect(near(E6B.convert(500, .feetPerMinuteToMetresPerSecond), 2.54, 1e-9))
        #expect(E6B.Conversion.nauticalMilesToKilometres.title == "NM → km")
        for c in E6B.Conversion.allCases {
            #expect(c.inverse.inverse == c)
            #expect(near(c.inverse.apply(c.apply(123.4)), 123.4, 1e-9))
            #expect(c.symbols.from == c.inverse.symbols.to)
        }
    }
}
