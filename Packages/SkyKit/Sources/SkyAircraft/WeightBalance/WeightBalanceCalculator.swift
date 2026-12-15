import Foundation
import SkyCore

/// Weight & balance calculator for a SkyCore `WeightBalanceProfile`.
///
/// All arithmetic is done in the profile's own units (kg/m, kg/mm or lb/in). Fuel is
/// entered in litres and converted to the profile's mass unit with `fuelDensityKgPerL`.
///
/// Conditions computed:
/// * **Zero fuel** — empty aircraft + every non-fuel station.
/// * **Ramp** — zero fuel + fuel on board at engine start.
/// * **Take-off** — ramp − taxi fuel.
/// * **Landing** — take-off − trip fuel.
///
/// Checks: max ramp / take-off / landing / zero-fuel mass, per-station and combined
/// structural limits, tank and total fuel capacity, and every CG envelope of the profile
/// (point-in-polygon in the arm–mass plane, boundaries inclusive).
///
/// The result is only as good as the profile: the empty mass and arm MUST come from the
/// aircraft's current weighing report and the limits from its POH/AFM.
public struct WeightBalanceCalculator: Hashable, Sendable {
    /// Absolute tolerance used when comparing masses with limits (profile mass unit).
    static let massTolerance = 1e-6
    /// Absolute tolerance used when comparing fuel volumes with capacities (litres).
    static let fuelTolerance = 1e-6

    public var profile: WeightBalanceProfile
    /// Fuel density used to convert litres to mass, kg/L.
    public var fuelDensityKgPerL: Double
    /// Total usable fuel capacity of the aircraft (litres), checked in addition to the
    /// per-station capacities. nil = not checked.
    public var totalUsableFuelL: Double?
    /// Limits that apply to the sum of several stations.
    public var combinedLimits: [WeightBalanceCombinedLimit]

    public init(profile: WeightBalanceProfile, fuelDensityKgPerL: Double = FuelType.avgas100LL.defaultDensityKgPerL,
                totalUsableFuelL: Double? = nil, combinedLimits: [WeightBalanceCombinedLimit] = []) {
        self.profile = profile
        self.fuelDensityKgPerL = fuelDensityKgPerL
        self.totalUsableFuelL = totalUsableFuelL
        self.combinedLimits = combinedLimits
    }

    /// Calculator for an aircraft profile: uses its W&B profile, its fuel density and its
    /// usable fuel capacity.
    public init(aircraft: AircraftProfile, combinedLimits: [WeightBalanceCombinedLimit] = []) {
        let usable = aircraft.fuel.usableL
        self.init(profile: aircraft.weightBalance, fuelDensityKgPerL: aircraft.fuel.density,
                  totalUsableFuelL: usable.isFinite && usable > 0 ? usable : nil, combinedLimits: combinedLimits)
    }

    public var units: WeightBalanceUnits { profile.units }

    /// Mass (profile mass unit) of `liters` of fuel.
    public func fuelMass(liters: Double) -> Double {
        guard liters.isFinite, fuelDensityKgPerL.isFinite, fuelDensityKgPerL > 0 else { return 0 }
        return units.massUnit.fromKg(liters * fuelDensityKgPerL)
    }

    /// Volume (litres) of `mass` (profile mass unit) of fuel.
    public func fuelLiters(mass: Double) -> Double {
        guard mass.isFinite, fuelDensityKgPerL.isFinite, fuelDensityKgPerL > 0 else { return 0 }
        return units.massUnit.toKg(mass) / fuelDensityKgPerL
    }

    /// Useful load: MTOM − empty mass (profile mass unit).
    public var usefulLoad: Double { profile.maxTakeoffMass - profile.emptyMass }

    // MARK: - Calculation

    /// Computes the load sheet, the four conditions and every check.
    public func calculate(_ sheet: WeightBalanceLoadSheet) -> WeightBalanceReport {
        var findings: [WeightBalanceFinding] = []
        let massSym = units.massUnit.symbol
        let armSym = units.armSymbol
        func m(_ v: Double) -> String { "\(SkyAircraftSupport.fixed(v, 1)) \(massSym)" }
        func a(_ v: Double) -> String { "\(SkyAircraftSupport.fixed(v, units.skyAircraftArmDecimals)) \(armSym)" }
        func l(_ v: Double) -> String { "\(SkyAircraftSupport.fixed(v, 1)) L" }

        // Empty aircraft.
        var emptyMass = profile.emptyMass
        var emptyArm = profile.emptyArm
        if !(emptyMass.isFinite && emptyMass > 0 && emptyArm.isFinite) {
            findings.append(.init(severity: .limitExceeded, code: .invalidEmptyMass,
                                  message: "The empty mass or empty arm is missing or invalid — enter the values from the aircraft's weighing report."))
            emptyMass = SkyAircraftSupport.nonNegative(emptyMass)
            emptyArm = emptyArm.isFinite ? emptyArm : 0
        }
        var rows: [WeightBalanceRow] = [
            WeightBalanceRow(id: "empty", name: "Empty aircraft", kind: .emptyAircraft, mass: emptyMass, arm: emptyArm,
                             moment: emptyMass * emptyArm),
        ]

        // Unknown keys in the sheet.
        let fuelStations = profile.stations.filter { $0.kind == .fuel }
        let payloadStations = profile.stations.filter { $0.kind != .fuel }
        let payloadIDs = Set(payloadStations.map(\.id)), fuelIDs = Set(fuelStations.map(\.id))
        let unknownMasses = sheet.stationMasses.keys.filter { !payloadIDs.contains($0) }.count
        let unknownFuel = sheet.fuelLiters.keys.filter { !fuelIDs.contains($0) }.count
        if unknownMasses + unknownFuel > 0 {
            findings.append(.init(severity: .info, code: .unknownStationIgnored,
                                  message: "\(unknownMasses + unknownFuel) load entr\(unknownMasses + unknownFuel == 1 ? "y" : "ies") for stations that are not in this profile (or of the wrong kind) were ignored."))
        }

        // Stations at the ramp.
        var payloadMass = 0.0, payloadMoment = 0.0
        var rampFuel: [Double] = []      // litres, in fuelStations order
        var fuelArms: [Double] = []
        var stationMass: [UUID: Double] = [:]
        for station in profile.stations {
            var arm = station.arm
            if !arm.isFinite {
                arm = 0
                findings.append(.init(severity: .caution, code: .invalidInputIgnored,
                                      message: "\(station.name): the station arm is invalid and was taken as 0.",
                                      stationID: station.id, discriminator: "arm"))
            }
            let raw = station.kind == .fuel ? sheet.fuel(at: station.id) : sheet.mass(at: station.id)
            let value = SkyAircraftSupport.nonNegative(raw)
            if raw != 0 && value == 0 {
                findings.append(.init(severity: .caution, code: .invalidInputIgnored,
                                      message: "\(station.name): negative or invalid entry ignored (taken as 0).",
                                      stationID: station.id, discriminator: "value"))
            }
            let mass = station.kind == .fuel ? fuelMass(liters: value) : value
            stationMass[station.id] = mass
            var over = false
            if let limit = SkyAircraftSupport.finite(station.maxMass), mass > limit + Self.massTolerance {
                over = true
                findings.append(.init(severity: .limitExceeded, code: .stationOverMaxMass,
                                      message: "\(station.name): \(m(mass)) exceeds the station limit of \(m(limit)) by \(m(mass - limit)).",
                                      stationID: station.id))
            }
            if station.kind == .fuel {
                if let cap = SkyAircraftSupport.finite(station.fuelCapacityL), value > cap + Self.fuelTolerance {
                    over = true
                    findings.append(.init(severity: .limitExceeded, code: .fuelOverStationCapacity,
                                          message: "\(station.name): \(l(value)) is more than the usable capacity of \(l(cap)).",
                                          stationID: station.id))
                }
                rampFuel.append(value)
                fuelArms.append(arm)
            } else {
                payloadMass += mass
                payloadMoment += mass * arm
            }
            rows.append(WeightBalanceRow(id: station.id.uuidString, stationID: station.id, name: station.name,
                                         kind: Self.rowKind(station.kind), mass: mass, arm: arm, moment: mass * arm,
                                         fuelL: station.kind == .fuel ? value : nil, maxMass: station.maxMass,
                                         fuelCapacityL: station.fuelCapacityL, isOverLimit: over))
        }

        // Total fuel capacity.
        let totalRampFuel = rampFuel.reduce(0, +)
        if let total = SkyAircraftSupport.finite(totalUsableFuelL), totalRampFuel > total + Self.fuelTolerance {
            findings.append(.init(severity: .limitExceeded, code: .fuelOverTotalCapacity,
                                  message: "Fuel on board \(l(totalRampFuel)) is more than the aircraft's usable capacity of \(l(total))."))
        }

        // Combined limits.
        for limit in combinedLimits {
            let sum = limit.stationIDs.reduce(0.0) { $0 + (stationMass[$1] ?? 0) }
            if sum > limit.maxMass + Self.massTolerance {
                findings.append(.init(severity: .limitExceeded, code: .combinedLimitExceeded,
                                      message: "\(limit.name): \(m(sum)) exceeds the combined limit of \(m(limit.maxMass)).",
                                      discriminator: limit.name))
            }
        }

        // Fuel burn: taxi (ramp → take-off) then trip (take-off → landing).
        let fuelIDsOrdered = fuelStations.map(\.id)
        let taxi = SkyAircraftSupport.nonNegative(sheet.taxiFuelL)
        let trip = SkyAircraftSupport.nonNegative(sheet.tripFuelL)
        if sheet.taxiFuelL != taxi || sheet.tripFuelL != trip {
            findings.append(.init(severity: .caution, code: .invalidInputIgnored,
                                  message: "Negative or invalid taxi/trip fuel was taken as 0.", discriminator: "burn"))
        }
        if case .station(let id) = sheet.fuelBurnSource, !fuelIDs.contains(id), taxi + trip > 0 {
            findings.append(.init(severity: .info, code: .unknownStationIgnored,
                                  message: "The tank chosen for the fuel burn is not a fuel station of this profile — fuel is burnt proportionally instead.",
                                  discriminator: "burnSource"))
        }
        let afterTaxi = Self.burn(taxi, from: rampFuel, ids: fuelIDsOrdered, source: sheet.fuelBurnSource)
        let afterTrip = Self.burn(trip, from: afterTaxi.remaining, ids: fuelIDsOrdered, source: sheet.fuelBurnSource)
        let shortfall = afterTaxi.shortfall + afterTrip.shortfall
        if shortfall > Self.fuelTolerance {
            findings.append(.init(severity: .caution, code: .fuelBurnExceedsFuelOnBoard,
                                  message: "Planned taxi + trip fuel (\(l(taxi + trip))) is more than the fuel on board (\(l(totalRampFuel))). Landing condition computed with empty tanks."))
        }
        if afterTaxi.chosenTankShort || afterTrip.chosenTankShort {
            findings.append(.init(severity: .caution, code: .chosenTankInsufficient,
                                  message: "The selected tank does not hold enough fuel for the planned burn; the remainder was taken from the other tanks."))
        }

        func fuelState(_ liters: [Double]) -> (mass: Double, moment: Double, liters: Double) {
            var mass = 0.0, moment = 0.0
            for (i, v) in liters.enumerated() {
                let fm = fuelMass(liters: v)
                mass += fm
                moment += fm * (fuelArms.indices.contains(i) ? fuelArms[i] : 0)
            }
            return (mass, moment, liters.reduce(0, +))
        }
        let rampState = fuelState(rampFuel)
        let toState = fuelState(afterTaxi.remaining)
        let ldgState = fuelState(afterTrip.remaining)

        func burnRow(id: String, name: String, kind: WeightBalanceRow.Kind, from: (mass: Double, moment: Double, liters: Double),
                     to: (mass: Double, moment: Double, liters: Double)) -> WeightBalanceRow {
            let mass = to.mass - from.mass, moment = to.moment - from.moment
            return WeightBalanceRow(id: id, name: name, kind: kind, mass: mass,
                                    arm: abs(mass) > 1e-12 ? moment / mass : 0, moment: moment,
                                    fuelL: to.liters - from.liters)
        }
        let taxiRow = burnRow(id: "taxi", name: "Taxi fuel", kind: .taxiFuelBurn, from: rampState, to: toState)
        let tripRow = burnRow(id: "trip", name: "Trip fuel", kind: .tripFuelBurn, from: toState, to: ldgState)

        // Envelopes.
        var shapes: [WeightBalanceEnvelopeShape] = []
        var validEnvelopes: [CGEnvelope] = []
        for envelope in profile.envelopes {
            if let shape = WeightBalanceEnvelopeShape(envelope) {
                shapes.append(shape)
                validEnvelopes.append(envelope)
            } else {
                findings.append(.init(severity: .caution, code: .degenerateEnvelope,
                                      message: "CG envelope \"\(envelope.name)\" has fewer than three distinct points or no area and was not used.",
                                      discriminator: envelope.name))
            }
        }
        if profile.envelopes.isEmpty {
            findings.append(.init(severity: .caution, code: .noEnvelope,
                                  message: "No CG envelope is defined for this aircraft — the centre of gravity was not checked."))
        }

        let zfMass = emptyMass + payloadMass, zfMoment = emptyMass * emptyArm + payloadMoment
        func condition(_ kind: WeightBalanceCondition.Kind, fuel: (mass: Double, moment: Double, liters: Double),
                       limit: Double?) -> WeightBalanceCondition {
            let mass = zfMass + fuel.mass, moment = zfMoment + fuel.moment
            let arm = mass > 0 ? moment / mass : 0
            return WeightBalanceCondition(kind: kind, mass: mass, moment: moment, fuelL: fuel.liters, maxMass: limit,
                                          envelopeChecks: shapes.map { $0.check(arm: arm, mass: mass) })
        }
        let mtom = SkyAircraftSupport.finite(profile.maxTakeoffMass).flatMap { $0 > 0 ? $0 : nil }
        let zeroFuel = condition(.zeroFuel, fuel: (0, 0, 0), limit: SkyAircraftSupport.finite(profile.maxZeroFuelMass))
        let ramp = condition(.ramp, fuel: rampState, limit: SkyAircraftSupport.finite(profile.maxRampMass))
        let takeoff = condition(.takeoff, fuel: toState, limit: mtom)
        let landing = condition(.landing, fuel: ldgState, limit: SkyAircraftSupport.finite(profile.maxLandingMass) ?? mtom)

        // Mass limits.
        let massChecks: [(WeightBalanceCondition, WeightBalanceFinding.Code, String)] = [
            (ramp, .overMaxRampMass, "maximum ramp mass"),
            (takeoff, .overMaxTakeoffMass, "MTOM"),
            (landing, .overMaxLandingMass, "maximum landing mass"),
            (zeroFuel, .overMaxZeroFuelMass, "maximum zero-fuel mass"),
        ]
        for (c, code, label) in massChecks where !c.isMassWithinLimit {
            let limit = c.maxMass ?? 0
            findings.append(.init(severity: .limitExceeded, code: code,
                                  message: "\(c.kind.title) mass \(m(c.mass)) exceeds the \(label) of \(m(limit)) by \(m(c.mass - limit)).",
                                  condition: c.kind))
        }

        // Envelope checks.
        if !shapes.isEmpty {
            for c in [takeoff, landing, zeroFuel] where c.isWithinEnvelope == false {
                let detail = Self.envelopeExcursion(c.envelopeChecks.first, arm: a, mass: m)
                if c.kind == .zeroFuel {
                    findings.append(.init(severity: .caution, code: .zeroFuelOutsideEnvelope,
                                          message: "Zero-fuel CG \(a(c.arm)) at \(m(c.mass)) is outside the CG envelope\(detail): the CG would leave the limits as fuel is used. Check whether your POH requires the zero-fuel condition to be within limits.",
                                          condition: c.kind))
                } else {
                    findings.append(.init(severity: .limitExceeded, code: .outsideEnvelope,
                                          message: "\(c.kind.title) CG \(a(c.arm)) at \(m(c.mass)) is outside the CG envelope\(detail).",
                                          condition: c.kind))
                }
            }
            if shapes.count > 1, takeoff.isWithinEnvelope == true {
                let outside = takeoff.envelopeChecks.filter { !$0.isInside }.map(\.envelopeName)
                if !outside.isEmpty {
                    findings.append(.init(severity: .info, code: .outsideSomeEnvelopes,
                                          message: "Take-off condition is within \(takeoff.containingEnvelopes.joined(separator: ", ")) but outside \(outside.joined(separator: ", ")) — operate within the limitations of the category you are in.",
                                          condition: .takeoff))
                }
            }
            let below = [takeoff, landing, zeroFuel].filter { $0.envelopeChecks.contains(where: \.isBelowChart) }
            if !below.isEmpty {
                findings.append(.init(severity: .info, code: .belowEnvelopeChart,
                                      message: "\(below.map(\.kind.title).joined(separator: ", ")) mass is below the lowest point of the CG envelope; the CG was checked against the limits at the envelope's lowest mass."))
            }
        }

        // Most severe first, stable within a severity.
        let sorted = findings.enumerated().sorted { lhs, rhs in
            lhs.element.severity != rhs.element.severity ? lhs.element.severity > rhs.element.severity : lhs.offset < rhs.offset
        }.map(\.element)

        return WeightBalanceReport(units: units, rows: rows, taxiFuelBurn: taxiRow, tripFuelBurn: tripRow,
                                   zeroFuel: zeroFuel, ramp: ramp, takeoff: takeoff, landing: landing,
                                   envelopes: validEnvelopes, findings: sorted)
    }

    // MARK: - Helpers

    static func rowKind(_ kind: LoadStation.Kind) -> WeightBalanceRow.Kind {
        switch kind {
        case .seat: .seat
        case .baggage: .baggage
        case .fuel: .fuel
        case .other: .other
        }
    }

    /// " (aft of the Normal limit by 0.5 in)" style detail from the first envelope check.
    static func envelopeExcursion(_ check: WeightBalanceEnvelopeCheck?, arm: (Double) -> String,
                                  mass: (Double) -> String) -> String {
        guard let c = check else { return "" }
        if let f = c.forwardMargin, f < 0 { return " (forward of the \(c.envelopeName) limit by \(arm(-f)))" }
        if let af = c.aftMargin, af < 0 { return " (aft of the \(c.envelopeName) limit by \(arm(-af)))" }
        if c.forwardMargin == nil { return " (above the \(c.envelopeName) envelope)" }
        if let mm = c.massMargin, mm < 0 { return " (above the \(c.envelopeName) envelope by \(mass(-mm)))" }
        return ""
    }

    /// Removes `amount` litres from the tanks according to `source`.
    static func burn(_ amount: Double, from fuel: [Double], ids: [UUID], source: WeightBalanceFuelBurnSource)
        -> (remaining: [Double], shortfall: Double, chosenTankShort: Bool) {
        guard amount > 0 else { return (fuel, 0, false) }
        var tanks = fuel
        let total = tanks.reduce(0, +)
        if amount >= total - fuelTolerance {
            return (tanks.map { _ in 0 }, max(0, amount - total), false)
        }
        var rest = amount
        var chosenShort = false
        if case .station(let id) = source, let idx = ids.firstIndex(of: id), tanks.indices.contains(idx) {
            let take = min(rest, tanks[idx])
            tanks[idx] -= take
            rest -= take
            chosenShort = rest > fuelTolerance
        }
        if rest > 0 {
            let available = tanks.reduce(0, +)
            if available > 0 {
                let factor = max(0, (available - rest) / available)
                tanks = tanks.map { $0 * factor }
            }
        }
        return (tanks, 0, chosenShort)
    }
}
