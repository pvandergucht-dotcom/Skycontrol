import Foundation
import SkyCore

/// Where the planned taxi and trip fuel is taken from when the take-off and landing
/// conditions are computed.
public enum WeightBalanceFuelBurnSource: Codable, Hashable, Sendable {
    /// From every fuel station in proportion to the fuel it holds at that moment
    /// (e.g. a high-wing Cessna with the selector on BOTH).
    case proportional
    /// From one tank first (e.g. the main tank of a DR400). If that tank runs dry, the
    /// remainder is taken proportionally from the other tanks and a finding is raised.
    case station(UUID)
}

/// A structural limit that applies to the SUM of several stations, e.g. the Cessna 172S
/// "baggage areas A + B together ≤ 120 lb". SkyCore's `LoadStation` only carries a
/// per-station limit, so combined limits are supplied to the calculator separately.
public struct WeightBalanceCombinedLimit: Codable, Hashable, Sendable, Identifiable {
    public var id: String { name }
    /// "Baggage A + B".
    public var name: String
    /// Stations whose masses are added up (fuel stations count with their fuel mass).
    public var stationIDs: [UUID]
    /// Maximum combined mass in the profile's mass unit.
    public var maxMass: Double

    public init(name: String, stationIDs: [UUID], maxMass: Double) {
        self.name = name
        self.stationIDs = stationIDs
        self.maxMass = maxMass
    }
}

/// The pilot's loading for one flight — the input of `WeightBalanceCalculator`.
///
/// * Seats, baggage and "other" stations are entered as a MASS in the profile's mass unit
///   (kg for kg/m and kg/mm profiles, lb for lb/in profiles).
/// * Fuel stations are entered in LITRES and converted with the aircraft's fuel density.
/// * Taxi fuel is burnt between ramp and take-off; trip fuel between take-off and landing.
public struct WeightBalanceLoadSheet: Codable, Hashable, Sendable {
    /// Mass per non-fuel station, keyed by `LoadStation.id` (profile mass unit).
    public var stationMasses: [UUID: Double]
    /// Fuel per fuel station, keyed by `LoadStation.id`, in litres.
    public var fuelLiters: [UUID: Double]
    /// Fuel used for start, run-up and taxi (litres).
    public var taxiFuelL: Double
    /// Fuel planned to be burnt between take-off and landing (litres).
    public var tripFuelL: Double
    /// Which tank(s) the taxi and trip fuel are taken from.
    public var fuelBurnSource: WeightBalanceFuelBurnSource

    public init(stationMasses: [UUID: Double] = [:], fuelLiters: [UUID: Double] = [:], taxiFuelL: Double = 0,
                tripFuelL: Double = 0, fuelBurnSource: WeightBalanceFuelBurnSource = .proportional) {
        self.stationMasses = stationMasses
        self.fuelLiters = fuelLiters
        self.taxiFuelL = taxiFuelL
        self.tripFuelL = tripFuelL
        self.fuelBurnSource = fuelBurnSource
    }

    /// A sheet pre-filled from the profile: every non-fuel station gets its `defaultMass`;
    /// fuel stations are filled to their capacity when `fillTanks` is true, otherwise empty.
    public init(profile: WeightBalanceProfile, fillTanks: Bool = false, taxiFuelL: Double = 0, tripFuelL: Double = 0,
                fuelBurnSource: WeightBalanceFuelBurnSource = .proportional) {
        var masses: [UUID: Double] = [:]
        var fuel: [UUID: Double] = [:]
        for station in profile.stations {
            if station.kind == .fuel {
                fuel[station.id] = fillTanks ? SkyAircraftSupport.nonNegative(station.fuelCapacityL ?? 0) : 0
            } else {
                masses[station.id] = SkyAircraftSupport.nonNegative(station.defaultMass)
            }
        }
        self.init(stationMasses: masses, fuelLiters: fuel, taxiFuelL: taxiFuelL, tripFuelL: tripFuelL,
                  fuelBurnSource: fuelBurnSource)
    }

    /// Mass entered for a non-fuel station (0 when not set).
    public func mass(at stationID: UUID) -> Double { stationMasses[stationID] ?? 0 }

    /// Fuel entered for a fuel station in litres (0 when not set).
    public func fuel(at stationID: UUID) -> Double { fuelLiters[stationID] ?? 0 }

    /// Sets the mass of a non-fuel station.
    public mutating func setMass(_ mass: Double, at stationID: UUID) { stationMasses[stationID] = mass }

    /// Sets the fuel (litres) of a fuel station.
    public mutating func setFuel(_ liters: Double, at stationID: UUID) { fuelLiters[stationID] = liters }

    /// Total fuel on board at the ramp, litres (negative entries count as zero).
    public var totalFuelL: Double { fuelLiters.values.reduce(0) { $0 + SkyAircraftSupport.nonNegative($1) } }

    /// Total of the non-fuel station masses (negative entries count as zero).
    public var totalPayloadMass: Double { stationMasses.values.reduce(0) { $0 + SkyAircraftSupport.nonNegative($1) } }
}

/// How fuel is distributed when searching for the maximum fuel load.
public enum WeightBalanceFuelFill: Codable, Hashable, Sendable {
    /// All fuel stations are filled together in proportion to their capacity (equal
    /// split when capacities are unknown).
    case proportionalToCapacity
    /// Only this station varies; the other tanks keep the fuel entered in the sheet.
    case station(UUID)
}
