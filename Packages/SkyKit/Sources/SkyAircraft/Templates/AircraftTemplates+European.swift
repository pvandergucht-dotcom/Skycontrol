import Foundation
import SkyCore

// European types — W&B in kilograms and metres.

extension AircraftTemplates {
    static let robinCaveats = [
        emptyMassCaveat,
        "Arms (datum near the wing leading edge) and CG limits are approximate — copy them from the Manuel de vol / weighing report.",
        "Robin publishes take-off and landing distances over a 15 m screen (≈ 49 ft), used here as the 50 ft figures.",
        "The DR400 is often aft-CG limited with four adults and baggage — always compute the W&B.",
    ]

    /// Robin DR400-140B Dauphin 4 (160 hp), main tank only.
    public static let robinDR400140B: Template = {
        let t: UInt8 = 6
        return make(
            index: t, id: "dr400-140b", manufacturer: "Robin", model: "DR400-140B Dauphin 4", icaoType: "DR40",
            category: .certified, engine: "Lycoming O-320-D2A, 160 hp", confidence: .approximate,
            caveats: robinCaveats + ["Main fuselage tank only (≈ 110 L); optional auxiliary tanks are not modelled."],
            performance: performance(
                Phases(cruiseTAS: 110, cruiseLph: 28, climbTAS: 75, climbFpm: 650, climbLph: 35,
                       descentTAS: 115, descentFpm: 500, descentLph: 20, taxiL: 3),
                Speeds(vso: 51, vr: 55, vx: 65, vy: 76, vne: 166, bestGlide: 70, glideRatio: 9),
                Book(takeoffRoll: 300, takeoff50: 590, landingRoll: 250, landing50: 470),
                maxCrosswindKt: 22, serviceCeilingFt: 12_000),
            fuel: fuelSystem(.avgas100LL, usableL: 109, unusableL: 1),
            weightBalance: weightBalance(
                .kilogramsMeters, emptyMass: 590, emptyArm: 0.36, mtom: 1000,
                stations: stations(t, [
                    seat("Pilot", 0.41, default: 80),
                    seat("Front passenger", 0.41),
                    seat("Rear passenger left", 1.19),
                    seat("Rear passenger right", 1.19),
                    tank("Main tank", 1.12, liters: 109),
                    baggage("Baggage", 1.90, max: 60),
                ]),
                envelopes: [
                    envelope("Normal", [(0.205, 550), (0.205, 785), (0.3135, 1000), (0.564, 1000), (0.564, 550)]),
                ]),
            equipment: equipment(comNav: "SY", surveillance: "S", emergencyRadios: "VE"))
    }()

    /// Robin DR400-180 Régent (180 hp), main + wing tanks.
    public static let robinDR400180: Template = {
        let t: UInt8 = 7
        return make(
            index: t, id: "dr400-180", manufacturer: "Robin", model: "DR400-180 Régent", icaoType: "DR40",
            category: .certified, engine: "Lycoming O-360-A3A, 180 hp", confidence: .approximate,
            caveats: robinCaveats + ["Main tank plus two wing tanks; burn order per the Manuel de vol (use the tank burn option)."],
            performance: performance(
                Phases(cruiseTAS: 125, cruiseLph: 38, climbTAS: 80, climbFpm: 800, climbLph: 50,
                       descentTAS: 130, descentFpm: 500, descentLph: 25, taxiL: 4),
                Speeds(vso: 52, vr: 57, vx: 70, vy: 81, vne: 166, bestGlide: 75, glideRatio: 9),
                Book(takeoffRoll: 260, takeoff50: 530, landingRoll: 250, landing50: 520),
                maxCrosswindKt: 22, serviceCeilingFt: 15_000),
            fuel: fuelSystem(.avgas100LL, usableL: 187, unusableL: 3),
            weightBalance: weightBalance(
                .kilogramsMeters, emptyMass: 620, emptyArm: 0.36, mtom: 1100,
                stations: stations(t, [
                    seat("Pilot", 0.41, default: 80),
                    seat("Front passenger", 0.41),
                    seat("Rear passenger left", 1.19),
                    seat("Rear passenger right", 1.19),
                    tank("Main tank", 1.12, liters: 109),
                    tank("Left wing tank", 0.814, liters: 39),
                    tank("Right wing tank", 0.814, liters: 39),
                    baggage("Baggage", 1.90, max: 60),
                ]),
                envelopes: [
                    envelope("Normal", [(0.205, 550), (0.205, 785), (0.364, 1100), (0.564, 1100), (0.564, 550)]),
                ]),
            equipment: equipment(comNav: "SY", surveillance: "S", emergencyRadios: "VE"))
    }()

    /// Diamond DA20-C1 Eclipse / Evolution (125 hp).
    public static let diamondDA20C1: Template = {
        let t: UInt8 = 8
        return make(
            index: t, id: "da20-c1", manufacturer: "Diamond", model: "DA20-C1", icaoType: "DV20", category: .certified,
            engine: "Continental IO-240-B, 125 hp", confidence: .approximate,
            caveats: [
                emptyMassCaveat,
                "The DA20-C1 AFM uses pounds and inches; this template uses approximate metric arms (datum at the wing leading edge) and a rectangular CG range — replace with the AFM values.",
                "Seats are forward of the CG range: two heavy occupants with little fuel can be near the forward limit.",
            ],
            performance: performance(
                Phases(cruiseTAS: 110, cruiseLph: 22, climbTAS: 68, climbFpm: 800, climbLph: 30,
                       descentTAS: 115, descentFpm: 500, descentLph: 15, taxiL: 2),
                Speeds(vso: 42, vr: 52, vx: 57, vy: 68, vne: 164, bestGlide: 73, glideRatio: 11),
                Book(takeoffRoll: 270, takeoff50: 450, landingRoll: 200, landing50: 430),
                maxCrosswindKt: 20, serviceCeilingFt: 13_120),
            fuel: fuelSystem(.avgas100LL, usableL: 90.8, unusableL: 1.9),
            weightBalance: weightBalance(
                .kilogramsMeters, emptyMass: 530, emptyArm: 0.30, mtom: 800,
                stations: stations(t, [
                    seat("Pilot", 0.143, default: 80),
                    seat("Passenger", 0.143),
                    tank("Fuel", 0.824, liters: 90.8),
                    baggage("Baggage", 0.824, max: 20),
                ]),
                envelopes: [
                    envelope("Normal", [(0.250, 500), (0.250, 800), (0.364, 800), (0.364, 500)]),
                ]),
            equipment: equipment(comNav: "SY", surveillance: "S", emergencyRadios: "VE"))
    }()

    /// Diamond DA40 D (TAE/Centurion diesel, Jet A-1).
    public static let diamondDA40D: Template = {
        let t: UInt8 = 9
        return make(
            index: t, id: "da40-d", manufacturer: "Diamond", model: "DA40 D (diesel)", icaoType: "DA40",
            category: .certified, engine: "TAE 125 / Centurion 2.0 diesel, ≈ 135 hp", confidence: .approximate,
            caveats: [
                emptyMassCaveat,
                "Datum 2.194 m ahead of the wing-root leading edge. CG envelope, fuel capacity (standard vs long-range tanks) and MTOM vary by serial/modification — copy them from the AFM.",
                "Jet A-1 at 0.84 kg/L as used in Diamond AFMs.",
                "Diesel engine with FADEC: no mixture or magnetos — the generic checklists mention them; skip what does not apply.",
            ],
            performance: performance(
                Phases(cruiseTAS: 125, cruiseLph: 19, climbTAS: 70, climbFpm: 600, climbLph: 25,
                       descentTAS: 130, descentFpm: 500, descentLph: 12, taxiL: 2),
                Speeds(vso: 49, vr: 59, vx: 60, vy: 66, vne: 178, bestGlide: 73, glideRatio: 10),
                Book(takeoffRoll: 380, takeoff50: 665, landingRoll: 290, landing50: 590),
                maxCrosswindKt: 20, serviceCeilingFt: 16_400),
            fuel: fuelSystem(.jetA1, usableL: 106, unusableL: 3.8, densityKgPerL: 0.84),
            weightBalance: weightBalance(
                .kilogramsMeters, emptyMass: 860, emptyArm: 2.47, mtom: 1150,
                stations: stations(t, [
                    seat("Pilot", 2.30, default: 80),
                    seat("Front passenger", 2.30),
                    seat("Rear passenger left", 3.25),
                    seat("Rear passenger right", 3.25),
                    tank("Fuel (both wings)", 2.63, liters: 106),
                    baggage("Baggage", 3.65, max: 30),
                ]),
                envelopes: [
                    envelope("Normal", [(2.40, 780), (2.40, 980), (2.46, 1150), (2.59, 1150), (2.59, 780)]),
                ]),
            equipment: equipment(comNav: "SGY", surveillance: "S", emergencyRadios: "VE"))
    }()

    /// Tecnam P2008JC (CS-LSA, Rotax 912).
    public static let tecnamP2008JC: Template = {
        let t: UInt8 = 10
        return make(
            index: t, id: "p2008jc", manufacturer: "Tecnam", model: "P2008JC", icaoType: "P208", category: .certified,
            engine: "Rotax 912 S2, 100 hp", confidence: .approximate,
            caveats: [
                emptyMassCaveat,
                "Arms (datum at the wing leading edge) and the rectangular CG range are approximations — replace with the AFM values.",
                "Rotax 912: MOGAS (EN 228, RON ≥ 95), AVGAS UL91 or 100LL per the Rotax operator's manual; density set for MOGAS.",
            ],
            performance: performance(
                Phases(cruiseTAS: 105, cruiseLph: 18, climbTAS: 65, climbFpm: 700, climbLph: 25,
                       descentTAS: 105, descentFpm: 500, descentLph: 12, taxiL: 2),
                Speeds(vso: 39, vr: 48, vx: 60, vy: 68, vne: 145, bestGlide: 65, glideRatio: 11),
                Book(takeoffRoll: 200, takeoff50: 360, landingRoll: 140, landing50: 350),
                maxCrosswindKt: 15, serviceCeilingFt: 13_000),
            fuel: fuelSystem(.mogas, usableL: 98, unusableL: 2),
            weightBalance: weightBalance(
                .kilogramsMeters, emptyMass: 405, emptyArm: 0.40, mtom: 650,
                stations: stations(t, [
                    seat("Pilot", 0.33, default: 80),
                    seat("Passenger", 0.33),
                    tank("Left wing tank", 0.42, liters: 49),
                    tank("Right wing tank", 0.42, liters: 49),
                    baggage("Baggage", 1.15, max: 20),
                ]),
                envelopes: [
                    envelope("Normal", [(0.31, 380), (0.31, 650), (0.48, 650), (0.48, 380)]),
                ]),
            equipment: equipment(comNav: "SY", surveillance: "S", emergencyRadios: "VE"))
    }()

    /// Aquila A211 (CS-VLA, Rotax 912).
    public static let aquilaA211: Template = {
        let t: UInt8 = 11
        return make(
            index: t, id: "a211", manufacturer: "Aquila", model: "A211", icaoType: "ZZZZ", fplTypeRemark: "AQUILA A211",
            category: .certified, engine: "Rotax 912 S, 100 hp", confidence: .approximate,
            caveats: [
                emptyMassCaveat,
                "Filed as ZZZZ with TYP/AQUILA A211: ICAO Doc 8643 may list a designator for the A210/A211 family — verify and use it if so.",
                "Arms (datum at the wing-root leading edge) and the rectangular CG range are approximations — replace with the AFM values.",
                "Rotax 912: MOGAS (EN 228, RON ≥ 95), AVGAS UL91 or 100LL per the Rotax operator's manual; density set for MOGAS.",
            ],
            performance: performance(
                Phases(cruiseTAS: 115, cruiseLph: 20, climbTAS: 65, climbFpm: 750, climbLph: 26,
                       descentTAS: 115, descentFpm: 500, descentLph: 14, taxiL: 2),
                Speeds(vso: 43, vr: 50, vx: 57, vy: 70, vne: 165, bestGlide: 70, glideRatio: 14),
                Book(takeoffRoll: 210, takeoff50: 385, landingRoll: 200, landing50: 420),
                maxCrosswindKt: 15, serviceCeilingFt: 14_000),
            fuel: fuelSystem(.mogas, usableL: 108, unusableL: 2),
            weightBalance: weightBalance(
                .kilogramsMeters, emptyMass: 515, emptyArm: 0.37, mtom: 750,
                stations: stations(t, [
                    seat("Pilot", 0.30, default: 80),
                    seat("Passenger", 0.30),
                    tank("Left wing tank", 0.25, liters: 54),
                    tank("Right wing tank", 0.25, liters: 54),
                    baggage("Baggage", 1.10, max: 40),
                ]),
                envelopes: [
                    envelope("Normal", [(0.29, 480), (0.29, 750), (0.45, 750), (0.45, 480)]),
                ]),
            equipment: equipment(comNav: "SY", surveillance: "S", emergencyRadios: "VE"))
    }()

    /// Comco Ikarus C42 (ULM, 472.5 kg).
    public static let ikarusC42: Template = {
        let t: UInt8 = 14
        return make(
            index: t, id: "c42", manufacturer: "Comco Ikarus", model: "C42", icaoType: "C42", category: .ultralight,
            engine: "Rotax 912 UL, 80 hp", confidence: .approximate,
            caveats: [
                emptyMassCaveat,
                "MTOM 472.5 kg: the classic two-seat ULM limit with a ballistic rescue system. Belgian ULM rules (FPS Mobility) and the aircraft's own approval decide the actual limit — check them.",
                "ICAO designator C42; if your flight-plan service rejects it, file ZZZZ with TYP/IKARUS C42.",
                "Arms (datum at the wing leading edge) and the rectangular CG range are approximations — replace with the manufacturer's values.",
                "Ultralight: no ELT assumed; equipment set to VHF with 8.33 kHz and a Mode S transponder — adjust.",
            ],
            performance: performance(
                Phases(cruiseTAS: 90, cruiseLph: 15, climbTAS: 60, climbFpm: 800, climbLph: 20,
                       descentTAS: 90, descentFpm: 500, descentLph: 10, taxiL: 1.5),
                Speeds(vso: 35, vr: 40, vx: 50, vy: 55, vne: 119, bestGlide: 55, glideRatio: 8.5),
                Book(takeoffRoll: 100, takeoff50: 250, landingRoll: 80, landing50: 230),
                maxCrosswindKt: 12, serviceCeilingFt: 10_000),
            fuel: fuelSystem(.mogas, usableL: 63, unusableL: 2),
            weightBalance: weightBalance(
                .kilogramsMeters, emptyMass: 290, emptyArm: 0.28, mtom: 472.5,
                stations: stations(t, [
                    seat("Pilot", 0.36, default: 80),
                    seat("Passenger", 0.36),
                    tank("Fuel", 0.80, liters: 63),
                    baggage("Baggage", 0.90, max: 10),
                ]),
                envelopes: [
                    envelope("Normal", [(0.215, 270), (0.215, 472.5), (0.410, 472.5), (0.410, 270)]),
                ]),
            equipment: equipment(comNav: "VY", surveillance: "S", emergencyRadios: "V"))
    }()
}
