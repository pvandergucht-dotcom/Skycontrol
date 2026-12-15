import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

@Suite struct WindTriangleTests {
    @Test func classicCrosswindExample() {
        // TC 090, TAS 100, wind 360/20 → WCA = asin(-0.2) = -11.537°, GS = 100·cos(11.537°) = 97.980 kt.
        let s = NavLogWindTriangle.solve(trueCourse: 90, trueAirspeedKt: 100, wind: Wind(directionTrue: 360, speedKt: 20))
        #expect(approx(s.windCorrectionAngle, -11.5370, 1e-3))
        #expect(approx(s.groundSpeedKt, 97.980, 1e-3))
        #expect(approx(s.trueHeading, 78.463, 1e-3))
        #expect(approx(s.crosswindKt, -20, 1e-9))   // from the left
        #expect(approx(s.headwindKt, 0, 1e-9))
        #expect(s.isFlyable)
    }

    @Test func headAndTailWind() {
        let head = NavLogWindTriangle.solve(trueCourse: 90, trueAirspeedKt: 100, wind: Wind(directionTrue: 90, speedKt: 20))
        #expect(approx(head.groundSpeedKt, 80) && approx(head.windCorrectionAngle, 0))
        let tail = NavLogWindTriangle.solve(trueCourse: 90, trueAirspeedKt: 100, wind: Wind(directionTrue: 270, speedKt: 20))
        #expect(approx(tail.groundSpeedKt, 120) && approx(tail.trueHeading, 90))
        let calm = NavLogWindTriangle.solve(trueCourse: 245, trueAirspeedKt: 105, wind: .calm)
        #expect(approx(calm.groundSpeedKt, 105) && approx(calm.trueHeading, 245))
    }

    @Test func quarteringWindFromTheRight() {
        // EBAW→EBKT-like course 245°, wind 290/25, TAS 105:
        // WD−TC = 45°, XW = 25·sin45 = 17.678, HW = 25·cos45 = 17.678.
        // WCA = asin(17.678/105) = 9.693°, GS = 105·cos(9.693°) − 17.678 = 85.823 kt.
        let s = NavLogWindTriangle.solve(trueCourse: 245, trueAirspeedKt: 105, wind: Wind(directionTrue: 290, speedKt: 25))
        #expect(approx(s.windCorrectionAngle, 9.693, 1e-3))
        #expect(approx(s.groundSpeedKt, 85.823, 1e-3))
        #expect(approx(s.trueHeading, 254.693, 1e-3))
    }

    @Test func wrapAroundNorth() {
        // TC 358, wind 270/20, TAS 100: WD−TC = −88° → XW = −19.988 → WCA = −11.530° → TH = 346.47°.
        let a = NavLogWindTriangle.solve(trueCourse: 358, trueAirspeedKt: 100, wind: Wind(directionTrue: 270, speedKt: 20))
        #expect(approx(a.trueHeading, 346.470, 2e-3))
        // TC 002, wind 090/20: WD−TC = 88° → WCA = +11.530° → TH = 013.53°.
        let b = NavLogWindTriangle.solve(trueCourse: 2, trueAirspeedKt: 100, wind: Wind(directionTrue: 90, speedKt: 20))
        #expect(approx(b.trueHeading, 13.530, 2e-3))
        // TC 005, wind 350/15: correction to the left crosses 000.
        let c = NavLogWindTriangle.solve(trueCourse: 5, trueAirspeedKt: 50, wind: Wind(directionTrue: 300, speedKt: 30))
        #expect(c.trueHeading > 300 || c.trueHeading < 5)
        #expect(c.trueHeading >= 0 && c.trueHeading < 360)
        // Course given as 360 is the same as 000.
        let d = NavLogWindTriangle.solve(trueCourse: 360, trueAirspeedKt: 100, wind: Wind(directionTrue: 90, speedKt: 20))
        #expect(approx(d.trueCourse, 0) && approx(d.windCorrectionAngle, 11.537, 1e-3))
    }

    @Test func unflyableCases() {
        // Headwind stronger than TAS.
        let a = NavLogWindTriangle.solve(trueCourse: 90, trueAirspeedKt: 50, wind: Wind(directionTrue: 90, speedKt: 60))
        #expect(!a.isFlyable)
        #expect(approx(a.groundSpeedKt, -10))
        #expect(a.effectiveGroundSpeedKt == NavLogWindTriangle.minimumGroundSpeedKt)
        // Crosswind stronger than TAS: the course cannot be held.
        let b = NavLogWindTriangle.solve(trueCourse: 90, trueAirspeedKt: 50, wind: Wind(directionTrue: 360, speedKt: 60))
        #expect(!b.isFlyable && approx(b.windCorrectionAngle, -90))
        // Zero and negative TAS.
        let c = NavLogWindTriangle.solve(trueCourse: 90, trueAirspeedKt: 0, wind: .calm)
        #expect(!c.isFlyable && c.effectiveGroundSpeedKt >= 1)
        let d = NavLogWindTriangle.solve(trueCourse: 90, trueAirspeedKt: -20, wind: Wind(directionTrue: 270, speedKt: 10))
        #expect(!d.isFlyable)
        // Non-finite input never crashes.
        let e = NavLogWindTriangle.solve(trueCourse: .nan, trueAirspeedKt: .infinity, wind: .calm)
        #expect(e.trueHeading.isFinite)
    }

    @Test func magneticHeadingAndInverse() {
        let s = NavLogWindTriangle.solve(trueCourse: 90, trueAirspeedKt: 100, wind: Wind(directionTrue: 360, speedKt: 20))
        #expect(approx(s.magneticHeading(variation: 2), 76.463, 1e-3))
        // Inverse: steering the solved heading gives back the course and the ground speed.
        let t = NavLogWindTriangle.track(trueHeading: s.trueHeading, trueAirspeedKt: 100, wind: Wind(directionTrue: 360, speedKt: 20))
        #expect(approx(t.trackTrue, 90, 1e-6))
        #expect(approx(t.groundSpeedKt, s.groundSpeedKt, 1e-6))
    }
}
