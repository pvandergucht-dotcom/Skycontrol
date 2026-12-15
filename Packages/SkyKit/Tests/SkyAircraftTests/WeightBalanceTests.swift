import Foundation
import Testing
import SkyCore
@testable import SkyAircraft

/// A C172-like lb/in profile with round numbers so every value can be checked by hand.
/// Fuel: AVGAS 0.72 kg/L → 1 L = 0.72 / 0.45359237 = 1.587333 lb.
struct C172Fixture {
    let pilot = UUID(), front = UUID(), rear = UUID(), bagA = UUID(), bagB = UUID(), fuel = UUID()
    var profile: WeightBalanceProfile {
        var p = WeightBalanceProfile()
        p.units = .poundsInches
        p.emptyMass = 1700
        p.emptyArm = 40.0
        p.maxTakeoffMass = 2550
        p.maxLandingMass = 2550
        p.stations = [
            LoadStation(id: pilot, name: "Pilot", kind: .seat, arm: 37),
            LoadStation(id: front, name: "Front passenger", kind: .seat, arm: 37),
            LoadStation(id: rear, name: "Rear passengers", kind: .seat, arm: 73),
            LoadStation(id: bagA, name: "Baggage A", kind: .baggage, arm: 95, maxMass: 120),
            LoadStation(id: bagB, name: "Baggage B", kind: .baggage, arm: 123, maxMass: 50),
            LoadStation(id: fuel, name: "Fuel", kind: .fuel, arm: 48, fuelCapacityL: 200),
        ]
        p.envelopes = [
            CGEnvelope(name: "Normal", points: [
                .init(arm: 35.0, mass: 1500), .init(arm: 35.0, mass: 1950), .init(arm: 41.0, mass: 2550),
                .init(arm: 47.3, mass: 2550), .init(arm: 47.3, mass: 1500),
            ]),
        ]
        return p
    }
    var calculator: WeightBalanceCalculator {
        WeightBalanceCalculator(profile: profile, fuelDensityKgPerL: 0.72, totalUsableFuelL: 200,
                                combinedLimits: [WeightBalanceCombinedLimit(name: "Baggage A + B", stationIDs: [bagA, bagB], maxMass: 120)])
    }
    /// Pilot 180, front 160, rear 150, baggage A 50 lb, 150 L fuel, taxi 5 L, trip 100 L.
    var sheet: WeightBalanceLoadSheet {
        WeightBalanceLoadSheet(stationMasses: [pilot: 180, front: 160, rear: 150, bagA: 50, bagB: 0],
                               fuelLiters: [fuel: 150], taxiFuelL: 5, tripFuelL: 100)
    }
}

func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol }

@Suite struct WeightBalanceCalculationTests {
    let f = C172Fixture()

    @Test func handComputedC172Example() {
        let r = f.calculator.calculate(f.sheet)
        // Zero fuel: 1700 + 180 + 160 + 150 + 50 = 2240 lb; moment 68000 + 6660 + 5920 + 10950 + 4750 = 96280.
        #expect(near(r.zeroFuel.mass, 2240))
        #expect(near(r.zeroFuel.moment, 96280))
        #expect(near(r.zeroFuel.arm, 42.982143, 1e-5))
        // Fuel 150 L = 238.0992 lb at 48 in → 11428.764 lb·in.
        let fuelRow = r.rows.first { $0.stationID == f.fuel }
        #expect(near(fuelRow?.mass ?? 0, 238.099243, 1e-5))
        #expect(near(fuelRow?.moment ?? 0, 11428.763672, 1e-4))
        #expect(fuelRow?.fuelL == 150)
        // Ramp 2478.0992 lb, CG 43.4643 in.
        #expect(near(r.ramp.mass, 2478.099243, 1e-5))
        #expect(near(r.ramp.moment, 107708.763672, 1e-4))
        #expect(near(r.ramp.arm, 43.464266, 1e-5))
        // Take-off: − 5 L (7.9366 lb) → 2470.1626 lb, CG 43.4497 in.
        #expect(near(r.takeoff.mass, 2470.162602, 1e-5))
        #expect(near(r.takeoff.arm, 43.449692, 1e-5))
        #expect(near(r.takeoff.fuelL, 145))
        // Landing: − 100 L (158.7328 lb) → 2311.4298 lb, CG 43.1372 in.
        #expect(near(r.landing.mass, 2311.429773, 1e-5))
        #expect(near(r.landing.arm, 43.137209, 1e-5))
        #expect(near(r.landing.fuelL, 45))
        // Burn rows are negative and sit at the fuel arm.
        #expect(near(r.taxiFuelBurn.mass, -7.936641, 1e-5))
        #expect(near(r.taxiFuelBurn.arm, 48, 1e-9))
        #expect(near(r.tripFuelBurn.fuelL ?? 0, -100))
        // Rows: empty aircraft first, then the 6 stations in order.
        #expect(r.rows.count == 7)
        #expect(r.rows.first?.kind == .emptyAircraft)
        #expect(near(r.rows.first?.moment ?? 0, 68000))
        #expect(r.rows.map(\.name).dropFirst().elementsEqual(f.profile.stations.map(\.name)))
        // Every condition inside "Normal", no findings at all.
        #expect(r.isWithinLimits)
        #expect(r.findings.isEmpty)
        #expect(r.takeoff.containingEnvelopes == ["Normal"])
        #expect(r.conditions.map(\.kind) == [.ramp, .takeoff, .landing, .zeroFuel])
    }

    @Test func envelopeMarginsAndCGTravel() {
        let r = f.calculator.calculate(f.sheet)
        let check = r.takeoff.envelopeChecks[0]
        // Forward limit at 2470.16 lb: 35 + (520.16 / 600) × 6 = 40.2016 in.
        #expect(near(check.forwardMargin ?? 0, 3.248066, 1e-5))
        #expect(near(check.aftMargin ?? 0, 3.850308, 1e-5))
        #expect(near(check.massMargin ?? 0, 79.837398, 1e-5))
        #expect(near(r.takeoff.massMarginToLimit ?? 0, 79.837398, 1e-5))
        #expect(check.normalizedEdgeDistance > 0)
        #expect(!check.isBelowChart)
        // CG travel: zero fuel → landing → take-off.
        #expect(r.cgTravel.map(\.kind) == [.zeroFuel, .landing, .takeoff])
        #expect(near(r.cgTravel[2].arm, r.takeoff.arm))
        // Chart ranges cover the envelope and the points.
        #expect(r.chartArmRange.contains(35.0) && r.chartArmRange.contains(47.3))
        #expect(r.chartMassRange.contains(1500) && r.chartMassRange.contains(2550))
    }

    @Test func overMTOMIsALimitExceedance() {
        var s = f.sheet
        s.setMass(240, at: f.rear)   // +90 lb → take-off 2560.16 lb
        let r = f.calculator.calculate(s)
        #expect(!r.isWithinLimits)
        #expect(r.findings.first?.code == .overMaxTakeoffMass)
        #expect(r.findings.first?.severity == .limitExceeded)
        #expect(r.findings.first?.message.contains("MTOM") == true)
        #expect(!r.takeoff.isMassWithinLimit)
        #expect(r.landing.isMassWithinLimit)
    }

    @Test func exactlyAtMTOMIsLegal() {
        var p = f.profile
        p.stations.removeAll { $0.kind == .fuel }
        let calc = WeightBalanceCalculator(profile: p)
        // 1700 + 180 + 160 + 150 + 360 (= 2550) with the CG well inside.
        let s = WeightBalanceLoadSheet(stationMasses: [f.pilot: 180, f.front: 160, f.rear: 510])
        let r = calc.calculate(s)
        #expect(near(r.takeoff.mass, 2550))
        #expect(r.takeoff.isMassWithinLimit)
        #expect(r.isWithinLimits)
    }

    @Test func stationAndCombinedLimits() {
        var s = f.sheet
        s.setMass(60, at: f.bagB)    // B over 50 lb, A + B = 110 → combined OK
        var r = f.calculator.calculate(s)
        #expect(r.findings.contains { $0.code == .stationOverMaxMass && $0.stationID == f.bagB })
        #expect(!r.findings.contains { $0.code == .combinedLimitExceeded })
        #expect(r.rows.first { $0.stationID == f.bagB }?.isOverLimit == true)
        s.setMass(40, at: f.bagB)
        s.setMass(100, at: f.bagA)   // A + B = 140 > 120
        r = f.calculator.calculate(s)
        #expect(r.findings.contains { $0.code == .combinedLimitExceeded })
        #expect(!r.findings.contains { $0.code == .stationOverMaxMass })
        #expect(!r.isWithinLimits)
    }

    @Test func fuelCapacityChecks() {
        var s = f.sheet
        s.setFuel(210, at: f.fuel)
        let r = f.calculator.calculate(s)
        #expect(r.findings.contains { $0.code == .fuelOverStationCapacity })
        #expect(r.findings.contains { $0.code == .fuelOverTotalCapacity })
        #expect(!r.isWithinLimits)
    }

    @Test func fuelBurnLargerThanFuelOnBoard() {
        var s = f.sheet
        s.tripFuelL = 300
        let r = f.calculator.calculate(s)
        #expect(r.findings.contains { $0.code == .fuelBurnExceedsFuelOnBoard && $0.severity == .caution })
        #expect(near(r.landing.fuelL, 0))
        #expect(near(r.landing.mass, r.zeroFuel.mass))
        // A caution is not a W&B limit.
        #expect(r.isWithinLimits)
    }

    @Test func negativeAndUnknownInputsAreIgnored() {
        var s = f.sheet
        s.setMass(-80, at: f.front)
        s.setMass(50, at: UUID())
        s.taxiFuelL = -3
        let r = f.calculator.calculate(s)
        #expect(r.rows.first { $0.stationID == f.front }?.mass == 0)
        #expect(r.findings.contains { $0.code == .invalidInputIgnored && $0.stationID == f.front })
        #expect(r.findings.contains { $0.code == .unknownStationIgnored })
        #expect(near(r.takeoff.fuelL, 150))
    }

    @Test func emptySheetAndEmptyProfile() {
        // No stations at all: only the empty aircraft.
        var p = WeightBalanceProfile()
        p.stations = []
        p.envelopes = []
        let r = WeightBalanceCalculator(profile: p).calculate(WeightBalanceLoadSheet())
        #expect(r.rows.count == 1)
        #expect(near(r.takeoff.mass, p.emptyMass))
        #expect(r.takeoff.isWithinEnvelope == nil)
        #expect(r.findings.contains { $0.code == .noEnvelope })
        // Invalid empty mass is flagged as a limit problem (results meaningless).
        var bad = p
        bad.emptyMass = .nan
        let rb = WeightBalanceCalculator(profile: bad).calculate(WeightBalanceLoadSheet())
        #expect(rb.findings.first?.code == .invalidEmptyMass)
        #expect(!rb.isWithinLimits)
        #expect(rb.takeoff.arm == 0)
    }

    @Test func outsideEnvelopeAftAndForward() {
        // Aft: heavy baggage and rear seat with little fuel.
        var p = f.profile
        p.stations[4].maxMass = nil
        p.stations[3].maxMass = nil
        let calc = WeightBalanceCalculator(profile: p, fuelDensityKgPerL: 0.72)
        let aft = WeightBalanceLoadSheet(stationMasses: [f.pilot: 150, f.rear: 300, f.bagA: 120, f.bagB: 150],
                                         fuelLiters: [f.fuel: 40])
        let ra = calc.calculate(aft)
        let finding = ra.findings.first { $0.code == .outsideEnvelope && $0.condition == .takeoff }
        #expect(finding != nil)
        #expect(finding?.message.contains("aft of the Normal limit") == true)
        #expect((ra.takeoff.envelopeChecks[0].aftMargin ?? 0) < 0)
        #expect(ra.takeoff.envelopeChecks[0].normalizedEdgeDistance < 0)
        // Forward: a very nose-heavy empty aircraft.
        var pf = f.profile
        pf.emptyArm = 33.0
        let rf = WeightBalanceCalculator(profile: pf).calculate(WeightBalanceLoadSheet(stationMasses: [f.pilot: 200, f.front: 200]))
        #expect(rf.findings.contains { $0.code == .outsideEnvelope && $0.message.contains("forward of the Normal limit") })
        // Zero-fuel outside is only a caution.
        #expect(rf.findings.contains { $0.code == .zeroFuelOutsideEnvelope && $0.severity == .caution })
    }

    @Test func belowChartIsCheckedAtTheLowestMass() {
        var p = f.profile
        p.emptyMass = 1300
        let r = WeightBalanceCalculator(profile: p).calculate(WeightBalanceLoadSheet(stationMasses: [f.pilot: 100]))
        // 1400 lb < 1500 lb chart bottom, CG ≈ 39.8 in → inside the extended vertical limits.
        #expect(r.takeoff.envelopeChecks[0].isBelowChart)
        #expect(r.takeoff.envelopeChecks[0].isInside)
        #expect(r.findings.contains { $0.code == .belowEnvelopeChart && $0.severity == .info })
        #expect(r.isWithinLimits)
    }

    @Test func degenerateEnvelopesAreIgnored() {
        var p = f.profile
        p.envelopes.append(CGEnvelope(name: "Line", points: [.init(arm: 1, mass: 1), .init(arm: 2, mass: 2), .init(arm: 3, mass: 3)]))
        p.envelopes.append(CGEnvelope(name: "Two", points: [.init(arm: 1, mass: 1), .init(arm: 2, mass: 2)]))
        let r = WeightBalanceCalculator(profile: p, fuelDensityKgPerL: 0.72).calculate(f.sheet)
        #expect(r.envelopes.map(\.name) == ["Normal"])
        #expect(r.findings.filter { $0.code == .degenerateEnvelope }.count == 2)
        #expect(r.isWithinLimits)
    }

    @Test func multipleEnvelopesReportWhichContain() {
        let template = AircraftTemplates.cessna172S
        let calc = template.weightBalanceCalculator()
        let stations = template.profile.weightBalance.stations
        var s = WeightBalanceLoadSheet(profile: template.profile.weightBalance)
        s.setFuel(150, at: stations[4].id)
        s.setMass(170, at: stations[2].id)  // rear passenger → over utility limits
        let r = calc.calculate(s)
        #expect(r.takeoff.containingEnvelopes == ["Normal"])
        #expect(r.findings.contains { $0.code == .outsideSomeEnvelopes && $0.severity == .info })
        #expect(r.isWithinLimits)
    }

    @Test func maxRampAndZeroFuelLimits() {
        var p = f.profile
        p.maxRampMass = 2470
        p.maxZeroFuelMass = 2200
        let r = WeightBalanceCalculator(profile: p, fuelDensityKgPerL: 0.72).calculate(f.sheet)
        #expect(r.findings.contains { $0.code == .overMaxRampMass && $0.condition == .ramp })
        #expect(r.findings.contains { $0.code == .overMaxZeroFuelMass && $0.condition == .zeroFuel })
        #expect(!r.ramp.isWithinLimits)
    }

    @Test func displayStrings() {
        let r = f.calculator.calculate(f.sheet)
        #expect(r.momentSymbol == "lb·in")
        #expect(r.armText(r.takeoff.arm) == "43.4 in")
        #expect(r.massText(r.takeoff.mass) == "2470.2 lb")
        #expect(r.momentText(r.takeoff.moment) == "107328 lb·in")
        #expect(WeightBalanceCondition.Kind.takeoff.title == "Take-off")
    }

    @Test func loadSheetFromProfileDefaults() {
        var p = f.profile
        p.stations[0].defaultMass = 80
        let empty = WeightBalanceLoadSheet(profile: p)
        #expect(empty.mass(at: f.pilot) == 80)
        #expect(empty.fuel(at: f.fuel) == 0)
        let full = WeightBalanceLoadSheet(profile: p, fillTanks: true)
        #expect(full.fuel(at: f.fuel) == 200)
        #expect(full.totalFuelL == 200)
        #expect(full.totalPayloadMass == 80)
    }
}

@Suite struct WeightBalanceFuelBurnTests {
    let left = UUID(), right = UUID(), pilot = UUID()
    var calc: WeightBalanceCalculator {
        var p = WeightBalanceProfile()
        p.emptyMass = 405
        p.emptyArm = 0.40
        p.maxTakeoffMass = 650
        p.stations = [
            LoadStation(id: pilot, name: "Pilot", kind: .seat, arm: 0.33),
            LoadStation(id: left, name: "Left tank", kind: .fuel, arm: 0.40, fuelCapacityL: 49),
            LoadStation(id: right, name: "Right tank", kind: .fuel, arm: 0.44, fuelCapacityL: 49),
        ]
        p.envelopes = [CGEnvelope(name: "Normal", points: [
            .init(arm: 0.31, mass: 380), .init(arm: 0.31, mass: 650), .init(arm: 0.48, mass: 650), .init(arm: 0.48, mass: 380),
        ])]
        return WeightBalanceCalculator(profile: p, fuelDensityKgPerL: 0.74)
    }

    @Test func proportionalBurn() {
        let s = WeightBalanceLoadSheet(stationMasses: [pilot: 80], fuelLiters: [left: 40, right: 20], tripFuelL: 30)
        let r = calc.calculate(s)
        // 60 L → 30 L: both tanks halved (20 + 10). Burnt moment: 20 L at 0.40 + 10 L at 0.44.
        #expect(near(r.landing.fuelL, 30))
        let burnMass = 30 * 0.74
        #expect(near(r.tripFuelBurn.mass, -burnMass, 1e-9))
        #expect(near(r.tripFuelBurn.arm, (20 * 0.40 + 10 * 0.44) / 30, 1e-9))
    }

    @Test func burnFromChosenTank() {
        var s = WeightBalanceLoadSheet(stationMasses: [pilot: 80], fuelLiters: [left: 40, right: 20], tripFuelL: 30,
                                       fuelBurnSource: .station(left))
        var r = calc.calculate(s)
        #expect(near(r.tripFuelBurn.arm, 0.40, 1e-12))
        #expect(!r.findings.contains { $0.code == .chosenTankInsufficient })
        // 50 L from a tank holding 40 L: the remaining 10 L come from the right tank.
        s.tripFuelL = 50
        r = calc.calculate(s)
        #expect(r.findings.contains { $0.code == .chosenTankInsufficient })
        #expect(near(r.landing.fuelL, 10))
        #expect(near(r.tripFuelBurn.arm, (40 * 0.40 + 10 * 0.44) / 50, 1e-9))
    }

    @Test func burnSourceNotAFuelStation() {
        let s = WeightBalanceLoadSheet(stationMasses: [pilot: 80], fuelLiters: [left: 40, right: 20], tripFuelL: 30,
                                       fuelBurnSource: .station(pilot))
        let r = calc.calculate(s)
        #expect(r.findings.contains { $0.code == .unknownStationIgnored })
        #expect(near(r.landing.fuelL, 30))
    }

    @Test func burnHelperEdgeCases() {
        let ids = [left, right]
        #expect(WeightBalanceCalculator.burn(0, from: [10, 10], ids: ids, source: .proportional).remaining == [10, 10])
        let all = WeightBalanceCalculator.burn(25, from: [10, 10], ids: ids, source: .proportional)
        #expect(all.remaining == [0, 0])
        #expect(near(all.shortfall, 5))
        let none = WeightBalanceCalculator.burn(5, from: [], ids: [], source: .proportional)
        #expect(none.remaining.isEmpty)
        #expect(near(none.shortfall, 5))
    }
}

@Suite struct WeightBalanceUnitTests {
    @Test func kilogramsMetersVersusMillimetres() {
        let seat = UUID(), fuel = UUID()
        var p = WeightBalanceProfile()
        p.units = .kilogramsMeters
        p.emptyMass = 590
        p.emptyArm = 0.36
        p.maxTakeoffMass = 1000
        p.stations = [
            LoadStation(id: seat, name: "Pilot", kind: .seat, arm: 0.41),
            LoadStation(id: fuel, name: "Main tank", kind: .fuel, arm: 1.12, fuelCapacityL: 109),
        ]
        p.envelopes = [CGEnvelope(name: "Normal", points: [
            .init(arm: 0.205, mass: 550), .init(arm: 0.205, mass: 785), .init(arm: 0.3135, mass: 1000),
            .init(arm: 0.564, mass: 1000), .init(arm: 0.564, mass: 550),
        ])]
        let sheet = WeightBalanceLoadSheet(stationMasses: [seat: 80], fuelLiters: [fuel: 100])
        let m = WeightBalanceCalculator(profile: p, fuelDensityKgPerL: 0.72).calculate(sheet)
        // 590 + 80 + 72 = 742 kg; moment 212.4 + 32.8 + 80.64 = 325.84 kg·m.
        #expect(near(m.ramp.mass, 742))
        #expect(near(m.ramp.moment, 325.84, 1e-9))
        #expect(near(m.ramp.arm, 325.84 / 742, 1e-12))
        let mmProfile = WeightBalanceCalculator.convert(p, to: .kilogramsMillimeters)
        #expect(near(mmProfile.emptyArm, 360, 1e-9))
        #expect(near(mmProfile.envelopes[0].points[2].arm, 313.5, 1e-9))
        let mm = WeightBalanceCalculator(profile: mmProfile, fuelDensityKgPerL: 0.72).calculate(sheet)
        #expect(near(mm.ramp.mass, 742, 1e-9))
        #expect(near(mm.ramp.moment, 325_840, 1e-6))
        #expect(near(mm.ramp.arm, m.ramp.arm * 1000, 1e-9))
        #expect(mm.momentSymbol == "kg·mm")
        #expect(mm.ramp.containingEnvelopes == m.ramp.containingEnvelopes)
        #expect(near(mm.takeoff.envelopeChecks[0].normalizedEdgeDistance, m.takeoff.envelopeChecks[0].normalizedEdgeDistance, 1e-9))
    }

    @Test func poundsInchesConvertedToKilogramsMeters() {
        let f = C172Fixture()
        let lbReport = f.calculator.calculate(f.sheet)
        let kgCalc = f.calculator.converted(to: .kilogramsMeters)
        #expect(near(kgCalc.profile.emptyMass, 1700 * 0.45359237, 1e-9))
        #expect(near(kgCalc.combinedLimits[0].maxMass, 120 * 0.45359237, 1e-9))
        // The pounds load sheet must be re-entered in kg.
        var s = f.sheet
        for (id, mass) in s.stationMasses { s.setMass(mass * 0.45359237, at: id) }
        let kg = kgCalc.calculate(s)
        #expect(near(kg.takeoff.mass, lbReport.takeoff.mass * 0.45359237, 1e-6))
        #expect(near(kg.takeoff.arm, lbReport.takeoff.arm * 0.0254, 1e-9))
        #expect(near(kg.takeoff.arm, 1.103622, 1e-6))
        #expect(kg.isWithinLimits)
        // Fuel mass in each unit: 100 L AVGAS = 72 kg = 158.733 lb.
        #expect(near(kgCalc.fuelMass(liters: 100), 72, 1e-9))
        #expect(near(f.calculator.fuelMass(liters: 100), 158.732829, 1e-5))
        #expect(near(f.calculator.fuelLiters(mass: 158.732829), 100, 1e-5))
        // Same units → unchanged.
        #expect(WeightBalanceCalculator.convert(f.profile, to: .poundsInches) == f.profile)
        #expect(near(WeightBalanceCalculator.armConversionFactor(from: .kilogramsMeters, to: .poundsInches), 39.370079, 1e-6))
    }

    @Test func aircraftInitialiserUsesDensityAndCapacity() {
        var a = AircraftProfile(registration: "OO-DIA", icaoType: "DA40", model: "DA40 D")
        a.fuel.type = .jetA1
        a.fuel.densityKgPerL = 0.84
        a.fuel.usableL = 106
        let c = WeightBalanceCalculator(aircraft: a)
        #expect(c.fuelDensityKgPerL == 0.84)
        #expect(c.totalUsableFuelL == 106)
        #expect(near(c.fuelMass(liters: 100), 84, 1e-9))
    }
}

@Suite struct WeightBalanceEnvelopeGeometryTests {
    let shape = WeightBalanceEnvelopeShape(CGEnvelope(name: "Normal", points: [
        .init(arm: 35.0, mass: 1500), .init(arm: 35.0, mass: 1950), .init(arm: 41.0, mass: 2550),
        .init(arm: 47.3, mass: 2550), .init(arm: 47.3, mass: 1500), .init(arm: 35.0, mass: 1500),
    ]))

    @Test func boundaryIsInclusive() throws {
        let s = try #require(shape)
        #expect(s.count == 5) // closing point removed
        #expect(s.contains(x: 47.3, y: 2000))          // aft limit
        #expect(!s.contains(x: 47.3001, y: 2000))
        #expect(s.contains(x: 35.0, y: 1950))          // vertex
        #expect(s.contains(x: 38.0, y: 2250))          // on the sloping forward limit
        #expect(!s.contains(x: 37.99, y: 2250))
        #expect(s.contains(x: 44.0, y: 2550))          // MTOM line
        #expect(!s.contains(x: 44.0, y: 2550.01))
        #expect(!s.contains(x: .nan, y: 2000))
    }

    @Test func extentsAtMassAndArm() throws {
        let s = try #require(shape)
        let at2250 = try #require(s.armExtent(atMass: 2250))
        #expect(near(at2250.min, 38.0, 1e-9) && near(at2250.max, 47.3, 1e-9))
        #expect(s.armExtent(atMass: 2600) == nil)
        let at36 = try #require(s.massExtent(atArm: 36.0))
        #expect(near(at36.min, 1500, 1e-9) && near(at36.max, 2050, 1e-9))
        #expect(s.massExtent(atArm: 50) == nil)
    }

    @Test func normalizedDistances() throws {
        let rect = try #require(WeightBalanceEnvelopeShape(CGEnvelope(name: "R", points: [
            .init(arm: 0, mass: 0), .init(arm: 0, mass: 100), .init(arm: 2, mass: 100), .init(arm: 2, mass: 0),
        ])))
        #expect(near(rect.signedNormalizedDistance(x: 1, y: 50), 0.5, 1e-12))
        #expect(near(rect.signedNormalizedDistance(x: 3, y: 50), -0.5, 1e-12))
        #expect(near(rect.signedNormalizedDistance(x: 1, y: 90), 0.1, 1e-12))
    }

    @Test func invalidEnvelopes() {
        #expect(WeightBalanceEnvelopeShape(CGEnvelope(name: "x", points: [])) == nil)
        #expect(WeightBalanceEnvelopeShape(CGEnvelope(name: "x", points: [.init(arm: 1, mass: 1), .init(arm: 1, mass: 1),
                                                                            .init(arm: 1, mass: 1), .init(arm: 1, mass: 1)])) == nil)
        #expect(WeightBalanceEnvelopeShape(CGEnvelope(name: "x", points: [.init(arm: .nan, mass: 1), .init(arm: 2, mass: 1),
                                                                            .init(arm: 3, mass: 4)])) == nil)
        #expect(WeightBalanceEnvelopeShape(CGEnvelope(name: "x", points: [.init(arm: 0, mass: 0), .init(arm: 1, mass: 1),
                                                                            .init(arm: 2, mass: 2), .init(arm: 3, mass: 3)])) == nil)
    }
}

@Suite struct WeightBalanceLimitSearchTests {
    let f = C172Fixture()

    @Test func maximumFuelLimitedByMTOM() throws {
        var s = f.sheet
        s.setMass(210, at: f.rear) // zero fuel 2300 lb
        let max = try #require(f.calculator.maximumFuel(for: s))
        // (2550 − 2300) / 1.587333 lb/L + 5 L taxi = 162.497 L → 162.4 L (rounded down).
        #expect(near(max.value, 162.4, 1e-9))
        #expect(max.limitingFactor == .massLimit(.takeoff))
        #expect(max.limitingMessage?.contains("MTOM") == true)
        #expect(max.quantity == .fuelLiters)
        #expect(max.unitSymbol == "L")
        #expect(near(max.additional, 12.4, 1e-9))
        #expect(max.summary == "Max 162.4 L (limited by maximum take-off mass)")
        var legal = s
        legal.setFuel(max.value, at: f.fuel)
        #expect(f.calculator.calculate(legal).isWithinLimits)
    }

    @Test func maximumFuelLimitedByCapacity() throws {
        var s = f.sheet
        s.setMass(0, at: f.rear)
        let max = try #require(f.calculator.maximumFuel(for: s))
        #expect(max.value == 200)
        #expect(max.limitingFactor == .fuelCapacity)
        #expect(max.isCurrentLoadLegal)
    }

    @Test func maximumFuelNilWhenPayloadAloneIsIllegal() {
        var s = f.sheet
        s.setMass(900, at: f.rear)
        #expect(f.calculator.maximumFuel(for: s) == nil)
        // No fuel station at all.
        var p = f.profile
        p.stations.removeAll { $0.kind == .fuel }
        #expect(WeightBalanceCalculator(profile: p).maximumFuel(for: s) == nil)
    }

    @Test func maximumFuelInOneTank() throws {
        let fix = WeightBalanceFuelBurnTests()
        let s = WeightBalanceLoadSheet(stationMasses: [fix.pilot: 80], fuelLiters: [fix.left: 10, fix.right: 10])
        let max = try #require(fix.calc.maximumFuel(for: s, fill: .station(fix.right)))
        #expect(max.value == 49)
        #expect(max.limitingFactor == .fuelCapacity)
        #expect(max.currentValue == 10)
        #expect(fix.calc.maximumFuel(for: s, fill: .station(fix.pilot)) == nil)
    }

    @Test func maximumBaggage() throws {
        // Station limit (120 lb) reached before MTOM.
        let a = try #require(f.calculator.maximumBaggage(for: f.sheet))
        #expect(a.value == 120)
        #expect(a.limitingFactor == .stationLimit)
        #expect(a.quantity == .stationMass)
        #expect(a.unitSymbol == "lb")
        // With 200 L of fuel the take-off mass is 2549.53 lb → only 0.47 lb more → 50.4 lb.
        var s = f.sheet
        s.setFuel(200, at: f.fuel)
        let b = try #require(f.calculator.maximumBaggage(for: s, stationID: f.bagA))
        #expect(near(b.value, 50.4, 1e-9))
        #expect(b.limitingFactor == .massLimit(.takeoff))
        // Combined limit: B already holds 40 lb → A max 80 lb.
        var c = f.sheet
        c.setMass(40, at: f.bagB)
        let m = try #require(f.calculator.maximumMass(at: f.bagA, for: c))
        #expect(near(m.value, 80, 1e-9))
        #expect(m.limitingFactor == .combinedLimit)
        // Not a payload station → nil.
        #expect(f.calculator.maximumMass(at: f.fuel, for: c) == nil)
        #expect(f.calculator.maximumMass(at: UUID(), for: c) == nil)
    }

    @Test func searchFindsLegalBandAwayFromZero() throws {
        // Legal only between 30 and 70.
        let v = try #require(WeightBalanceCalculator.searchMaximum(upper: 100) { $0 >= 30 && $0 <= 70 })
        #expect(near(v, 70, 1e-6))
        #expect(WeightBalanceCalculator.searchMaximum(upper: 100) { _ in false } == nil)
        #expect(WeightBalanceCalculator.searchMaximum(upper: 0) { _ in true } == 0)
        #expect(WeightBalanceCalculator.searchMaximum(upper: .nan) { _ in false } == nil)
    }
}
