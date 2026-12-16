import Foundation
import Testing
import SkyCore
@testable import SkyNav

private typealias F = NavFixtures

/// Best glide 65 kt TAS (fixed, so the numbers are easy to check), ratio 9, 1000 ft safety height.
/// Sink = 65 × 6076.115 / 60 / 9 = 731.384 ft/min; from 3000 ft over flat 0 ft terrain the
/// usable 2000 ft last 164.07 s → 2.962419 NM in still air.
private func calculator(terrain: (any ElevationProvider)? = nil) -> GlideRangeCalculator {
    GlideRangeCalculator(configuration: .init(bestGlideTASKt: 65, glideRatio: 9, safetyHeightFt: 1000), elevationProvider: terrain)
}

private let overFlanders = Coordinate(50.90, 3.60)

@Suite struct GlideRangeTests {
    @Test func calmAirRingIsACircle() {
        let r = calculator().glideRange(from: overFlanders, altitudeFt: 3000, groundElevationFt: 0)
        #expect(near(r.sinkRateFpm, 731.384271, 1e-5))
        #expect(near(r.timeAloftSeconds, 164.072437, 1e-5))
        #expect(near(r.stillAirRangeNM, 2.962419, 1e-6))
        #expect(r.floorFt == 1000)
        #expect(r.samples.count == 36)
        #expect(r.ring.count == 37)
        #expect(r.ring.first == r.ring.last)
        #expect(near(r.maximumRangeNM - r.minimumRangeNM, 0, 1e-9))
        for s in r.samples {
            #expect(near(s.distanceNM, 2.962419, 1e-6))
            #expect(near(Geodesy.distanceNM(overFlanders, s.endpoint), 2.962419, 1e-6))
        }
        #expect(!r.isEmpty)
        #expect(r.contains(Geodesy.destination(from: overFlanders, bearing: 123, distanceNM: 2.9)))
        #expect(!r.contains(Geodesy.destination(from: overFlanders, bearing: 123, distanceNM: 3.0)))
        #expect(r.contains(overFlanders))
    }

    @Test func windStretchesTheRingDownwind() {
        // Wind 270°/20 kt (from the west): GS east 85 kt, west 45 kt, north/south 61.85 kt.
        let r = calculator().glideRange(from: overFlanders, altitudeFt: 3000, wind: Wind(directionTrue: 270, speedKt: 20),
                                        groundElevationFt: 0)
        #expect(near(r.rangeNM(towardBearing: 90), 3.873933, 1e-5))
        #expect(near(r.rangeNM(towardBearing: 270), 2.050905, 1e-5))
        #expect(near(r.rangeNM(towardBearing: 0), 2.818700, 1e-5))
        #expect(near(r.rangeNM(towardBearing: 180), r.rangeNM(towardBearing: 0), 1e-9))
        #expect(near(r.maximumRangeNM, 3.873933, 1e-5))
        #expect(near(r.minimumRangeNM, 2.050905, 1e-5))
        // Symmetric about the wind axis.
        for b in stride(from: 10.0, through: 170, by: 10) {
            #expect(near(r.rangeNM(towardBearing: 90 - b), r.rangeNM(towardBearing: 90 + b), 1e-9))
        }
        // Interpolation between samples (40° and 50°).
        let mid = (r.samples[4].distanceNM + r.samples[5].distanceNM) / 2
        #expect(near(r.rangeNM(towardBearing: 45), mid, 1e-12))
        #expect(near(r.rangeNM(towardBearing: 365), r.rangeNM(towardBearing: 5), 1e-12))
        // The downwind point at 3.8 NM is reachable, upwind at 2.2 NM is not.
        #expect(r.contains(Geodesy.destination(from: overFlanders, bearing: 90, distanceNM: 3.8)))
        #expect(!r.contains(Geodesy.destination(from: overFlanders, bearing: 270, distanceNM: 2.2)))
    }

    @Test func galeStrongerThanGlideSpeedEmptiesTheUpwindSide() {
        let r = calculator().glideRange(from: overFlanders, altitudeFt: 3000, wind: Wind(directionTrue: 270, speedKt: 70),
                                        groundElevationFt: 0)
        #expect(r.rangeNM(towardBearing: 270) == 0)
        #expect(r.samples[27].endpoint == overFlanders)
        #expect(near(r.rangeNM(towardBearing: 90), 135.0 * 164.072437 / 3600, 1e-5))
    }

    @Test func belowTheSafetyHeightThereIsNoRing() {
        let r = calculator().glideRange(from: overFlanders, altitudeFt: 900, groundElevationFt: 0)
        #expect(r.isEmpty)
        #expect(r.timeAloftSeconds == 0)
        #expect(r.maximumRangeNM == 0)
        #expect(!r.contains(overFlanders))
        let nan = calculator().glideRange(from: overFlanders, altitudeFt: .nan)
        #expect(nan.isEmpty)
    }

    @Test func terrainRaisesTheFloor() {
        // Flat 500 ft terrain: floor 1500 ft, 1500 ft usable → 2.221814 NM.
        let flat = calculator(terrain: ConstantElevationProvider(500)).glideRange(from: overFlanders, altitudeFt: 3000)
        #expect(near(flat.floorFt, 1500))
        #expect(near(flat.stillAirRangeNM, 2.221814, 1e-6))
        for s in flat.samples { #expect(near(s.distanceNM, 2.221814, 1e-6)) }
    }

    @Test func ridgeCutsTheRingShort() {
        // Ardennes-style ridge (2500 ft) from 1.1 NM north; marching every 0.25 NM: between the
        // 1.00 NM sample (margin 1324.9 ft) and the 1.25 NM sample (margin −1343.9 ft) → 1.1241 NM.
        let start = Coordinate(50.30, 5.60)
        let ridge = RidgeElevationProvider(latitude: start.latitude + 1.1 / nmPerDegreeLatitude, lowFt: 0, highFt: 2500)
        let r = calculator(terrain: ridge).glideRange(from: start, altitudeFt: 3000)
        #expect(near(r.rangeNM(towardBearing: 0), 1.124109, 1e-5))
        #expect(near(r.rangeNM(towardBearing: 180), 2.962419, 1e-6))
        #expect(near(r.rangeNM(towardBearing: 90), 2.962419, 1e-6))
        #expect(r.rangeNM(towardBearing: 20) < 2.962419)
    }

    @Test func trueAirspeedFromIndicatedAtMidHeight() {
        let calc = GlideRangeCalculator()
        // 65 KIAS at a mid-height of 2000 ft ISA ≈ 66.9 kt TAS.
        let tas = calc.trueAirspeedKt(altitudeFt: 3000, floorFt: 1000)
        #expect(near(tas, 66.94, 0.3))
        #expect(tas > 65)
        #expect(near(calc.trueAirspeedKt(altitudeFt: 0, floorFt: 1000), 65, 0.05), "floor above altitude: sea level")
        #expect(calculator().trueAirspeedKt(altitudeFt: 9000, floorFt: 0) == 65)
        let profile = GlideRangeCalculator.Configuration(performance: AircraftPerformance())
        #expect(profile.bestGlideKIAS == 65 && profile.glideRatio == 9)
        #expect(GlideRangeCalculator(configuration: .init(glideRatio: 0)).sinkRateFpm(trueAirspeedKt: 65) == 0)
    }

    @Test func configurationDecodesLeniently() throws {
        let json = #"{"glideRatio": 11, "bestGlideTASKt": 70, "safetyHeightFt": "high"}"#
        let c = try JSONDecoder().decode(GlideRangeCalculator.Configuration.self, from: Data(json.utf8))
        #expect(c.glideRatio == 11)
        #expect(c.bestGlideTASKt == 70)
        #expect(c.safetyHeightFt == 1000)
        #expect(c.bearingStepDegrees == 10)
    }
}

@Suite struct GlideReachTests {
    let field = Geodesy.destination(from: overFlanders, bearing: 90, distanceNM: 2)

    @Test func calmReach() {
        let r = calculator().reach(field, targetElevationFt: 0, from: overFlanders, altitudeFt: 3000)
        #expect(near(r.distanceNM, 2, 1e-9))
        #expect(nearAngle(r.bearingTrue, 90, 1e-6))
        #expect(near(r.timeSeconds, 110.769231, 1e-5))
        #expect(near(r.arrivalAltitudeFt, 1649.752114, 1e-5))
        #expect(near(r.arrivalHeightFt, 1649.752114, 1e-5))
        #expect(near(r.marginFt, 649.752114, 1e-5))
        #expect(r.isReachable)
        #expect(r.summary == "Arrive 1650 ft AAL")
    }

    @Test func headwindDecidesReachability() {
        let into20 = calculator().reach(field, targetElevationFt: 0, from: overFlanders, altitudeFt: 3000,
                                        wind: Wind(directionTrue: 90, speedKt: 20))
        #expect(near(into20.groundSpeedKt, 45, 1e-9))
        #expect(near(into20.marginFt, 49.641943, 1e-5))
        #expect(into20.isReachable)
        let into25 = calculator().reach(field, targetElevationFt: 0, from: overFlanders, altitudeFt: 3000,
                                        wind: Wind(directionTrue: 90, speedKt: 25))
        #expect(near(into25.marginFt, -194.152814, 1e-5))
        #expect(!into25.isReachable)
        #expect(into25.summary == "Short by 194 ft")
        let gale = calculator().reach(field, targetElevationFt: 0, from: overFlanders, altitudeFt: 3000,
                                      wind: Wind(directionTrue: 90, speedKt: 70))
        #expect(gale.groundSpeedKt == 0)
        #expect(gale.timeSeconds == nil)
        #expect(!gale.isReachable)
        #expect(gale.summary == "Cannot reach (wind)")
        // Lower required arrival height makes the 25 kt case work.
        let relaxed = calculator().reach(field, targetElevationFt: 0, from: overFlanders, altitudeFt: 3000,
                                         wind: Wind(directionTrue: 90, speedKt: 25), requiredArrivalHeightFt: 500)
        #expect(relaxed.isReachable)
    }

    @Test func airportElevationAndTerrain() {
        // EBKT (64 ft) from 5 NM west at 4000 ft, calm: 276.92 s → 3375.46 ft lost.
        let from = Geodesy.destination(from: F.ebkt.coordinate, bearing: 270, distanceNM: 5)
        let r = calculator().reach(airport: F.ebkt, from: from, altitudeFt: 4000)
        #expect(near(r.timeSeconds, 5.0 / 65 * 3600, 1e-6))
        #expect(near(r.arrivalHeightFt, 4000 - 731.384271 * (5.0 / 65 * 60) - 64, 1e-4))
        #expect(!r.isReachable, "arrives 560 ft AAL, below the 1000 ft required")
        #expect(r.summary == "Short by 440 ft")
        // 1000 ft high ground under the whole glide: the path (3000 → 1650 ft) stays ≥ 650 ft clear.
        let plateau = RidgeElevationProvider(latitude: overFlanders.latitude - 1, lowFt: 0, highFt: 1000)
        let clear = calculator(terrain: plateau).reach(field, targetElevationFt: 0, from: overFlanders, altitudeFt: 3000)
        #expect(clear.isTerrainClear)
        #expect(clear.isReachable)
        // 2000 ft ground: the glide path sinks below terrain + 200 ft on the way.
        let wall = RidgeElevationProvider(latitude: overFlanders.latitude - 1, lowFt: 0, highFt: 2000)
        let tooLow = calculator(terrain: wall).reach(field, targetElevationFt: 0, from: overFlanders, altitudeFt: 3000)
        #expect(!tooLow.isTerrainClear)
        #expect(!tooLow.isReachable)
        #expect(tooLow.summary == "Terrain on the glide path")
    }

    @Test func overheadTheTarget() {
        let r = calculator().reach(overFlanders, targetElevationFt: 100, from: overFlanders, altitudeFt: 1500)
        #expect(r.distanceNM == 0)
        #expect(r.timeSeconds == 0)
        #expect(near(r.arrivalHeightFt, 1400))
        #expect(r.isReachable)
    }
}
