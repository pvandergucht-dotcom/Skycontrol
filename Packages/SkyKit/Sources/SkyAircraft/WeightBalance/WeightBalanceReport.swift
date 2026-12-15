import Foundation
import SkyCore

/// One line of the load sheet: a station (or the empty aircraft, or a fuel burn) with
/// its mass, arm and moment in the profile's units.
public struct WeightBalanceRow: Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case emptyAircraft, seat, baggage, fuel, other, taxiFuelBurn, tripFuelBurn
    }

    /// "empty", "taxi", "trip" or the station UUID string.
    public var id: String
    public var stationID: UUID?
    public var name: String
    public var kind: Kind
    /// Mass in the profile mass unit (negative for fuel burn rows).
    public var mass: Double
    /// Lever arm in the profile arm unit (for burn rows: the arm of the burnt fuel's centroid).
    public var arm: Double
    /// mass × arm.
    public var moment: Double
    /// Litres, for fuel stations and burn rows (negative for burns).
    public var fuelL: Double?
    /// Structural limit of the station, if any.
    public var maxMass: Double?
    /// Fuel capacity of the station (litres), if any.
    public var fuelCapacityL: Double?
    /// True when the station's mass or fuel limit is exceeded.
    public var isOverLimit: Bool

    public init(id: String, stationID: UUID? = nil, name: String, kind: Kind, mass: Double, arm: Double,
                moment: Double, fuelL: Double? = nil, maxMass: Double? = nil, fuelCapacityL: Double? = nil,
                isOverLimit: Bool = false) {
        self.id = id
        self.stationID = stationID
        self.name = name
        self.kind = kind
        self.mass = mass
        self.arm = arm
        self.moment = moment
        self.fuelL = fuelL
        self.maxMass = maxMass
        self.fuelCapacityL = fuelCapacityL
        self.isOverLimit = isOverLimit
    }
}

/// Result of testing one condition (point in the arm–mass plane) against one CG envelope.
public struct WeightBalanceEnvelopeCheck: Hashable, Sendable, Identifiable {
    public var id: String { envelopeName }
    public var envelopeName: String
    /// Inside or on the boundary (limits are inclusive).
    public var isInside: Bool
    /// CG distance from the forward limit at this mass, in arm units. Negative = forward of the limit.
    /// nil when the mass is above the envelope.
    public var forwardMargin: Double?
    /// CG distance from the aft limit at this mass, in arm units. Negative = aft of the limit.
    public var aftMargin: Double?
    /// Mass that could still be added at this CG before reaching the top of the envelope
    /// (negative when above it). nil when the CG is outside the envelope's arm range.
    public var massMargin: Double?
    /// Signed distance to the closest edge, in a plane where both axes are scaled to the
    /// envelope's own width and height: 0.05 means "5 % of the envelope size inside";
    /// negative values are outside. Unit-free, so comparable between kg/m and lb/in profiles.
    public var normalizedEdgeDistance: Double
    /// True when the condition's mass is below the lowest point of the envelope polygon.
    /// The check is then made at the envelope's lowest mass (vertical limits extended
    /// downward, as is conventional for POH charts).
    public var isBelowChart: Bool

    public init(envelopeName: String, isInside: Bool, forwardMargin: Double?, aftMargin: Double?, massMargin: Double?,
                normalizedEdgeDistance: Double, isBelowChart: Bool) {
        self.envelopeName = envelopeName
        self.isInside = isInside
        self.forwardMargin = forwardMargin
        self.aftMargin = aftMargin
        self.massMargin = massMargin
        self.normalizedEdgeDistance = normalizedEdgeDistance
        self.isBelowChart = isBelowChart
    }
}

/// Mass, moment and CG of the aeroplane at one moment of the flight.
public struct WeightBalanceCondition: Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case zeroFuel, ramp, takeoff, landing

        public var title: String {
            switch self {
            case .zeroFuel: "Zero fuel"
            case .ramp: "Ramp"
            case .takeoff: "Take-off"
            case .landing: "Landing"
            }
        }
    }

    public var id: Kind { kind }
    public var kind: Kind
    /// Total mass in the profile mass unit.
    public var mass: Double
    public var moment: Double
    /// Centre of gravity (moment / mass) in the profile arm unit; 0 when the mass is 0.
    public var arm: Double
    /// Fuel on board at this moment, litres.
    public var fuelL: Double
    /// The applicable mass limit (max ramp / MTOM / max landing / MZFM), if published.
    public var maxMass: Double?
    /// One entry per valid envelope of the profile.
    public var envelopeChecks: [WeightBalanceEnvelopeCheck]

    public init(kind: Kind, mass: Double, moment: Double, fuelL: Double, maxMass: Double?,
                envelopeChecks: [WeightBalanceEnvelopeCheck]) {
        self.kind = kind
        self.mass = mass
        self.moment = moment
        self.arm = mass > 0 ? moment / mass : 0
        self.fuelL = fuelL
        self.maxMass = maxMass
        self.envelopeChecks = envelopeChecks
    }

    /// Names of the envelopes ("Normal", "Utility", …) that contain this condition.
    public var containingEnvelopes: [String] { envelopeChecks.filter(\.isInside).map(\.envelopeName) }

    /// Remaining mass to the limit (negative when exceeded); nil when no limit is published.
    public var massMarginToLimit: Double? { maxMass.map { $0 - mass } }

    /// True when no mass limit applies or the mass is at or below it.
    public var isMassWithinLimit: Bool {
        guard let limit = maxMass else { return true }
        return mass <= limit + WeightBalanceCalculator.massTolerance
    }

    /// True when inside at least one envelope; nil when the profile has no usable envelope.
    public var isWithinEnvelope: Bool? {
        envelopeChecks.isEmpty ? nil : envelopeChecks.contains(where: \.isInside)
    }

    /// Mass within limits and — except for the ramp condition, which is a ground
    /// condition and is only checked against the max ramp mass — inside an envelope
    /// (or no envelope defined).
    public var isWithinLimits: Bool {
        guard isMassWithinLimit else { return false }
        if kind == .ramp { return true }
        return isWithinEnvelope ?? true
    }
}

/// A point of the CG-travel line, for charting in the arm–mass plane.
public struct WeightBalanceChartPoint: Hashable, Sendable, Identifiable {
    public var id: WeightBalanceCondition.Kind { kind }
    public var kind: WeightBalanceCondition.Kind
    public var arm: Double
    public var mass: Double
    public init(kind: WeightBalanceCondition.Kind, arm: Double, mass: Double) {
        self.kind = kind
        self.arm = arm
        self.mass = mass
    }
    public var label: String { kind.title }
}

/// A human-readable result of the W&B check.
public struct WeightBalanceFinding: Hashable, Sendable, Identifiable {
    public enum Severity: Int, Codable, CaseIterable, Comparable, Sendable {
        /// Informational, no action required.
        case info = 0
        /// Not a W&B limit, but should be looked at (e.g. planned burn exceeds fuel on board).
        case caution = 1
        /// A limit is exceeded — the aeroplane must not fly in this configuration.
        case limitExceeded = 2

        public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public enum Code: String, Codable, CaseIterable, Sendable {
        case overMaxRampMass, overMaxTakeoffMass, overMaxLandingMass, overMaxZeroFuelMass
        case outsideEnvelope, zeroFuelOutsideEnvelope, outsideSomeEnvelopes
        case stationOverMaxMass, combinedLimitExceeded, fuelOverStationCapacity, fuelOverTotalCapacity
        case fuelBurnExceedsFuelOnBoard, chosenTankInsufficient
        case invalidInputIgnored, unknownStationIgnored, noEnvelope, degenerateEnvelope, belowEnvelopeChart
        case invalidEmptyMass
    }

    public var id: String
    public var severity: Severity
    public var code: Code
    public var message: String
    public var condition: WeightBalanceCondition.Kind?
    public var stationID: UUID?

    public init(severity: Severity, code: Code, message: String, condition: WeightBalanceCondition.Kind? = nil,
                stationID: UUID? = nil, discriminator: String = "") {
        self.severity = severity
        self.code = code
        self.message = message
        self.condition = condition
        self.stationID = stationID
        self.id = [code.rawValue, condition?.rawValue ?? "", stationID?.uuidString ?? "", discriminator]
            .joined(separator: "|")
    }
}

/// The full weight & balance result for one load sheet.
public struct WeightBalanceReport: Hashable, Sendable {
    public var units: WeightBalanceUnits
    /// Empty aircraft first, then every station of the profile in order (ramp loading).
    public var rows: [WeightBalanceRow]
    /// Taxi fuel burn (negative mass), between ramp and take-off.
    public var taxiFuelBurn: WeightBalanceRow
    /// Trip fuel burn (negative mass), between take-off and landing.
    public var tripFuelBurn: WeightBalanceRow
    public var zeroFuel: WeightBalanceCondition
    public var ramp: WeightBalanceCondition
    public var takeoff: WeightBalanceCondition
    public var landing: WeightBalanceCondition
    /// The envelopes used (valid ones only), for charting.
    public var envelopes: [CGEnvelope]
    /// Most severe first.
    public var findings: [WeightBalanceFinding]

    public init(units: WeightBalanceUnits, rows: [WeightBalanceRow], taxiFuelBurn: WeightBalanceRow,
                tripFuelBurn: WeightBalanceRow, zeroFuel: WeightBalanceCondition, ramp: WeightBalanceCondition,
                takeoff: WeightBalanceCondition, landing: WeightBalanceCondition, envelopes: [CGEnvelope],
                findings: [WeightBalanceFinding]) {
        self.units = units
        self.rows = rows
        self.taxiFuelBurn = taxiFuelBurn
        self.tripFuelBurn = tripFuelBurn
        self.zeroFuel = zeroFuel
        self.ramp = ramp
        self.takeoff = takeoff
        self.landing = landing
        self.envelopes = envelopes
        self.findings = findings
    }

    /// Ramp, take-off, landing, zero fuel — the order of a classic load sheet.
    public var conditions: [WeightBalanceCondition] { [ramp, takeoff, landing, zeroFuel] }

    public func condition(_ kind: WeightBalanceCondition.Kind) -> WeightBalanceCondition {
        switch kind {
        case .zeroFuel: zeroFuel
        case .ramp: ramp
        case .takeoff: takeoff
        case .landing: landing
        }
    }

    /// CG travel line for the chart: zero fuel → landing → take-off. With fuel burnt
    /// proportionally the CG moves in a straight line in the moment–mass plane.
    public var cgTravel: [WeightBalanceChartPoint] {
        [zeroFuel, landing, takeoff].map { WeightBalanceChartPoint(kind: $0.kind, arm: $0.arm, mass: $0.mass) }
    }

    /// True when no finding of severity `.limitExceeded` exists.
    public var isWithinLimits: Bool { !findings.contains { $0.severity == .limitExceeded } }

    /// The most severe finding level, or nil when there is nothing to report.
    public var worstSeverity: WeightBalanceFinding.Severity? { findings.map(\.severity).max() }

    /// Findings at or above `severity`.
    public func findings(atLeast severity: WeightBalanceFinding.Severity) -> [WeightBalanceFinding] {
        findings.filter { $0.severity >= severity }
    }

    /// Mass unit symbol ("kg" / "lb").
    public var massSymbol: String { units.massUnit.symbol }
    /// Arm unit symbol ("m" / "mm" / "in").
    public var armSymbol: String { units.armSymbol }
    /// Moment unit symbol ("kg·m" / "kg·mm" / "lb·in").
    public var momentSymbol: String { "\(units.massUnit.symbol)·\(units.armSymbol)" }

    /// "1 044.5 kg" style text in the profile's mass unit (one decimal).
    public func massText(_ mass: Double) -> String { "\(SkyAircraftSupport.fixed(mass, 1)) \(massSymbol)" }
    /// Arm with unit-appropriate decimals ("1.024 m", "1024 mm", "40.3 in").
    public func armText(_ arm: Double) -> String { "\(SkyAircraftSupport.fixed(arm, units.skyAircraftArmDecimals)) \(armSymbol)" }
    /// Moment with unit-appropriate decimals.
    public func momentText(_ moment: Double) -> String {
        "\(SkyAircraftSupport.fixed(moment, units.skyAircraftMomentDecimals)) \(momentSymbol)"
    }

    /// Arm range (with 5 % padding) covering every envelope and condition — for chart axes.
    public var chartArmRange: ClosedRange<Double> { Self.paddedRange(chartValues(\.arm, \.arm)) }
    /// Mass range (with 5 % padding) covering every envelope and condition — for chart axes.
    public var chartMassRange: ClosedRange<Double> { Self.paddedRange(chartValues(\.mass, \.mass)) }

    private func chartValues(_ env: KeyPath<EnvelopePoint, Double>, _ cond: KeyPath<WeightBalanceCondition, Double>) -> [Double] {
        envelopes.flatMap { $0.points.map { $0[keyPath: env] } } + conditions.map { $0[keyPath: cond] }
    }

    private static func paddedRange(_ values: [Double]) -> ClosedRange<Double> {
        let finite = values.filter(\.isFinite)
        guard let lo = finite.min(), let hi = finite.max() else { return 0...1 }
        let span = hi - lo
        let pad = span > 0 ? span * 0.05 : max(1, abs(lo) * 0.05)
        return (lo - pad)...(hi + pad)
    }
}
