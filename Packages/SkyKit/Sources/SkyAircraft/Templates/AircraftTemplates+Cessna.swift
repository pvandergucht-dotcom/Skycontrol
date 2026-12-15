import Foundation
import SkyCore

// Cessna single-engine pistons. W&B in the POH's own units (lb / inches aft of the datum,
// the front face of the firewall). Fuel stations are USABLE fuel; unusable fuel is part
// of the basic empty mass, as in the POH.

extension AircraftTemplates {
    static let emptyMassCaveat = "Empty mass and empty arm are examples only — use the aircraft's current weighing report."

    /// Cessna 152 (1978+, 110 hp), standard tanks.
    public static let cessna152: Template = {
        let t: UInt8 = 1
        return make(
            index: t, id: "c152", manufacturer: "Cessna", model: "152", icaoType: "C152", category: .certified,
            engine: "Lycoming O-235-L2C, 110 hp", confidence: .typicalPublished,
            caveats: [
                emptyMassCaveat,
                "Standard tanks (24.5 USG usable). Long-range tanks (37.5 USG usable) are not modelled.",
                "Normal and utility category share the same CG limits on most 152s — check your POH.",
                "Book distances: short-field technique, ISA sea level, 1670 lb, paved dry runway.",
            ],
            performance: performance(
                Phases(cruiseTAS: 95, cruiseLph: 23, climbTAS: 67, climbFpm: 650, climbLph: 30,
                       descentTAS: 100, descentFpm: 500, descentLph: 18, taxiL: 3),
                Speeds(vso: 35, vr: 50, vx: 55, vy: 67, vne: 149, bestGlide: 60, glideRatio: 8.5),
                Book(takeoffRoll: 221, takeoff50: 408, landingRoll: 145, landing50: 366),
                maxCrosswindKt: 12, serviceCeilingFt: 14_700),
            fuel: fuelSystem(.avgas100LL, usableL: 92.7, unusableL: 5.7),
            weightBalance: weightBalance(
                .poundsInches, emptyMass: 1130, emptyArm: 30.3, maxRamp: 1675, mtom: 1670, mlm: 1670,
                stations: stations(t, [
                    seat("Pilot", 39, default: 176),
                    seat("Passenger", 39),
                    tank("Fuel", 42, liters: 92.7),
                    baggage("Baggage area 1", 64, max: 120),
                    baggage("Baggage area 2", 84, max: 40),
                ]),
                envelopes: [
                    envelope("Normal", [(31.0, 1050), (31.0, 1350), (32.65, 1670), (36.5, 1670), (36.5, 1050)]),
                ]),
            equipment: equipment(comNav: "OVY", surveillance: "S", emergencyRadios: "VE"),
            combinedLimits: [
                WeightBalanceCombinedLimit(name: "Baggage areas 1 + 2", stationIDs: [stationID(t, 4), stationID(t, 5)],
                                           maxMass: 120),
            ])
    }()

    /// Cessna 172S Skyhawk SP (180 hp).
    public static let cessna172S: Template = {
        let t: UInt8 = 2
        return make(
            index: t, id: "c172s", manufacturer: "Cessna", model: "172S Skyhawk SP", icaoType: "C172", category: .certified,
            engine: "Lycoming IO-360-L2A, 180 hp", confidence: .typicalPublished,
            caveats: [
                emptyMassCaveat,
                "Utility category (max 2200 lb, CG 35.0–40.5 in) normally requires the rear seats and baggage areas to be empty — see the POH.",
                "Book distances: short-field technique, ISA sea level, 2550 lb, paved dry runway.",
            ],
            performance: performance(
                Phases(cruiseTAS: 110, cruiseLph: 32, climbTAS: 74, climbFpm: 700, climbLph: 45,
                       descentTAS: 115, descentFpm: 500, descentLph: 25, taxiL: 5.3),
                Speeds(vso: 40, vr: 55, vx: 62, vy: 74, vne: 163, bestGlide: 68, glideRatio: 9),
                Book(takeoffRoll: 293, takeoff50: 497, landingRoll: 175, landing50: 407),
                maxCrosswindKt: 15, serviceCeilingFt: 14_000),
            fuel: fuelSystem(.avgas100LL, usableL: 200.6, unusableL: 11.4),
            weightBalance: weightBalance(
                .poundsInches, emptyMass: 1680, emptyArm: 40.0, maxRamp: 2558, mtom: 2550, mlm: 2550,
                stations: stations(t, [
                    seat("Pilot", 37, default: 176),
                    seat("Front passenger", 37),
                    seat("Rear passenger left", 73),
                    seat("Rear passenger right", 73),
                    tank("Fuel (both wings)", 48, liters: 200.6),
                    baggage("Baggage area A", 95, max: 120),
                    baggage("Baggage area B", 123, max: 50),
                ]),
                envelopes: [
                    envelope("Normal", [(35.0, 1500), (35.0, 1950), (41.0, 2550), (47.3, 2550), (47.3, 1500)]),
                    envelope("Utility", [(35.0, 1500), (35.0, 1950), (35.5, 2200), (40.5, 2200), (40.5, 1500)]),
                ]),
            equipment: equipment(comNav: "SGY", surveillance: "S", emergencyRadios: "VE"),
            combinedLimits: [
                WeightBalanceCombinedLimit(name: "Baggage areas A + B", stationIDs: [stationID(t, 6), stationID(t, 7)],
                                           maxMass: 120),
            ])
    }()

    /// Cessna 182T Skylane (230 hp).
    public static let cessna182T: Template = {
        let t: UInt8 = 3
        return make(
            index: t, id: "c182t", manufacturer: "Cessna", model: "182T Skylane", icaoType: "C182", category: .certified,
            engine: "Lycoming IO-540-AB1A5, 230 hp", confidence: .approximate,
            caveats: [
                emptyMassCaveat,
                "CG envelope and baggage-area arms are approximate — copy them from your POH section 6.",
                "Maximum landing mass (2950 lb) is lower than MTOM (3100 lb).",
                "Book distances: short-field technique, ISA sea level, MTOM, paved dry runway.",
            ],
            performance: performance(
                Phases(cruiseTAS: 140, cruiseLph: 50, climbTAS: 80, climbFpm: 800, climbLph: 60,
                       descentTAS: 145, descentFpm: 500, descentLph: 35, taxiL: 6),
                Speeds(vso: 49, vr: 50, vx: 63, vy: 80, vne: 175, bestGlide: 76, glideRatio: 9),
                Book(takeoffRoll: 242, takeoff50: 461, landingRoll: 180, landing50: 411),
                maxCrosswindKt: 15, serviceCeilingFt: 18_100),
            fuel: fuelSystem(.avgas100LL, usableL: 329.3, unusableL: 18.9),
            weightBalance: weightBalance(
                .poundsInches, emptyMass: 1970, emptyArm: 38.5, maxRamp: 3110, mtom: 3100, mlm: 2950,
                stations: stations(t, [
                    seat("Pilot", 37, default: 176),
                    seat("Front passenger", 37),
                    seat("Rear passenger left", 74),
                    seat("Rear passenger right", 74),
                    tank("Fuel (both wings)", 46.5, liters: 329.3),
                    baggage("Baggage area A", 97, max: 120),
                    baggage("Baggage area B", 116, max: 80),
                    baggage("Baggage area C", 129, max: 80),
                ]),
                envelopes: [
                    envelope("Normal", [(33.0, 1800), (33.0, 2250), (35.5, 2700), (40.9, 3100), (46.0, 3100), (46.0, 1800)]),
                ]),
            equipment: equipment(comNav: "SGY", surveillance: "S", emergencyRadios: "VE"),
            combinedLimits: [
                WeightBalanceCombinedLimit(name: "Baggage areas A + B + C",
                                           stationIDs: [stationID(t, 6), stationID(t, 7), stationID(t, 8)], maxMass: 200),
            ])
    }()
}
