import Foundation

public enum FuelType: String, Codable, CaseIterable, Sendable {
    case avgas100LL = "AVGAS 100LL"
    case ul91 = "UL91"
    case mogas = "MOGAS"
    case jetA1 = "JET A-1"
    case diesel = "DIESEL"
    case electric = "ELECTRIC"

    /// Typical density in kg/L at 15 °C.
    public var defaultDensityKgPerL: Double {
        switch self {
        case .avgas100LL, .ul91: 0.72
        case .mogas: 0.74
        case .jetA1: 0.80
        case .diesel: 0.84
        case .electric: 0
        }
    }
}

public enum WakeTurbulenceCategory: String, Codable, CaseIterable, Sendable {
    case light = "L", medium = "M", heavy = "H", superHeavy = "J"
}

/// Cruise/climb/descent performance used by the planner.
public struct AircraftPerformance: Codable, Hashable, Sendable {
    public var cruiseTASKt: Double = 105
    public var cruiseFuelLph: Double = 30
    public var climbTASKt: Double = 75
    public var climbRateFpm: Double = 600
    public var climbFuelLph: Double = 40
    public var descentTASKt: Double = 110
    public var descentRateFpm: Double = 500
    public var descentFuelLph: Double = 22
    /// Fuel for engine start, run-up and taxi.
    public var taxiFuelL: Double = 4
    /// Best-glide indicated airspeed and glide ratio (still air), for the glide-range ring.
    public var bestGlideKIAS: Double = 65
    public var glideRatio: Double = 9
    public var vsoKIAS: Double = 48
    public var vrKIAS: Double = 55
    public var vxKIAS: Double = 62
    public var vyKIAS: Double = 74
    public var vneKIAS: Double = 160
    /// Maximum demonstrated crosswind component.
    public var maxCrosswindKt: Double = 15
    public var serviceCeilingFt: Double = 13_000
    /// Book take-off and landing distances (to/from 50 ft, ISA sea level, MTOM, dry paved).
    public var takeoffDistance50ftM: Double = 480
    public var landingDistance50ftM: Double = 400
    public var takeoffGroundRollM: Double = 290
    public var landingGroundRollM: Double = 170

    public init() {}
}

public struct AircraftFuelSystem: Codable, Hashable, Sendable {
    public var type: FuelType = .avgas100LL
    public var usableL: Double = 140
    public var unusableL: Double = 11
    /// Overrides the fuel type's default density when set.
    public var densityKgPerL: Double?

    public init() {}

    public var density: Double { densityKgPerL ?? type.defaultDensityKgPerL }
}

/// Units in which a W&B profile is expressed. All W&B arithmetic is done in these units.
public enum WeightBalanceUnits: String, Codable, CaseIterable, Sendable {
    case kilogramsMeters, kilogramsMillimeters, poundsInches

    public var massUnit: MassUnit { self == .poundsInches ? .pounds : .kilograms }
    public var armSymbol: String {
        switch self { case .kilogramsMeters: "m"; case .kilogramsMillimeters: "mm"; case .poundsInches: "in" }
    }
}

public struct LoadStation: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case seat, baggage, fuel, other }

    public var id: UUID
    public var name: String
    public var kind: Kind
    /// Lever arm from the datum, in the profile's arm unit.
    public var arm: Double
    /// Structural limit for this station (profile mass unit), if published.
    public var maxMass: Double?
    /// Default load (mass unit) — seats and baggage.
    public var defaultMass: Double
    /// For fuel stations: tank capacity in litres (usable).
    public var fuelCapacityL: Double?

    public init(id: UUID = UUID(), name: String, kind: Kind, arm: Double, maxMass: Double? = nil,
                defaultMass: Double = 0, fuelCapacityL: Double? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.arm = arm
        self.maxMass = maxMass
        self.defaultMass = defaultMass
        self.fuelCapacityL = fuelCapacityL
    }
}

/// One vertex of a CG envelope (arm, mass) in profile units.
public struct EnvelopePoint: Codable, Hashable, Sendable {
    public var arm: Double
    public var mass: Double
    public init(arm: Double, mass: Double) { self.arm = arm; self.mass = mass }
}

public struct CGEnvelope: Identifiable, Codable, Hashable, Sendable {
    public var id: String { name }
    /// "Normal", "Utility", …
    public var name: String
    /// Polygon vertices in order (closed implicitly).
    public var points: [EnvelopePoint]
    public init(name: String, points: [EnvelopePoint]) { self.name = name; self.points = points }
}

public struct WeightBalanceProfile: Codable, Hashable, Sendable {
    public var units: WeightBalanceUnits = .kilogramsMeters
    public var emptyMass: Double = 760
    public var emptyArm: Double = 1.00
    public var maxRampMass: Double?
    public var maxTakeoffMass: Double = 1111
    public var maxLandingMass: Double?
    public var maxZeroFuelMass: Double?
    public var stations: [LoadStation] = []
    public var envelopes: [CGEnvelope] = []

    public init() {}

    public var emptyMoment: Double { emptyMass * emptyArm }
}

/// ICAO FPL item 10 / 18 / 19 data.
public struct AircraftEquipment: Codable, Hashable, Sendable {
    /// Item 10a, e.g. "SDFGY" or "S" (S = standard VHF RTF, VOR, ILS).
    public var comNav: String = "SY"
    /// Item 10b, e.g. "S" (mode S incl. pressure altitude) or "EB1".
    public var surveillance: String = "S"
    /// Item 18 PBN/ if any.
    public var pbn: String?
    /// Other item 18 indicators (NAV/, COM/, …) appended verbatim.
    public var item18Extras: String?
    /// Item 19 R/: U (UHF 243), V (VHF 121.5), E (ELT).
    public var emergencyRadios: String = "VE"
    /// Item 19 S/ survival equipment: P polar, D desert, M maritime, J jungle.
    public var survivalEquipment: String = ""
    /// Item 19 J/ jackets: L light, F fluorescein, U UHF, V VHF.
    public var jackets: String = ""
    public var dinghyCount: Int?
    public var dinghyCapacity: Int?
    public var dinghyCovered: Bool?
    public var dinghyColour: String?

    public init() {}
}

/// A pilot-maintained aircraft profile. Defaults describe a generic C172-class aeroplane.
public struct AircraftProfile: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    /// Registration, e.g. "OO-ABC".
    public var registration: String
    /// ICAO type designator, e.g. "C172", "P28A", "DR40", "ZZZZ".
    public var icaoType: String
    /// Free text model name, e.g. "Cessna 172S Skyhawk".
    public var model: String
    public var wakeCategory: WakeTurbulenceCategory
    public var colourAndMarkings: String
    public var homeBase: String?
    public var performance: AircraftPerformance
    public var fuel: AircraftFuelSystem
    public var weightBalance: WeightBalanceProfile
    public var equipment: AircraftEquipment
    public var notes: String?

    public init(id: UUID = UUID(), registration: String, icaoType: String, model: String,
                wakeCategory: WakeTurbulenceCategory = .light, colourAndMarkings: String = "",
                homeBase: String? = nil, performance: AircraftPerformance = .init(), fuel: AircraftFuelSystem = .init(),
                weightBalance: WeightBalanceProfile = .init(), equipment: AircraftEquipment = .init(), notes: String? = nil) {
        self.id = id
        self.registration = registration
        self.icaoType = icaoType
        self.model = model
        self.wakeCategory = wakeCategory
        self.colourAndMarkings = colourAndMarkings
        self.homeBase = homeBase
        self.performance = performance
        self.fuel = fuel
        self.weightBalance = weightBalance
        self.equipment = equipment
        self.notes = notes
    }

    /// Registration without the dash, as used in FPL item 7 ("OOABC").
    public var callsignForFPL: String { registration.replacingOccurrences(of: "-", with: "").uppercased() }

    /// Endurance on usable fuel at cruise, in hours.
    public var cruiseEnduranceHours: Double {
        performance.cruiseFuelLph > 0 ? fuel.usableL / performance.cruiseFuelLph : 0
    }
}
