import Foundation
import SkyCore

/// A library of starting-point aircraft profiles for common European GA and ULM types.
///
/// Every template carries "Typical values — replace with the aircraft's own POH /
/// weighing report." in its notes. The values are typical public POH-style figures;
/// where the author was not confident (especially station arms and CG envelopes of
/// some types) conservative, plausible values were used and the template's
/// `dataConfidence` is `.approximate` with explicit caveats. NEVER fly on a template:
/// every individual aircraft has its own empty mass, empty arm and equipment.
public enum AircraftTemplates {
    /// The sentence put at the top of every template's notes.
    public static let disclaimer = "Typical values — replace with the aircraft's own POH / weighing report."

    /// One template of the library.
    public struct Template: Identifiable, Hashable, Sendable {
        public enum Category: String, Codable, CaseIterable, Sendable {
            /// Type-certified aeroplane (CS-23, CS-VLA, CS-LSA, or legacy national certification).
            case certified
            /// Ultralight / microlight (Belgian "ULM"), nationally regulated.
            case ultralight

            public var title: String { self == .certified ? "Certified aeroplane" : "Ultralight (ULM)" }
        }

        public enum DataConfidence: String, Codable, CaseIterable, Sendable {
            /// Values follow commonly published POH figures for the type/variant.
            case typicalPublished
            /// Some values (see `caveats`) are plausible approximations, not POH data.
            case approximate
        }

        /// Stable key, e.g. "c172s".
        public var id: String
        public var manufacturer: String
        /// "172S Skyhawk SP".
        public var model: String
        /// ICAO type designator for FPL item 9, or "ZZZZ".
        public var icaoType: String
        /// FPL item 18 "TYP/" text when `icaoType` is ZZZZ.
        public var fplTypeRemark: String?
        public var category: Category
        /// "Lycoming IO-360-L2A, 180 hp".
        public var engine: String
        public var dataConfidence: DataConfidence
        /// Type-specific warnings about the template values.
        public var caveats: [String]
        /// The profile (registration "TEMPLATE"); use `makeProfile(registration:)` to create a real one.
        public var profile: AircraftProfile
        /// Combined station limits (e.g. baggage areas together).
        public var combinedLimits: [WeightBalanceCombinedLimit]

        public init(id: String, manufacturer: String, model: String, icaoType: String, fplTypeRemark: String? = nil,
                    category: Category, engine: String, dataConfidence: DataConfidence, caveats: [String],
                    profile: AircraftProfile, combinedLimits: [WeightBalanceCombinedLimit] = []) {
            self.id = id
            self.manufacturer = manufacturer
            self.model = model
            self.icaoType = icaoType
            self.fplTypeRemark = fplTypeRemark
            self.category = category
            self.engine = engine
            self.dataConfidence = dataConfidence
            self.caveats = caveats
            self.profile = profile
            self.combinedLimits = combinedLimits
        }

        /// "Cessna 172S Skyhawk SP".
        public var displayName: String { "\(manufacturer) \(model)" }

        /// A new aircraft profile from this template with a fresh id. Station ids are kept
        /// (they only need to be unique within one profile) so `combinedLimits` stay valid.
        public func makeProfile(registration: String, homeBase: String? = nil,
                                colourAndMarkings: String = "") -> AircraftProfile {
            var p = profile
            p.id = UUID()
            p.registration = registration.uppercased()
            p.homeBase = homeBase
            p.colourAndMarkings = colourAndMarkings
            return p
        }

        /// A W&B calculator for this template (or for a profile made from it).
        public func weightBalanceCalculator(for aircraft: AircraftProfile? = nil) -> WeightBalanceCalculator {
            WeightBalanceCalculator(aircraft: aircraft ?? profile, combinedLimits: combinedLimits)
        }
    }

    /// Every template, in display order.
    public static let all: [Template] = [
        cessna152, cessna172S, cessna182T, piperPA28161Warrior, piperPA28181Archer, robinDR400140B, robinDR400180,
        diamondDA20C1, diamondDA40D, tecnamP2008JC, aquilaA211, cirrusSR20, cirrusSR22, ikarusC42, piperJ3Cub,
    ]

    /// The template with this id, if any.
    public static func template(id: String) -> Template? { all.first { $0.id == id } }

    /// Templates for an ICAO type designator (case-insensitive).
    public static func templates(icaoType: String) -> [Template] {
        let key = icaoType.trimmingCharacters(in: .whitespaces).uppercased()
        return all.filter { $0.icaoType == key }
    }

    /// Case- and accent-insensitive search in manufacturer, model, ICAO type and id.
    /// An empty query returns every template.
    public static func search(_ query: String) -> [Template] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        let words = q.split(whereSeparator: \.isWhitespace).map(String.init)
        return all.filter { t in
            let hay = "\(t.manufacturer) \(t.model) \(t.icaoType) \(t.id) \(t.fplTypeRemark ?? "")"
            return words.allSatisfy { hay.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    // MARK: - Builders (internal)

    /// Deterministic UUID for template `t`, item `i` (0 = profile, 1… = stations).
    static func uuid(_ t: UInt8, _ i: UInt8) -> UUID {
        UUID(uuid: (0x5C, 0xA1, 0x7E, 0x00, 0x00, t, 0x40, 0x00, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, i))
    }

    struct Speeds {
        var vso: Double, vr: Double, vx: Double, vy: Double, vne: Double, bestGlide: Double, glideRatio: Double
    }

    struct Book {
        var takeoffRoll: Double, takeoff50: Double, landingRoll: Double, landing50: Double
    }

    struct Phases {
        var cruiseTAS: Double, cruiseLph: Double
        var climbTAS: Double, climbFpm: Double, climbLph: Double
        var descentTAS: Double, descentFpm: Double, descentLph: Double
        var taxiL: Double
    }

    static func performance(_ phases: Phases, _ speeds: Speeds, _ book: Book, maxCrosswindKt: Double,
                            serviceCeilingFt: Double) -> AircraftPerformance {
        var p = AircraftPerformance()
        p.cruiseTASKt = phases.cruiseTAS
        p.cruiseFuelLph = phases.cruiseLph
        p.climbTASKt = phases.climbTAS
        p.climbRateFpm = phases.climbFpm
        p.climbFuelLph = phases.climbLph
        p.descentTASKt = phases.descentTAS
        p.descentRateFpm = phases.descentFpm
        p.descentFuelLph = phases.descentLph
        p.taxiFuelL = phases.taxiL
        p.bestGlideKIAS = speeds.bestGlide
        p.glideRatio = speeds.glideRatio
        p.vsoKIAS = speeds.vso
        p.vrKIAS = speeds.vr
        p.vxKIAS = speeds.vx
        p.vyKIAS = speeds.vy
        p.vneKIAS = speeds.vne
        p.maxCrosswindKt = maxCrosswindKt
        p.serviceCeilingFt = serviceCeilingFt
        p.takeoffGroundRollM = book.takeoffRoll
        p.takeoffDistance50ftM = book.takeoff50
        p.landingGroundRollM = book.landingRoll
        p.landingDistance50ftM = book.landing50
        return p
    }

    static func fuelSystem(_ type: FuelType, usableL: Double, unusableL: Double, densityKgPerL: Double? = nil) -> AircraftFuelSystem {
        var f = AircraftFuelSystem()
        f.type = type
        f.usableL = usableL
        f.unusableL = unusableL
        f.densityKgPerL = densityKgPerL
        return f
    }

    static func equipment(comNav: String, surveillance: String, emergencyRadios: String) -> AircraftEquipment {
        var e = AircraftEquipment()
        e.comNav = comNav
        e.surveillance = surveillance
        e.emergencyRadios = emergencyRadios
        return e
    }

    /// Station description used by the template builders: (name, kind, arm, maxMass, defaultMass, fuelCapacityL).
    struct StationSpec {
        var name: String
        var kind: LoadStation.Kind
        var arm: Double
        var maxMass: Double? = nil
        var defaultMass: Double = 0
        var fuelCapacityL: Double? = nil
    }

    static func seat(_ name: String, _ arm: Double, default mass: Double = 0) -> StationSpec {
        StationSpec(name: name, kind: .seat, arm: arm, defaultMass: mass)
    }
    static func baggage(_ name: String, _ arm: Double, max: Double?) -> StationSpec {
        StationSpec(name: name, kind: .baggage, arm: arm, maxMass: max)
    }
    static func tank(_ name: String, _ arm: Double, liters: Double) -> StationSpec {
        StationSpec(name: name, kind: .fuel, arm: arm, fuelCapacityL: liters)
    }

    static func stations(_ t: UInt8, _ specs: [StationSpec]) -> [LoadStation] {
        specs.enumerated().map { i, s in
            LoadStation(id: uuid(t, UInt8(truncatingIfNeeded: i + 1)), name: s.name, kind: s.kind, arm: s.arm,
                        maxMass: s.maxMass, defaultMass: s.defaultMass, fuelCapacityL: s.fuelCapacityL)
        }
    }

    static func envelope(_ name: String, _ points: [(Double, Double)]) -> CGEnvelope {
        CGEnvelope(name: name, points: points.map { EnvelopePoint(arm: $0.0, mass: $0.1) })
    }

    static func weightBalance(_ units: WeightBalanceUnits, emptyMass: Double, emptyArm: Double, maxRamp: Double? = nil,
                              mtom: Double, mlm: Double? = nil, mzfm: Double? = nil, stations: [LoadStation],
                              envelopes: [CGEnvelope]) -> WeightBalanceProfile {
        var w = WeightBalanceProfile()
        w.units = units
        w.emptyMass = emptyMass
        w.emptyArm = emptyArm
        w.maxRampMass = maxRamp
        w.maxTakeoffMass = mtom
        w.maxLandingMass = mlm
        w.maxZeroFuelMass = mzfm
        w.stations = stations
        w.envelopes = envelopes
        return w
    }

    /// Notes text: the disclaimer, then the caveats.
    static func notes(_ caveats: [String]) -> String {
        ([disclaimer] + caveats.map { "• \($0)" }).joined(separator: "\n")
    }

    /// Station id of the template's n-th station (1-based), for combined limits.
    static func stationID(_ t: UInt8, _ n: Int) -> UUID { uuid(t, UInt8(truncatingIfNeeded: n)) }

    static func make(index t: UInt8, id: String, manufacturer: String, model: String, icaoType: String,
                     fplTypeRemark: String? = nil, category: Template.Category, engine: String,
                     confidence: Template.DataConfidence, caveats: [String], wake: WakeTurbulenceCategory = .light,
                     performance: AircraftPerformance, fuel: AircraftFuelSystem, weightBalance: WeightBalanceProfile,
                     equipment: AircraftEquipment, combinedLimits: [WeightBalanceCombinedLimit] = []) -> Template {
        let profile = AircraftProfile(id: uuid(t, 0), registration: "TEMPLATE", icaoType: icaoType,
                                      model: "\(manufacturer) \(model)", wakeCategory: wake, performance: performance,
                                      fuel: fuel, weightBalance: weightBalance, equipment: equipment,
                                      notes: notes(caveats))
        return Template(id: id, manufacturer: manufacturer, model: model, icaoType: icaoType, fplTypeRemark: fplTypeRemark,
                        category: category, engine: engine, dataConfidence: confidence, caveats: caveats,
                        profile: profile, combinedLimits: combinedLimits)
    }
}
