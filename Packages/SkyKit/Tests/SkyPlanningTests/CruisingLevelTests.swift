import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

@Suite struct CruisingLevelTests {
    let advisor = CruisingLevelAdvisor.brusselsFIR

    @Test func semicircles() {
        #expect(advisor.direction(forMagneticTrack: 0) == .eastbound)
        #expect(advisor.direction(forMagneticTrack: 90) == .eastbound)
        #expect(advisor.direction(forMagneticTrack: 179.9) == .eastbound)
        #expect(advisor.direction(forMagneticTrack: 180) == .westbound)
        #expect(advisor.direction(forMagneticTrack: 359) == .westbound)
        #expect(advisor.direction(forMagneticTrack: 360) == .eastbound)     // 360 ≡ 000
        #expect(advisor.direction(forMagneticTrack: -10) == .westbound)     // ≡ 350
        #expect(advisor.direction(forMagneticTrack: .nan) == .eastbound)
    }

    @Test func validLevelsBelgium() {
        // Eastbound (EBKT → EBAW ~065°M) between 3000 ft and 6000 ft: 3500 ft and FL055.
        #expect(advisor.validLevels(magneticTrack: 65, minimumAltitudeFt: 3000, maximumAltitudeFt: 6000).map(\.displayName) == ["3500 ft", "FL055"])
        // Westbound (EBAW → EBKT ~243°M) between 2000 and 7000 ft: 2500 ft, 4500 ft (= TA, still an altitude), FL065.
        let west = advisor.validLevels(magneticTrack: 243, minimumAltitudeFt: 2000, maximumAltitudeFt: 7000)
        #expect(west.map(\.displayName) == ["2500 ft", "4500 ft", "FL065"])
        #expect(west[2].isFlightLevel && west[2].flightLevel == 65 && !west[1].isFlightLevel)
        #expect(west.allSatisfy { $0.direction == .westbound })
        // Highest eastbound VFR level offered: FL195.
        #expect(advisor.validLevels(magneticTrack: 90).last?.displayName == "FL195")
        #expect(advisor.validLevels(magneticTrack: 90, minimumAltitudeFt: 5000, maximumAltitudeFt: 4000).isEmpty)
    }

    @Test func lowQNHRemovesTheLowestFlightLevel() {
        // QNH 975: FL055 ≈ 5500 − 38.25·27 = 4467 ft, not above the 4500 ft TA.
        let low = advisor.validLevels(magneticTrack: 90, minimumAltitudeFt: 3000, maximumAltitudeFt: 6000, qnhHPa: 975)
        #expect(low.map(\.displayName) == ["3500 ft"])
        // A published transition level overrides the estimate.
        let tl = CruisingLevelAdvisor(transitionLevel: 55)
        #expect(tl.validLevels(magneticTrack: 90, minimumAltitudeFt: 3000, maximumAltitudeFt: 6000, qnhHPa: 975).map(\.displayName) == ["3500 ft", "FL055"])
        // At high QNH the flight level sits higher than its nominal value.
        let high = advisor.validLevels(magneticTrack: 90, minimumAltitudeFt: 5000, maximumAltitudeFt: 6000, qnhHPa: 1030)
        #expect(approx(high.first?.altitudeAtQNHFt ?? 0, 5500 + 16.75 * 27, 1e-6))
    }

    @Test func checks() {
        // 3500 ft westbound over flat terrain: odd + 500 is the eastbound level.
        let wrong = advisor.check(altitudeFt: 3500, magneticTrack: 270, groundElevationFt: 0)
        #expect(wrong.isApplicable && wrong.issue == .wrongSemicircle && !wrong.isCompliant)
        #expect(wrong.suggestions.map(\.displayName) == ["2500 ft", "4500 ft"])
        #expect(wrong.message.contains("2500 ft / 4500 ft"))
        // Below 3000 ft AGL any altitude is fine.
        let low = advisor.check(altitudeFt: 2500, magneticTrack: 90)
        #expect(!low.isApplicable && low.isCompliant)
        // Over the Ardennes (ground ~1900 ft), 4500 ft eastbound is only 2600 ft AGL.
        #expect(!advisor.check(altitudeFt: 4500, magneticTrack: 120, groundElevationFt: 1900).isApplicable)
        // Not a "+500" level.
        #expect(advisor.check(altitudeFt: 4000, magneticTrack: 90).issue == .notACruisingLevel)
        // FL055 eastbound is correct.
        let fl = advisor.check(altitudeFt: 5500, magneticTrack: 90)
        #expect(fl.isCompliant && fl.isAboveTransitionAltitude && fl.flightLevel == 55)
        #expect(fl.message.contains("FL055"))
        // FL055 not usable at QNH 975.
        #expect(advisor.check(altitudeFt: 5500, magneticTrack: 90, qnhHPa: 975).issue == .flightLevelNotAvailable)
        // FL065 westbound.
        #expect(advisor.check(altitudeFt: 6500, magneticTrack: 200).isCompliant)
        #expect(advisor.check(altitudeFt: 6500, magneticTrack: 20).issue == .wrongSemicircle)
        // Negative / garbage input does not crash.
        #expect(advisor.check(altitudeFt: -500, magneticTrack: .infinity).isCompliant)
    }

    @Test func suggestionsAndDisplay() {
        #expect(advisor.suggestedLevel(magneticTrack: 90, minimumAltitudeFt: 3700)?.displayName == "FL055")
        #expect(advisor.suggestedLevel(magneticTrack: 270, minimumAltitudeFt: 3000, maximumAltitudeFt: 4000) == nil)
        #expect(advisor.displayString(forAltitudeFt: 4500) == "4500 ft")
        #expect(advisor.displayString(forAltitudeFt: 6500) == "FL065")
        #expect(advisor.displayString(forAltitudeFt: 11500) == "FL115")
        #expect(advisor.isAboveTransitionAltitude(4600) && !advisor.isAboveTransitionAltitude(4500))
        let levels = advisor.validLevels(magneticTrack: 90, minimumAltitudeFt: 0, maximumAltitudeFt: 9000)
        #expect(levels == levels.sorted())
    }
}
