import Foundation
import SkyCore

// Piper and Cirrus types — W&B in pounds and inches as in their POHs.

extension AircraftTemplates {
    /// Piper PA-28-161 Warrior II (160 hp).
    public static let piperPA28161Warrior: Template = {
        let t: UInt8 = 4
        return make(
            index: t, id: "pa28-161", manufacturer: "Piper", model: "PA-28-161 Warrior II", icaoType: "P28A",
            category: .certified, engine: "Lycoming O-320-D3G, 160 hp", confidence: .approximate,
            caveats: [
                emptyMassCaveat,
                "Datum 78.4 in ahead of the wing leading edge. CG envelope approximate — copy it from your POH section 6.",
                "Utility category limits (lower mass, narrower CG range) are not modelled.",
                "Book distances: ISA sea level, MTOM, flaps 0°/25° as per POH chart, paved dry runway.",
            ],
            performance: performance(
                Phases(cruiseTAS: 105, cruiseLph: 30, climbTAS: 79, climbFpm: 600, climbLph: 38,
                       descentTAS: 110, descentFpm: 500, descentLph: 22, taxiL: 4),
                Speeds(vso: 44, vr: 52, vx: 63, vy: 79, vne: 160, bestGlide: 73, glideRatio: 9),
                Book(takeoffRoll: 297, takeoff50: 454, landingRoll: 181, landing50: 340),
                maxCrosswindKt: 17, serviceCeilingFt: 11_000),
            fuel: fuelSystem(.avgas100LL, usableL: 181.7, unusableL: 7.6),
            weightBalance: weightBalance(
                .poundsInches, emptyMass: 1450, emptyArm: 86.0, mtom: 2325,
                stations: stations(t, [
                    seat("Pilot", 80.5, default: 176),
                    seat("Front passenger", 80.5),
                    seat("Rear passenger left", 118.1),
                    seat("Rear passenger right", 118.1),
                    tank("Fuel (both wings)", 95.0, liters: 181.7),
                    baggage("Baggage", 142.8, max: 200),
                ]),
                envelopes: [
                    envelope("Normal", [(83.0, 1200), (83.0, 1950), (87.0, 2325), (93.0, 2325), (93.0, 1200)]),
                ]),
            equipment: equipment(comNav: "SY", surveillance: "S", emergencyRadios: "VE"))
    }()

    /// Piper PA-28-181 Archer II/III (180 hp).
    public static let piperPA28181Archer: Template = {
        let t: UInt8 = 5
        return make(
            index: t, id: "pa28-181", manufacturer: "Piper", model: "PA-28-181 Archer", icaoType: "P28A",
            category: .certified, engine: "Lycoming O-360-A4M, 180 hp", confidence: .approximate,
            caveats: [
                emptyMassCaveat,
                "Datum 78.4 in ahead of the wing leading edge. CG envelope approximate — copy it from your POH section 6.",
                "Book distances: ISA sea level, MTOM, paved dry runway.",
            ],
            performance: performance(
                Phases(cruiseTAS: 115, cruiseLph: 36, climbTAS: 76, climbFpm: 650, climbLph: 45,
                       descentTAS: 120, descentFpm: 500, descentLph: 25, taxiL: 4),
                Speeds(vso: 45, vr: 52, vx: 64, vy: 76, vne: 154, bestGlide: 76, glideRatio: 9),
                Book(takeoffRoll: 265, takeoff50: 495, landingRoll: 282, landing50: 424),
                maxCrosswindKt: 17, serviceCeilingFt: 13_240),
            fuel: fuelSystem(.avgas100LL, usableL: 181.7, unusableL: 7.6),
            weightBalance: weightBalance(
                .poundsInches, emptyMass: 1600, emptyArm: 86.5, mtom: 2550,
                stations: stations(t, [
                    seat("Pilot", 80.5, default: 176),
                    seat("Front passenger", 80.5),
                    seat("Rear passenger left", 118.1),
                    seat("Rear passenger right", 118.1),
                    tank("Fuel (both wings)", 95.0, liters: 181.7),
                    baggage("Baggage", 142.8, max: 200),
                ]),
                envelopes: [
                    envelope("Normal", [(82.0, 1200), (82.0, 2050), (88.3, 2550), (93.0, 2550), (93.0, 1200)]),
                ]),
            equipment: equipment(comNav: "SY", surveillance: "S", emergencyRadios: "VE"))
    }()

    /// Cirrus SR20 (G3-era values, 200 hp).
    public static let cirrusSR20: Template = {
        let t: UInt8 = 12
        return make(
            index: t, id: "sr20", manufacturer: "Cirrus", model: "SR20", icaoType: "SR20", category: .certified,
            engine: "Continental IO-360-ES, 200 hp", confidence: .approximate,
            caveats: [
                emptyMassCaveat,
                "MTOM, fuel capacity and CG envelope differ between generations (G1–G6) — copy yours from the POH.",
                "Datum 100 in ahead of the firewall. Envelope approximate.",
                "Equipped with CAPS (Cirrus Airframe Parachute System) — follow the POH CAPS procedures.",
            ],
            performance: performance(
                Phases(cruiseTAS: 150, cruiseLph: 40, climbTAS: 96, climbFpm: 700, climbLph: 55,
                       descentTAS: 160, descentFpm: 500, descentLph: 30, taxiL: 6),
                Speeds(vso: 56, vr: 65, vx: 81, vy: 96, vne: 200, bestGlide: 96, glideRatio: 9),
                Book(takeoffRoll: 313, takeoff50: 514, landingRoll: 277, landing50: 622),
                maxCrosswindKt: 20, serviceCeilingFt: 17_500),
            fuel: fuelSystem(.avgas100LL, usableL: 212, unusableL: 9.5),
            weightBalance: weightBalance(
                .poundsInches, emptyMass: 2100, emptyArm: 139.5, mtom: 3050,
                stations: stations(t, [
                    seat("Pilot", 143.5, default: 176),
                    seat("Front passenger", 143.5),
                    seat("Rear passenger left", 180),
                    seat("Rear passenger right", 180),
                    tank("Fuel (both wings)", 154.9, liters: 212),
                    baggage("Baggage", 208, max: 130),
                ]),
                envelopes: [
                    envelope("Normal", [(137.8, 2000), (137.8, 2110), (138.7, 2700), (141.4, 3050), (148.1, 3050), (148.1, 2000)]),
                ]),
            equipment: equipment(comNav: "SGY", surveillance: "S", emergencyRadios: "VE"))
    }()

    /// Cirrus SR22 (G3-era values, 310 hp).
    public static let cirrusSR22: Template = {
        let t: UInt8 = 13
        return make(
            index: t, id: "sr22", manufacturer: "Cirrus", model: "SR22", icaoType: "SR22", category: .certified,
            engine: "Continental IO-550-N, 310 hp", confidence: .approximate,
            caveats: [
                emptyMassCaveat,
                "MTOM, fuel capacity and CG envelope differ between generations (G1–G7) — copy yours from the POH.",
                "Datum 100 in ahead of the firewall. Envelope approximate.",
                "Equipped with CAPS (Cirrus Airframe Parachute System) — follow the POH CAPS procedures.",
            ],
            performance: performance(
                Phases(cruiseTAS: 175, cruiseLph: 60, climbTAS: 101, climbFpm: 1000, climbLph: 95,
                       descentTAS: 180, descentFpm: 500, descentLph: 40, taxiL: 8),
                Speeds(vso: 60, vr: 70, vx: 84, vy: 101, vne: 205, bestGlide: 88, glideRatio: 9),
                Book(takeoffRoll: 313, takeoff50: 480, landingRoll: 348, landing50: 709),
                maxCrosswindKt: 21, serviceCeilingFt: 17_500),
            fuel: fuelSystem(.avgas100LL, usableL: 348.3, unusableL: 9.5),
            weightBalance: weightBalance(
                .poundsInches, emptyMass: 2270, emptyArm: 139.3, mtom: 3400,
                stations: stations(t, [
                    seat("Pilot", 143.5, default: 176),
                    seat("Front passenger", 143.5),
                    seat("Rear passenger left", 180),
                    seat("Rear passenger right", 180),
                    tank("Fuel (both wings)", 154.9, liters: 348.3),
                    baggage("Baggage", 208, max: 130),
                ]),
                envelopes: [
                    envelope("Normal", [(137.8, 2100), (139.1, 2700), (142.3, 3400), (148.1, 3400), (148.1, 2100)]),
                ]),
            equipment: equipment(comNav: "SGY", surveillance: "S", emergencyRadios: "VE"))
    }()

    /// Piper J-3 Cub (65 hp), tandem tailwheel, flown solo from the rear seat.
    public static let piperJ3Cub: Template = {
        let t: UInt8 = 15
        return make(
            index: t, id: "j3", manufacturer: "Piper", model: "J-3 Cub", icaoType: "J3", category: .certified,
            engine: "Continental A-65, 65 hp", confidence: .approximate,
            caveats: [
                emptyMassCaveat,
                "Vintage type: arms (datum at the wing leading edge), fuel arm and CG range are approximations — use the aircraft's own W&B record.",
                "Solo from the REAR seat only (CG). Many Cubs differ (engine, tanks, STCs).",
                "Speeds converted from mph; no crosswind limit is published — 10 kt is a conservative placeholder.",
                "Equipment set to a handheld VHF radio, no transponder, no ELT — adjust to the actual fit.",
            ],
            performance: performance(
                Phases(cruiseTAS: 63, cruiseLph: 15, climbTAS: 45, climbFpm: 450, climbLph: 17,
                       descentTAS: 65, descentFpm: 400, descentLph: 12, taxiL: 1),
                Speeds(vso: 33, vr: 35, vx: 39, vy: 45, vne: 106, bestGlide: 45, glideRatio: 8),
                Book(takeoffRoll: 115, takeoff50: 225, landingRoll: 90, landing50: 200),
                maxCrosswindKt: 10, serviceCeilingFt: 11_500),
            fuel: fuelSystem(.avgas100LL, usableL: 45, unusableL: 0.4),
            weightBalance: weightBalance(
                .poundsInches, emptyMass: 680, emptyArm: 12.0, mtom: 1220,
                stations: stations(t, [
                    seat("Rear seat (solo pilot)", 36, default: 176),
                    seat("Front seat", 9),
                    tank("Fuel (nose tank)", -5, liters: 45),
                    baggage("Baggage", 49, max: 20),
                ]),
                envelopes: [
                    envelope("Normal", [(11.0, 650), (11.0, 1220), (20.0, 1220), (20.0, 650)]),
                ]),
            equipment: equipment(comNav: "V", surveillance: "N", emergencyRadios: "V"))
    }()
}
