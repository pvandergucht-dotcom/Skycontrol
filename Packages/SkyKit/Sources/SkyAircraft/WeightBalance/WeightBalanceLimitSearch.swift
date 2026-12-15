import Foundation
import SkyCore

/// The answer of a "how much more can I load?" helper.
public struct WeightBalanceMaximum: Hashable, Sendable {
    /// What stops us from loading more.
    public enum LimitingFactor: Hashable, Sendable {
        /// Tank or aircraft usable fuel capacity.
        case fuelCapacity
        /// The station's own structural limit.
        case stationLimit
        /// A combined limit such as "baggage A + B".
        case combinedLimit
        /// A mass limit (max ramp / MTOM / max landing / MZFM) of the given condition.
        case massLimit(WeightBalanceCondition.Kind)
        /// The CG would leave the envelope in the given condition.
        case envelope(WeightBalanceCondition.Kind)
        /// Nothing found within the searched range (no published limit on this quantity).
        case searchRange

        public var title: String {
            switch self {
            case .fuelCapacity: "fuel capacity"
            case .stationLimit: "station limit"
            case .combinedLimit: "combined station limit"
            case .massLimit(let k):
                switch k {
                case .ramp: "maximum ramp mass"
                case .takeoff: "maximum take-off mass"
                case .landing: "maximum landing mass"
                case .zeroFuel: "maximum zero-fuel mass"
                }
            case .envelope(let k): "\(k.title.lowercased()) CG envelope"
            case .searchRange: "no limit within range"
            }
        }
    }

    public enum Quantity: String, Codable, Sendable {
        /// Value is litres of fuel.
        case fuelLiters
        /// Value is a mass in the profile mass unit.
        case stationMass
    }

    public var quantity: Quantity
    /// The largest legal value, rounded DOWN to 0.1 (litres or mass unit).
    public var value: Double
    /// The value currently in the load sheet.
    public var currentValue: Double
    public var limitingFactor: LimitingFactor
    /// The finding that appears just above `value`, if any.
    public var limitingMessage: String?
    /// Whether the current load sheet is within every W&B limit.
    public var isCurrentLoadLegal: Bool
    /// Unit symbol of `value` ("L", "kg", "lb").
    public var unitSymbol: String

    public init(quantity: Quantity, value: Double, currentValue: Double, limitingFactor: LimitingFactor,
                limitingMessage: String?, isCurrentLoadLegal: Bool, unitSymbol: String) {
        self.quantity = quantity
        self.value = value
        self.currentValue = currentValue
        self.limitingFactor = limitingFactor
        self.limitingMessage = limitingMessage
        self.isCurrentLoadLegal = isCurrentLoadLegal
        self.unitSymbol = unitSymbol
    }

    /// value − current value (negative: you must offload).
    public var additional: Double { value - currentValue }

    /// "Max 142.3 L (limited by maximum take-off mass)".
    public var summary: String {
        "Max \(SkyAircraftSupport.fixed(value, 1)) \(unitSymbol) (limited by \(limitingFactor.title))"
    }
}

extension WeightBalanceCalculator {
    /// The most fuel (litres at the ramp) that keeps every W&B limit satisfied in every
    /// condition, with the rest of the sheet (payload, taxi and trip fuel) unchanged.
    ///
    /// * `.proportionalToCapacity`: all tanks are filled together in proportion to their capacity.
    /// * `.station(id)`: only that tank varies; the value returned is that tank's fuel.
    ///
    /// Returns nil when the profile has no fuel station, or when no fuel quantity is legal
    /// (e.g. the payload alone already exceeds a limit).
    ///
    /// The search samples the range at 400 points and refines the boundary by bisection,
    /// so it also handles loadings where some fuel is needed to bring the CG within limits.
    public func maximumFuel(for sheet: WeightBalanceLoadSheet,
                            fill: WeightBalanceFuelFill = .proportionalToCapacity) -> WeightBalanceMaximum? {
        let fuelStations = profile.stations.filter { $0.kind == .fuel }
        guard !fuelStations.isEmpty else { return nil }
        let massBound = fuelLiters(mass: max(0, (profile.maxRampMass ?? profile.maxTakeoffMass) - profile.emptyMass))

        switch fill {
        case .proportionalToCapacity:
            let caps = fuelStations.map { SkyAircraftSupport.finite($0.fuelCapacityL).map { max(0, $0) } }
            let known = caps.compactMap { $0 }
            let weights: [Double]
            var upper: Double
            var ceiling = WeightBalanceMaximum.LimitingFactor.fuelCapacity
            if known.count == caps.count, known.reduce(0, +) > 0 {
                let total = known.reduce(0, +)
                weights = known.map { $0 / total }
                upper = total
                if let t = SkyAircraftSupport.finite(totalUsableFuelL), t > 0 { upper = min(upper, t) }
            } else {
                weights = fuelStations.map { _ in 1 / Double(fuelStations.count) }
                if let t = SkyAircraftSupport.finite(totalUsableFuelL), t > 0 {
                    upper = t
                } else {
                    upper = massBound
                    ceiling = .searchRange
                }
            }
            let current = fuelStations.reduce(0.0) { $0 + SkyAircraftSupport.nonNegative(sheet.fuel(at: $1.id)) }
            return search(sheet: sheet, quantity: .fuelLiters, current: current, upper: upper,
                          ceilingFactor: ceiling, symbol: "L") { s, v in
                for (i, st) in fuelStations.enumerated() { s.setFuel(v * weights[i], at: st.id) }
            }
        case .station(let id):
            guard let station = fuelStations.first(where: { $0.id == id }) else { return nil }
            let others = fuelStations.filter { $0.id != id }
                .reduce(0.0) { $0 + SkyAircraftSupport.nonNegative(sheet.fuel(at: $1.id)) }
            var upper = SkyAircraftSupport.finite(station.fuelCapacityL).map { max(0, $0) } ?? .infinity
            if let t = SkyAircraftSupport.finite(totalUsableFuelL), t > 0 { upper = min(upper, max(0, t - others)) }
            var ceiling = WeightBalanceMaximum.LimitingFactor.fuelCapacity
            if !upper.isFinite {
                upper = massBound
                ceiling = .searchRange
            }
            return search(sheet: sheet, quantity: .fuelLiters, current: SkyAircraftSupport.nonNegative(sheet.fuel(at: id)),
                          upper: upper, ceilingFactor: ceiling, symbol: "L") { s, v in s.setFuel(v, at: id) }
        }
    }

    /// The largest mass that can be put on a non-fuel station (seat, baggage, other) with
    /// everything else unchanged. Returns nil for unknown or fuel stations, or when no
    /// value is legal.
    public func maximumMass(at stationID: UUID, for sheet: WeightBalanceLoadSheet) -> WeightBalanceMaximum? {
        guard let station = profile.stations.first(where: { $0.id == stationID }), station.kind != .fuel else { return nil }
        let structural = SkyAircraftSupport.finite(station.maxMass).map { max(0, $0) }
        let upper = structural ?? max(0, (profile.maxRampMass ?? profile.maxTakeoffMass) - profile.emptyMass)
        return search(sheet: sheet, quantity: .stationMass, current: SkyAircraftSupport.nonNegative(sheet.mass(at: stationID)),
                      upper: upper, ceilingFactor: structural != nil ? .stationLimit : .searchRange,
                      symbol: units.massUnit.symbol) { s, v in s.setMass(v, at: stationID) }
    }

    /// Maximum baggage for `stationID`, or for the first baggage station of the profile
    /// when nil. See `maximumMass(at:for:)`.
    public func maximumBaggage(for sheet: WeightBalanceLoadSheet, stationID: UUID? = nil) -> WeightBalanceMaximum? {
        guard let id = stationID ?? profile.stations.first(where: { $0.kind == .baggage })?.id else { return nil }
        return maximumMass(at: id, for: sheet)
    }

    // MARK: - Search

    private func search(sheet: WeightBalanceLoadSheet, quantity: WeightBalanceMaximum.Quantity, current: Double,
                        upper: Double, ceilingFactor: WeightBalanceMaximum.LimitingFactor, symbol: String,
                        apply: (inout WeightBalanceLoadSheet, Double) -> Void) -> WeightBalanceMaximum? {
        func report(_ v: Double) -> WeightBalanceReport {
            var s = sheet
            apply(&s, v)
            return calculate(s)
        }
        let currentLegal = calculate(sheet).isWithinLimits
        guard let raw = Self.searchMaximum(upper: upper, isLegal: { report($0).isWithinLimits }) else { return nil }
        // Round down to 0.1 so the displayed value is itself legal.
        let value = max(0, (raw * 10 + 1e-9).rounded(.down) / 10)
        var factor = ceilingFactor
        var message: String?
        if raw < upper - 1e-9 {
            let probe = min(upper, raw + max(0.05, upper / 4000))
            if let finding = report(probe).findings.first(where: { $0.severity == .limitExceeded }) {
                factor = Self.limitingFactor(for: finding)
                message = finding.message
            }
        }
        return WeightBalanceMaximum(quantity: quantity, value: value, currentValue: current, limitingFactor: factor,
                                    limitingMessage: message, isCurrentLoadLegal: currentLegal, unitSymbol: symbol)
    }

    /// Largest legal value in [0, upper]: legal at `upper` → `upper`; otherwise the
    /// largest legal sample of 400 is refined by bisection. nil when nothing is legal.
    static func searchMaximum(upper: Double, steps: Int = 400, isLegal: (Double) -> Bool) -> Double? {
        guard upper.isFinite, upper > 0 else { return isLegal(0) ? 0 : nil }
        if isLegal(upper) { return upper }
        var found: Int?
        var i = steps - 1
        while i >= 0 {
            if isLegal(upper * Double(i) / Double(steps)) { found = i; break }
            i -= 1
        }
        guard let k = found else { return nil }
        var lo = upper * Double(k) / Double(steps), hi = upper * Double(k + 1) / Double(steps)
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if isLegal(mid) { lo = mid } else { hi = mid }
        }
        return lo
    }

    static func limitingFactor(for finding: WeightBalanceFinding) -> WeightBalanceMaximum.LimitingFactor {
        switch finding.code {
        case .overMaxRampMass: .massLimit(.ramp)
        case .overMaxTakeoffMass: .massLimit(.takeoff)
        case .overMaxLandingMass: .massLimit(.landing)
        case .overMaxZeroFuelMass: .massLimit(.zeroFuel)
        case .outsideEnvelope: .envelope(finding.condition ?? .takeoff)
        case .stationOverMaxMass: .stationLimit
        case .combinedLimitExceeded: .combinedLimit
        case .fuelOverStationCapacity, .fuelOverTotalCapacity: .fuelCapacity
        default: .searchRange
        }
    }
}

// MARK: - Unit conversion of whole profiles

extension WeightBalanceCalculator {
    /// Multiplier that converts an arm from `from` units to `to` units (m ↔ mm ↔ in).
    public static func armConversionFactor(from: WeightBalanceUnits, to: WeightBalanceUnits) -> Double {
        from.skyAircraftArmUnitInMeters / to.skyAircraftArmUnitInMeters
    }

    /// Multiplier that converts a mass from `from` units to `to` units (kg ↔ lb).
    public static func massConversionFactor(from: WeightBalanceUnits, to: WeightBalanceUnits) -> Double {
        to.massUnit.fromKg(from.massUnit.toKg(1))
    }

    /// The same profile expressed in other units (e.g. a lb/in Cessna profile in kg/m).
    /// Every mass, arm and envelope point is converted; station ids and fuel capacities
    /// (litres) are kept, so load sheets stay valid (but their masses must be re-entered
    /// in the new unit).
    public static func convert(_ profile: WeightBalanceProfile, to units: WeightBalanceUnits) -> WeightBalanceProfile {
        guard profile.units != units else { return profile }
        let mf = massConversionFactor(from: profile.units, to: units)
        let af = armConversionFactor(from: profile.units, to: units)
        var p = profile
        p.units = units
        p.emptyMass *= mf
        p.emptyArm *= af
        p.maxRampMass = p.maxRampMass.map { $0 * mf }
        p.maxTakeoffMass *= mf
        p.maxLandingMass = p.maxLandingMass.map { $0 * mf }
        p.maxZeroFuelMass = p.maxZeroFuelMass.map { $0 * mf }
        p.stations = p.stations.map { s in
            var t = s
            t.arm *= af
            t.maxMass = t.maxMass.map { $0 * mf }
            t.defaultMass *= mf
            return t
        }
        p.envelopes = p.envelopes.map { e in
            CGEnvelope(name: e.name, points: e.points.map { EnvelopePoint(arm: $0.arm * af, mass: $0.mass * mf) })
        }
        return p
    }

    /// Combined limits converted between mass units.
    public static func convert(_ limits: [WeightBalanceCombinedLimit], from: WeightBalanceUnits,
                               to: WeightBalanceUnits) -> [WeightBalanceCombinedLimit] {
        let mf = massConversionFactor(from: from, to: to)
        return limits.map { WeightBalanceCombinedLimit(name: $0.name, stationIDs: $0.stationIDs, maxMass: $0.maxMass * mf) }
    }

    /// This calculator with its profile and combined limits converted to `units`.
    public func converted(to units: WeightBalanceUnits) -> WeightBalanceCalculator {
        WeightBalanceCalculator(profile: Self.convert(profile, to: units), fuelDensityKgPerL: fuelDensityKgPerL,
                                totalUsableFuelL: totalUsableFuelL,
                                combinedLimits: Self.convert(combinedLimits, from: profile.units, to: units))
    }
}
