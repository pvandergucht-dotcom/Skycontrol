import Foundation
import Testing
import SkyCore
@testable import SkyAircraft

/// Neutral input: ISA sea level, book mass, paved dry, level, calm, no safety factor.
func neutralInput(_ op: RunwayPerformanceOperation = .takeoff, safety: Bool = false) -> RunwayPerformanceInput {
    RunwayPerformanceInput(operation: op, bookGroundRollM: 293, bookDistance50ftM: 497, bookMass: 1157, actualMass: 1157,
                           elevationFt: 0, qnhHPa: 1013.25, oatC: 15, wind: .calm, runwayHeadingTrue: 250,
                           referenceSpeedKt: 55, applySafetyFactor: safety,
                           available: .init(toraM: 1000, todaM: 1000, ldaM: 1000))
}

func factor(_ r: RunwayPerformanceResult, _ kind: RunwayPerformanceFactor.Kind) -> Double {
    r.factors.first { $0.kind == kind }?.factor ?? .nan
}

@Suite struct RunwayPerformanceFactorTests {
    @Test func neutralConditionsGiveBookFigures() {
        let r = RunwayPerformanceCalculator.evaluate(neutralInput())
        #expect(near(r.totalFactor, 1, 1e-12))
        #expect(near(r.requiredDistance50ftM, 497, 1e-9))
        #expect(near(r.requiredGroundRollM, 293, 1e-9))
        #expect(near(r.pressureAltitudeFt, 0, 1e-6))
        #expect(near(r.temperatureDeviationC, 0, 1e-9))
        #expect(r.factors.map(\.kind) == [.mass, .pressureAltitude, .temperature, .surface, .slope, .headwind, .safety])
        #expect(r.verdict == .ok)
        #expect(r.notes.last?.contains("POH") == true)
    }

    @Test func safetyFactors() {
        let to = RunwayPerformanceCalculator.evaluate(neutralInput(.takeoff, safety: true))
        #expect(near(to.totalFactor, 1.33, 1e-12))
        #expect(near(to.requiredDistance50ftM, 497 * 1.33, 1e-9))
        #expect(near(to.conditionDistance50ftM, 497, 1e-9))
        let ldg = RunwayPerformanceCalculator.evaluate(neutralInput(.landing, safety: true))
        #expect(near(ldg.safetyFactor, 1.43, 1e-12))
        #expect(ldg.checks.map(\.kind) == [.landingDistance])
    }

    @Test func takeoffFactorsIndividually() {
        var i = neutralInput()
        i.actualMass = 1157 * 1.10
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .mass), 1.20, 1e-9))
        i = neutralInput(); i.pressureAltitudeOverrideFt = 1000
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .pressureAltitude), 1.10, 1e-9))
        i = neutralInput(); i.oatC = 25
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .temperature), 1.10, 1e-9))
        i = neutralInput(); i.surface = .grassDry
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .surface), 1.20, 1e-12))
        i.surface = .grassWet
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .surface), 1.30, 1e-12))
        i.surface = .pavedWet
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .surface), 1.00, 1e-12))
        i.surface = .grassVeryShortWet
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .surface), 1.30, 1e-12))
        i.surface = .softGroundOrSnow
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .surface), 1.25, 1e-12))
        i.softSurfaceFactor = 1.5
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .surface), 1.5, 1e-12))
        i.softSurfaceFactor = 1.1   // below the SSL 7 minimum → raised to 1.25
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .surface), 1.25, 1e-12))
        i = neutralInput(); i.slopePercent = 2
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .slope), 1.10, 1e-12))
        i.slopePercent = 1
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .slope), 1.05, 1e-12))
        i.slopePercent = -2         // downhill take-off: no credit
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .slope), 1.00, 1e-12))
        // Tailwind of 10 % of the 55 kt lift-off speed = 5.5 kt → ×1.20.
        i = neutralInput(); i.wind = Wind(directionTrue: 70, speedKt: 5.5)
        let tw = RunwayPerformanceCalculator.evaluate(i)
        #expect(near(factor(tw, .tailwind), 1.20, 1e-9))
        #expect(tw.notes.contains { $0.contains("Tailwind") })
    }

    @Test func landingFactorsIndividually() {
        var i = neutralInput(.landing)
        i.actualMass = 1157 * 1.10
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .mass), 1.10, 1e-9))
        i = neutralInput(.landing); i.pressureAltitudeOverrideFt = 1000
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .pressureAltitude), 1.05, 1e-9))
        i = neutralInput(.landing); i.oatC = 25
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .temperature), 1.05, 1e-9))
        let surfaces: [(RunwayPerformanceSurface, Double)] = [
            (.pavedDry, 1.0), (.pavedWet, 1.15), (.grassDry, 1.15), (.grassWet, 1.35), (.grassVeryShortWet, 1.60),
            (.softGroundOrSnow, 1.25),
        ]
        for (surface, expected) in surfaces {
            i = neutralInput(.landing); i.surface = surface
            #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .surface), expected, 1e-12))
        }
        i = neutralInput(.landing); i.slopePercent = -2
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .slope), 1.10, 1e-12))
        i.slopePercent = 3          // uphill landing: no credit
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .slope), 1.00, 1e-12))
        i = neutralInput(.landing); i.referenceSpeedKt = 62; i.wind = Wind(directionTrue: 70, speedKt: 6.2)
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .tailwind), 1.20, 1e-9))
    }

    @Test func factorsMultiply() {
        // Grass strip at 1000 ft PA, ISA+10, 10 % overweight vs book, with the safety factor.
        var i = neutralInput(.takeoff, safety: true)
        i.pressureAltitudeOverrideFt = 1000
        i.oatC = Atmosphere.isaTemperatureC(pressureAltitudeFt: 1000) + 10
        i.surface = .grassDry
        i.actualMass = 1157 * 1.1
        let r = RunwayPerformanceCalculator.evaluate(i)
        // 1.20 × 1.10 × 1.10 × 1.20 = 1.7424; × 1.33 = 2.317392.
        #expect(near(r.conditionFactor, 1.7424, 1e-9))
        #expect(near(r.totalFactor, 2.317392, 1e-9))
        #expect(near(r.requiredDistance50ftM, 497 * 2.317392, 1e-6))
        #expect(near(r.requiredGroundRollM, 293 * 2.317392, 1e-6))
        #expect(near(r.factors.reduce(1) { $0 * $1.factor }, r.totalFactor, 1e-12))
        // Landing: 1.10 × 1.05 × 1.05 × 1.15 × 1.43 = 2.0049...
        i.operation = .landing
        let l = RunwayPerformanceCalculator.evaluate(i)
        #expect(near(l.totalFactor, 1.10 * 1.05 * 1.05 * 1.15 * 1.43, 1e-9))
    }

    @Test func scalingModes() {
        #expect(near(RunwayPerformanceCalculator.scaledFactor(1.1, steps: 2), 1.21, 1e-12))
        #expect(near(RunwayPerformanceCalculator.scaledFactor(1.1, steps: 2, scaling: .linear), 1.20, 1e-12))
        #expect(near(RunwayPerformanceCalculator.scaledFactor(1.1, steps: 1.5), 1.155, 1e-12))
        #expect(near(RunwayPerformanceCalculator.scaledFactor(1.1, steps: 0.5), 1.05, 1e-12))
        #expect(RunwayPerformanceCalculator.scaledFactor(1.1, steps: 0) == 1)
        #expect(RunwayPerformanceCalculator.scaledFactor(1.1, steps: -3) == 1)
        #expect(RunwayPerformanceCalculator.scaledFactor(1.1, steps: .nan) == 1)
        // Higher than both pure methods between whole steps.
        let mixed = RunwayPerformanceCalculator.scaledFactor(1.2, steps: 1.5)
        #expect(mixed >= pow(1.2, 1.5) && mixed >= 1 + 0.2 * 1.5)
        var i = neutralInput(); i.pressureAltitudeOverrideFt = 2000; i.oatC = Atmosphere.isaTemperatureC(pressureAltitudeFt: 2000)
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .pressureAltitude), 1.21, 1e-9))
        i.scaling = .linear
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .pressureAltitude), 1.20, 1e-9))
    }

    @Test func noCreditForFavourableConditions() {
        var i = neutralInput()
        i.actualMass = 900          // lighter than book
        i.pressureAltitudeOverrideFt = -300
        i.oatC = -5                 // colder than ISA
        let r = RunwayPerformanceCalculator.evaluate(i)
        #expect(factor(r, .mass) == 1 && factor(r, .pressureAltitude) == 1 && factor(r, .temperature) == 1)
        #expect(r.factors.first { $0.kind == .temperature }?.detail.contains("no credit") == true)
    }

    @Test func headwindCreditPolicies() {
        var i = neutralInput()
        i.wind = Wind(directionTrue: 250, speedKt: 10)
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .headwind), 0.95, 1e-12))   // default: half
        i.headwindCredit = .fullComponent
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .headwind), 0.90, 1e-12))
        i.headwindCredit = .none
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .headwind), 1.00, 1e-12))
        i.headwindCredit = .custom(fractionOfComponent: 1, percentPer10Kt: 10 * 10 / 9) // "10 % per 9 kt"
        #expect(near(factor(RunwayPerformanceCalculator.evaluate(i), .headwind), 1 - 0.1 * 10 / 9, 1e-12))
        i.headwindCredit = .fullComponent
        i.wind = Wind(directionTrue: 250, speedKt: 60)
        #expect(factor(RunwayPerformanceCalculator.evaluate(i), .headwind) == RunwayPerformanceCalculator.minimumHeadwindFactor)
        #expect(RunwayPerformanceHeadwindCredit.custom(fractionOfComponent: 3, percentPer10Kt: -1).fractionOfComponent == 1)
        #expect(RunwayPerformanceHeadwindCredit.custom(fractionOfComponent: 3, percentPer10Kt: -1).percentPer10Kt == 0)
    }

    @Test func temperatureAgainstBookTemperature() {
        var i = neutralInput()
        i.pressureAltitudeOverrideFt = 1000
        i.oatC = 25
        i.temperatureReference = .bookTemperature(celsius: 15)
        let r = RunwayPerformanceCalculator.evaluate(i)
        #expect(near(r.temperatureDeviationC, 10, 1e-12))
        #expect(near(factor(r, .temperature), 1.10, 1e-12))
        i.temperatureReference = .isaAtPressureAltitude
        let isa = RunwayPerformanceCalculator.evaluate(i)
        #expect(near(isa.temperatureDeviationC, 25 - 13.02, 1e-9))
    }

    @Test func additionalFactorsAndCustomTable() {
        var i = neutralInput()
        i.additionalFactors = [RunwayPerformanceFactor(title: "Wheel fairings removed", factor: 1.05),
                               RunwayPerformanceFactor(title: "Bad", factor: .nan)]
        var r = RunwayPerformanceCalculator.evaluate(i)
        #expect(near(r.totalFactor, 1.05, 1e-12))
        #expect(r.factors.contains { $0.kind == .additional && $0.title == "Wheel fairings removed" })
        #expect(!r.factors.contains { $0.title == "Bad" })
        var table = RunwayPerformanceFactorTable.ssl7Takeoff
        table.grassDry = 1.25
        i.factorTable = table
        i.surface = .grassDry
        r = RunwayPerformanceCalculator.evaluate(i)
        #expect(near(factor(r, .surface), 1.25, 1e-12))
        #expect(RunwayPerformanceFactor(title: "x", factor: 1.2).factorText == "×1.20")
        #expect(near(RunwayPerformanceFactor(title: "x", factor: 1.2).percentChange, 20, 1e-9))
    }
}

@Suite struct RunwayPerformanceRunwayTests {
    @Test func verdictsAndMargins() {
        var i = neutralInput()
        i.available = .init(toraM: 600, todaM: 600)
        // Required 497 m vs 600 → +20.7 % → ok.
        var r = RunwayPerformanceCalculator.evaluate(i)
        let check = r.check(.takeoffDistance)
        #expect(check?.availableSource == "TODA")
        #expect(near(check?.marginPercent ?? 0, (600 / 497 - 1) * 100, 1e-9))
        #expect(r.verdict == .ok)
        // 530 m → +6.6 % → marginal.
        i.available = .init(toraM: 530, todaM: 530)
        r = RunwayPerformanceCalculator.evaluate(i)
        #expect(r.check(.takeoffDistance)?.verdict == .marginal)
        #expect(r.verdict == .marginal)
        // 450 m → insufficient.
        i.available = .init(toraM: 450)
        r = RunwayPerformanceCalculator.evaluate(i)
        #expect(r.check(.takeoffDistance)?.verdict == .insufficient)
        #expect(r.check(.takeoffDistance)?.availableSource == "TORA")
        #expect((r.check(.takeoffDistance)?.marginPercent ?? 0) < 0)
        #expect(r.verdict == .insufficient)
        // Nothing known → unknown.
        i.available = .init()
        r = RunwayPerformanceCalculator.evaluate(i)
        #expect(r.verdict == .unknown)
        #expect(r.checks.allSatisfy { $0.marginPercent == nil })
        // Runway length fallback.
        i.available = .init(runwayLengthM: 800)
        r = RunwayPerformanceCalculator.evaluate(i)
        #expect(r.check(.takeoffRun)?.availableSource == "runway length")
        #expect(r.notes.contains { $0.contains("runway length") })
        #expect(RunwayPerformanceVerdict.insufficient > .marginal && RunwayPerformanceVerdict.marginal > .unknown)
    }

    @Test func clearwayNote() {
        var i = neutralInput()
        i.available = .init(toraM: 450, todaM: 600)
        let r = RunwayPerformanceCalculator.evaluate(i)
        #expect(r.check(.takeoffRun)?.verdict == .ok)          // 293 m roll vs 450 m
        #expect(r.check(.takeoffDistance)?.verdict == .ok)     // 497 m vs 600 m
        #expect(r.notes.contains { $0.contains("clearway") })
    }

    @Test func windComponentsAndCrosswindLimit() {
        var i = neutralInput()
        i.maxCrosswindKt = 12
        i.wind = Wind(directionTrue: 340, speedKt: 15)        // 90° from the right of runway 250°
        var r = RunwayPerformanceCalculator.evaluate(i)
        #expect(near(r.wind?.crosswindKt ?? 0, 15, 1e-9))
        #expect(near(r.wind?.headwindKt ?? 1, 0, 1e-9))
        #expect(r.wind?.crosswindSide == .right)
        #expect(r.crosswindExceedsMaximum)
        #expect(r.notes.contains { $0.contains("maximum demonstrated") })
        // Gusts: 300/15G25 on 250° → 50° off: H 9.6, X 11.5, gust X 19.2.
        i.wind = Wind(directionTrue: 300, speedKt: 15, gustKt: 25)
        r = RunwayPerformanceCalculator.evaluate(i)
        #expect(near(r.wind?.headwindKt ?? 0, 15 * cos(50 * .pi / 180), 1e-9))
        #expect(near(r.wind?.gustCrosswindKt ?? 0, 25 * sin(50 * .pi / 180), 1e-9))
        #expect(r.crosswindExceedsMaximum)                     // gust crosswind 19 kt > 12
        // Gusting tailwind uses the gust for the factor.
        i.wind = Wind(directionTrue: 70, speedKt: 5.5, gustKt: 11)
        r = RunwayPerformanceCalculator.evaluate(i)
        #expect(near(factor(r, .tailwind), 1.44, 1e-9))         // 11 kt = 2 steps of 5.5 kt → 1.2²
    }

    @Test func unknownRunwayDirection() {
        var i = neutralInput()
        i.runwayHeadingTrue = nil
        i.wind = Wind(directionTrue: 70, speedKt: 15)
        let r = RunwayPerformanceCalculator.evaluate(i)
        #expect(r.wind == nil)
        #expect(near(r.totalFactor, 1, 1e-12))
        #expect(r.notes.contains { $0.contains("Runway direction unknown") })
    }

    @Test func pressureAndDensityAltitude() {
        var i = neutralInput()
        i.elevationFt = 1581
        i.qnhHPa = 1003
        i.oatC = 25
        let r = RunwayPerformanceCalculator.evaluate(i)
        // QNH 1003 → +281 ft.
        #expect(near(r.pressureAltitudeFt, 1581 + 280.97, 0.05))
        #expect(near(r.densityAltitudeFt, Atmosphere.densityAltitudeFt(pressureAltitudeFt: r.pressureAltitudeFt, oatC: 25), 1e-9))
        #expect(r.densityAltitudeFt > r.pressureAltitudeFt)
        // Implausible QNH → elevation used, with a note.
        i.qnhHPa = 0
        let bad = RunwayPerformanceCalculator.evaluate(i)
        #expect(near(bad.pressureAltitudeFt, 1581, 1e-9))
        #expect(bad.notes.contains { $0.contains("QNH") })
    }

    @Test func degenerateInputsDoNotCrash() {
        var i = neutralInput()
        i.bookDistance50ftM = 0
        i.bookGroundRollM = -5
        i.actualMass = .nan
        i.oatC = .nan
        i.referenceSpeedKt = 0
        i.wind = Wind(directionTrue: 70, speedKt: 5)
        let r = RunwayPerformanceCalculator.evaluate(i)
        #expect(r.requiredDistance50ftM == 0)
        #expect(r.verdict == .unknown)
        #expect(r.notes.contains { $0.contains("Book distance missing") })
        #expect(r.notes.contains { $0.contains("Reference speed unknown") })
        #expect(factor(r, .tailwind) > 1)
    }

    @Test func slopeFromRunwayEnds() {
        let r = Runway(designator: "05/23", lengthM: 1000, surface: .asphalt, ends: [
            RunwayEnd(ident: "05", elevationFt: 1500), RunwayEnd(ident: "23", elevationFt: 1532.8),
        ])
        let s05 = RunwayPerformanceCalculator.slopePercent(runway: r, end: r.ends[0])
        // 32.8 ft = 9.997 m over 1000 m → ≈ +1.0 % uphill on 05.
        #expect(near(s05 ?? 0, 0.999744, 1e-5))
        #expect(near(RunwayPerformanceCalculator.slopePercent(runway: r, end: r.ends[1]) ?? 0, -0.999744, 1e-5))
        #expect(RunwayPerformanceCalculator.slopePercent(fromElevationFt: 0, toElevationFt: 10, lengthM: 0) == nil)
        #expect(RunwayPerformanceCalculator.slopePercent(runway: Runway(designator: "09"), end: RunwayEnd(ident: "09")) == nil)
    }

    @Test func surfaceMapping() {
        #expect(RunwayPerformanceSurface.from(.asphalt, isWet: false) == .pavedDry)
        #expect(RunwayPerformanceSurface.from(.concrete, isWet: true) == .pavedWet)
        #expect(RunwayPerformanceSurface.from(.grass, isWet: true) == .grassWet)
        #expect(RunwayPerformanceSurface.from(.gravel, isWet: false) == .grassDry)
        #expect(RunwayPerformanceSurface.allCases.allSatisfy { !$0.title.isEmpty })
    }
}

@Suite struct RunwayPerformanceAircraftTests {
    /// An illustrative hill-top aerodrome similar to Spa (EBSP): 1580 ft, one asphalt runway.
    /// Values are test fixtures, not AIP data.
    let spa = Airport(id: "EBSP", icao: "EBSP", name: "Spa-La Sauvenière", type: .airfield,
                      coordinate: Coordinate(50.4825, 5.9103), elevationFt: 1580, runways: [
                          Runway(designator: "05/23", lengthM: 800, surface: .asphalt, ends: [
                              RunwayEnd(ident: "05", trueHeading: 51, elevationFt: 1580, toraM: 800, todaM: 800, ldaM: 800),
                              RunwayEnd(ident: "23", trueHeading: 231, elevationFt: 1580, toraM: 800, todaM: 800, ldaM: 800),
                          ]),
                      ])

    @Test func aircraftConvenienceInitialiser() {
        let c172 = AircraftTemplates.cessna172S.makeProfile(registration: "OO-ABC")
        let runway = spa.runways[0]
        let input = RunwayPerformanceInput(operation: .takeoff, aircraft: c172, actualMass: 2400, elevationFt: spa.elevationFt,
                                           qnhHPa: 1013.25, oatC: 20, wind: Wind(directionTrue: 230, speedKt: 10),
                                           runway: runway, end: runway.ends[1], isWet: false)
        #expect(input.bookDistance50ftM == 497)
        #expect(input.bookMass == 2550)
        #expect(input.referenceSpeedKt == 55)
        #expect(input.maxCrosswindKt == 15)
        #expect(input.surface == .pavedDry)
        #expect(input.runwayHeadingTrue == 231)
        #expect(input.available.toraM == 800)
        let r = RunwayPerformanceCalculator.evaluate(input)
        #expect(r.wind?.headwindKt ?? 0 > 9.9)
        #expect(r.factors.contains { $0.kind == .headwind && $0.factor < 1 })
        #expect(r.totalFactor > 1.33)
        let landing = RunwayPerformanceInput(operation: .landing, aircraft: c172, actualMass: 2300, elevationFt: 1580,
                                             qnhHPa: 1013.25, oatC: 20, wind: .calm, runway: runway, end: runway.ends[1])
        #expect(near(landing.referenceSpeedKt, 52, 1e-9))     // 1.3 × Vso 40
        #expect(landing.bookDistance50ftM == 407)
    }

    @Test func headingFromDesignatorWhenTrueHeadingMissing() {
        let c152 = AircraftTemplates.cessna152.profile
        let runway = Runway(designator: "07/25", lengthM: 600, surface: .grass,
                            ends: [RunwayEnd(ident: "25"), RunwayEnd(ident: "07")])
        let input = RunwayPerformanceInput(operation: .takeoff, aircraft: c152, actualMass: 1600, elevationFt: 50,
                                           qnhHPa: 1020, oatC: 12, wind: Wind(directionTrue: 250, speedKt: 8),
                                           runway: runway, end: runway.ends[0], airportCoordinate: Coordinate(51.0, 4.0),
                                           magneticModel: FixedMagneticModel(2))
        #expect(near(input.runwayHeadingTrue ?? 0, 252, 1e-9))
        #expect(input.runwayHeadingIsApproximate)
        #expect(input.surface == .grassDry)
        #expect(input.available.takeoffRun?.source == "runway length")
        let r = RunwayPerformanceCalculator.evaluate(input)
        #expect(r.notes.contains { $0.contains("designator") })
        #expect(near(factor(r, .surface), 1.20, 1e-12))
    }

    @Test func bestRunwayFirst() {
        let c172 = AircraftTemplates.cessna172S.profile
        let options = RunwayPerformanceCalculator.evaluateAllRunways(
            of: spa, operation: .takeoff, aircraft: c172, actualMass: 2550, qnhHPa: 1013.25, oatC: 15,
            wind: Wind(directionTrue: 50, speedKt: 12))
        #expect(options.count == 2)
        #expect(options.first?.runwayEnd.ident == "05")         // into wind
        #expect((options.first?.result.requiredDistance50ftM ?? 0) < (options.last?.result.requiredDistance50ftM ?? 0))
        #expect(options.last?.result.factors.contains { $0.kind == .tailwind } == true)
        #expect(Set(options.map(\.id)).count == 2)
        #expect(RunwayPerformanceCalculator.evaluateAllRunways(
            of: Airport(id: "X", name: "No runways", type: .ulm, coordinate: Coordinate(50, 4), elevationFt: 0),
            operation: .landing, aircraft: c172, actualMass: 2000, qnhHPa: 1013, oatC: 10, wind: .calm).isEmpty)
    }

    @Test func overweightNote() {
        let c152 = AircraftTemplates.cessna152.profile
        let input = RunwayPerformanceInput(operation: .takeoff, aircraft: c152, actualMass: 1700, elevationFt: 0,
                                           qnhHPa: 1013.25, oatC: 15, wind: .calm)
        let r = RunwayPerformanceCalculator.evaluate(input)
        #expect(r.notes.contains { $0.contains("exceeds the maximum permitted mass") })
        #expect(r.verdict == .unknown)   // no runway given
    }
}
