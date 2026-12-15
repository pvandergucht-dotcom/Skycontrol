import Foundation
import SkyCore

/// Everything needed to factor book take-off or landing distances.
///
/// Book distances are the POH figures for MTOM, ISA, sea level, dry paved, level, no
/// wind (SkyCore `AircraftPerformance`). If your POH has charts or tables for the actual
/// conditions, use THEM — POH data and its own corrections take precedence over these
/// generic factors; in that case enter the POH result as the book distance and leave the
/// conditions neutral (or disable the factors that the POH already includes).
public struct RunwayPerformanceInput: Codable, Hashable, Sendable {
    public var operation: RunwayPerformanceOperation
    /// Book ground roll, metres.
    public var bookGroundRollM: Double
    /// Book distance to 50 ft (take-off) or from 50 ft (landing), metres.
    public var bookDistance50ftM: Double
    /// Mass at which the book figures apply (normally MTOM), any unit — same unit as `actualMass`.
    public var bookMass: Double
    /// Actual take-off or landing mass, same unit as `bookMass`.
    public var actualMass: Double
    /// Maximum permitted mass for this operation (MTOM / MLM), same unit, for a warning only.
    public var maximumMass: Double?
    /// Aerodrome (or runway threshold) elevation, ft.
    public var elevationFt: Double
    /// QNH, hPa.
    public var qnhHPa: Double
    /// Pressure altitude if known directly (overrides elevation + QNH), ft.
    public var pressureAltitudeOverrideFt: Double?
    /// Outside air temperature, °C.
    public var oatC: Double
    public var temperatureReference: RunwayPerformanceTemperatureReference
    /// Reported wind, TRUE direction (METAR).
    public var wind: Wind
    /// True heading of the runway direction in use; nil = unknown (wind not applied).
    public var runwayHeadingTrue: Double?
    /// True when the heading was derived from the runway designator (±5° uncertainty).
    public var runwayHeadingIsApproximate: Bool
    /// Runway slope in the direction of the operation, percent: positive = uphill.
    public var slopePercent: Double
    public var surface: RunwayPerformanceSurface
    /// Factor for `.softGroundOrSnow` (SSL 7: "1.25 or more"); values below 1.25 are raised to 1.25.
    public var softSurfaceFactor: Double
    /// Lift-off speed (take-off) or landing speed (landing), KIAS — the tailwind factor
    /// is defined relative to 10 % of this speed.
    public var referenceSpeedKt: Double
    public var headwindCredit: RunwayPerformanceHeadwindCredit
    /// Apply the recommended safety factor (×1.33 take-off, ×1.43 landing). Leave on unless
    /// the POH figures are already factored.
    public var applySafetyFactor: Bool
    public var scaling: RunwayPerformanceFactorScaling
    /// nil = SSL 7 table for the operation.
    public var factorTable: RunwayPerformanceFactorTable?
    /// Maximum demonstrated crosswind, kt (warning only).
    public var maxCrosswindKt: Double?
    public var available: RunwayPerformanceAvailableDistances
    /// Below this margin (percent of the required distance) the verdict is `.marginal`.
    public var marginalThresholdPercent: Double
    /// Extra factors (e.g. "contaminated runway", "POH correction for wheel fairings").
    public var additionalFactors: [RunwayPerformanceFactor]

    public init(operation: RunwayPerformanceOperation, bookGroundRollM: Double, bookDistance50ftM: Double,
                bookMass: Double, actualMass: Double, maximumMass: Double? = nil, elevationFt: Double = 0,
                qnhHPa: Double = Atmosphere.seaLevelPressureHPa, pressureAltitudeOverrideFt: Double? = nil,
                oatC: Double = Atmosphere.seaLevelTemperatureC,
                temperatureReference: RunwayPerformanceTemperatureReference = .isaAtPressureAltitude,
                wind: Wind = .calm, runwayHeadingTrue: Double? = nil, runwayHeadingIsApproximate: Bool = false,
                slopePercent: Double = 0, surface: RunwayPerformanceSurface = .pavedDry, softSurfaceFactor: Double = 1.25,
                referenceSpeedKt: Double, headwindCredit: RunwayPerformanceHeadwindCredit = .halfComponent,
                applySafetyFactor: Bool = true, scaling: RunwayPerformanceFactorScaling = .compoundedSteps,
                factorTable: RunwayPerformanceFactorTable? = nil, maxCrosswindKt: Double? = nil,
                available: RunwayPerformanceAvailableDistances = .init(), marginalThresholdPercent: Double = 10,
                additionalFactors: [RunwayPerformanceFactor] = []) {
        self.operation = operation
        self.bookGroundRollM = bookGroundRollM
        self.bookDistance50ftM = bookDistance50ftM
        self.bookMass = bookMass
        self.actualMass = actualMass
        self.maximumMass = maximumMass
        self.elevationFt = elevationFt
        self.qnhHPa = qnhHPa
        self.pressureAltitudeOverrideFt = pressureAltitudeOverrideFt
        self.oatC = oatC
        self.temperatureReference = temperatureReference
        self.wind = wind
        self.runwayHeadingTrue = runwayHeadingTrue
        self.runwayHeadingIsApproximate = runwayHeadingIsApproximate
        self.slopePercent = slopePercent
        self.surface = surface
        self.softSurfaceFactor = softSurfaceFactor
        self.referenceSpeedKt = referenceSpeedKt
        self.headwindCredit = headwindCredit
        self.applySafetyFactor = applySafetyFactor
        self.scaling = scaling
        self.factorTable = factorTable
        self.maxCrosswindKt = maxCrosswindKt
        self.available = available
        self.marginalThresholdPercent = marginalThresholdPercent
        self.additionalFactors = additionalFactors
    }

    /// Builds an input from an aircraft profile and a runway:
    /// * book distances from `aircraft.performance`, book mass = MTOM (W&B mass unit, so
    ///   `actualMass` must be in that unit too);
    /// * reference speed: Vr for take-off, 1.3 × Vso (a typical threshold speed) for landing;
    /// * runway heading: `end.trueHeading`, else the designator (07 → 070° magnetic)
    ///   converted to true with the magnetic model at the threshold / `airportCoordinate`;
    /// * available distances from the runway end's declared distances, else the runway length;
    /// * surface from the runway's surface and `isWet` unless given explicitly;
    /// * slope from the two ends' elevations when both are published, else `slopePercent`.
    public init(operation: RunwayPerformanceOperation, aircraft: AircraftProfile, actualMass: Double,
                elevationFt: Double, qnhHPa: Double, oatC: Double, wind: Wind, runway: Runway? = nil,
                end: RunwayEnd? = nil, airportCoordinate: Coordinate? = nil, isWet: Bool = false,
                surface: RunwayPerformanceSurface? = nil, slopePercent: Double? = nil,
                headwindCredit: RunwayPerformanceHeadwindCredit = .halfComponent, applySafetyFactor: Bool = true,
                magneticModel: any MagneticModel = MagneticVariation.defaultModel, date: Date = Date()) {
        let perf = aircraft.performance
        let wb = aircraft.weightBalance
        var heading: Double?
        var approximate = false
        if let h = end?.trueHeading, h.isFinite {
            heading = Geodesy.normalize(h)
        } else if let magnetic = end?.nominalMagneticHeading,
                  let where_ = end?.threshold ?? airportCoordinate {
            heading = MagneticVariation.trueDirection(fromMagnetic: magnetic, at: where_, date: date, model: magneticModel)
            approximate = true
        }
        let slope = slopePercent ?? (runway.flatMap { r in end.flatMap { RunwayPerformanceCalculator.slopePercent(runway: r, end: $0) } } ?? 0)
        let isTakeoff = operation == .takeoff
        self.init(operation: operation,
                  bookGroundRollM: isTakeoff ? perf.takeoffGroundRollM : perf.landingGroundRollM,
                  bookDistance50ftM: isTakeoff ? perf.takeoffDistance50ftM : perf.landingDistance50ftM,
                  bookMass: wb.maxTakeoffMass, actualMass: actualMass,
                  maximumMass: isTakeoff ? wb.maxTakeoffMass : (wb.maxLandingMass ?? wb.maxTakeoffMass),
                  elevationFt: end?.elevationFt ?? elevationFt, qnhHPa: qnhHPa, oatC: oatC, wind: wind,
                  runwayHeadingTrue: heading, runwayHeadingIsApproximate: approximate, slopePercent: slope,
                  surface: surface ?? runway.map { RunwayPerformanceSurface.from($0.surface, isWet: isWet) }
                      ?? (isWet ? .pavedWet : .pavedDry),
                  referenceSpeedKt: isTakeoff ? perf.vrKIAS : 1.3 * perf.vsoKIAS, headwindCredit: headwindCredit,
                  applySafetyFactor: applySafetyFactor, maxCrosswindKt: perf.maxCrosswindKt,
                  available: end.map { RunwayPerformanceAvailableDistances(end: $0, runwayLengthM: runway?.lengthM) }
                      ?? RunwayPerformanceAvailableDistances(runwayLengthM: runway?.lengthM))
    }
}

/// Factored take-off / landing distances with a per-factor breakdown.
public struct RunwayPerformanceResult: Hashable, Sendable {
    public var operation: RunwayPerformanceOperation
    /// Every factor considered, in order, including those equal to ×1.00 (for transparency).
    public var factors: [RunwayPerformanceFactor]
    /// Product of all factors except the safety factor.
    public var conditionFactor: Double
    /// Safety factor applied (1 when disabled).
    public var safetyFactor: Double
    /// conditionFactor × safetyFactor.
    public var totalFactor: Double
    public var bookGroundRollM: Double
    public var bookDistance50ftM: Double
    /// Distance to/from 50 ft with the condition factors but without the safety factor.
    public var conditionDistance50ftM: Double
    /// Fully factored ground roll (SSL 7 factors are defined for the 50 ft distance and are
    /// applied to the ground roll as an approximation).
    public var requiredGroundRollM: Double
    /// Fully factored distance to/from 50 ft.
    public var requiredDistance50ftM: Double
    public var checks: [RunwayPerformanceDistanceCheck]
    /// Worst verdict of the checks.
    public var verdict: RunwayPerformanceVerdict
    /// Wind components on the runway (nil when the runway direction is unknown).
    public var wind: E6B.WindComponents?
    public var maxCrosswindKt: Double?
    /// True when the crosswind (gust included) exceeds the maximum demonstrated crosswind.
    public var crosswindExceedsMaximum: Bool
    public var pressureAltitudeFt: Double
    public var densityAltitudeFt: Double
    public var isaTemperatureC: Double
    /// OAT − reference temperature, °C.
    public var temperatureDeviationC: Double
    public var available: RunwayPerformanceAvailableDistances
    /// Human-readable remarks, always ending with the POH-precedence reminder.
    public var notes: [String]

    /// Check of a given kind, if performed.
    public func check(_ kind: RunwayPerformanceDistanceCheck.Kind) -> RunwayPerformanceDistanceCheck? {
        checks.first { $0.kind == kind }
    }
}

/// UK CAA Safety Sense Leaflet 7 ("Aeroplane Performance") style factoring of book
/// take-off and landing distances.
///
/// Method: required distance = book distance × Π(condition factors) × safety factor.
/// Factors per step (see `RunwayPerformanceFactorTable.ssl7Takeoff` / `.ssl7Landing`):
/// * Mass: per +10 % above the book mass. No credit is taken for a lighter aeroplane.
/// * Pressure altitude: per +1000 ft. No credit below sea level.
/// * Temperature: per +10 °C above the reference (ISA at the pressure altitude by default).
///   No credit for colder than the reference.
/// * Surface: grass/wet/soft factors (see `RunwayPerformanceSurface`).
/// * Slope: per 2 % uphill (take-off) / downhill (landing), scaled per percent. No credit
///   for a favourable slope.
/// * Tailwind: ×1.20 for a tailwind component of 10 % of the reference speed, scaled; the
///   gust value is used when reported (worst case).
/// * Headwind: optional credit (`RunwayPerformanceHeadwindCredit`, default half the steady
///   headwind at 10 %/10 kt, never below ×0.50).
/// * Safety factor: ×1.33 take-off, ×1.43 landing — recommended by SSL 7 when using
///   unfactored POH data.
///
/// These are generic rules of thumb. The aircraft's POH/AFM data takes precedence, and
/// the factors are no substitute for judgement about the actual surface.
public enum RunwayPerformanceCalculator {
    /// Lowest factor the headwind credit can produce.
    public static let minimumHeadwindFactor = 0.5
    /// Reference speed assumed when none is given (typical light-aircraft lift-off speed).
    public static let fallbackReferenceSpeedKt = 50.0

    /// Factor for `steps` steps of `stepFactor`.
    public static func scaledFactor(_ stepFactor: Double, steps: Double,
                                    scaling: RunwayPerformanceFactorScaling = .compoundedSteps) -> Double {
        guard stepFactor.isFinite, steps.isFinite, steps > 0 else { return 1 }
        switch scaling {
        case .linear:
            return 1 + (stepFactor - 1) * steps
        case .compoundedSteps:
            let whole = steps.rounded(.down)
            return pow(stepFactor, whole) * (1 + (stepFactor - 1) * (steps - whole))
        }
    }

    /// Runway slope (percent, positive uphill) from one elevation to another over a length.
    public static func slopePercent(fromElevationFt: Double, toElevationFt: Double, lengthM: Double) -> Double? {
        guard fromElevationFt.isFinite, toElevationFt.isFinite, lengthM.isFinite, lengthM > 0 else { return nil }
        return UnitConversion.feetToMeters(toElevationFt - fromElevationFt) / lengthM * 100
    }

    /// Slope for operating from `end` towards the opposite end of `runway`, when both end
    /// elevations and the runway length are published.
    public static func slopePercent(runway: Runway, end: RunwayEnd) -> Double? {
        guard let from = end.elevationFt, let length = runway.lengthM,
              let opposite = runway.ends.first(where: { $0.ident != end.ident }), let to = opposite.elevationFt
        else { return nil }
        return slopePercent(fromElevationFt: from, toElevationFt: to, lengthM: length)
    }

    /// Factors the book distances and checks them against the available distances.
    public static func evaluate(_ input: RunwayPerformanceInput) -> RunwayPerformanceResult {
        let op = input.operation
        let table = input.factorTable ?? .ssl7(for: op)
        let scaling = input.scaling
        var factors: [RunwayPerformanceFactor] = []
        var notes: [String] = []
        func f(_ v: Double) -> String { SkyAircraftSupport.fixed(v, 2) }

        // Atmosphere.
        let qnhValid = input.qnhHPa.isFinite && input.qnhHPa > 800 && input.qnhHPa < 1100
        let elevation = input.elevationFt.isFinite ? input.elevationFt : 0
        var pa: Double
        if let o = SkyAircraftSupport.finite(input.pressureAltitudeOverrideFt) {
            pa = o
        } else if qnhValid {
            pa = Atmosphere.pressureAltitudeFt(elevationFt: elevation, qnhHPa: input.qnhHPa)
        } else {
            pa = elevation
            notes.append("QNH missing or implausible — pressure altitude taken as the elevation.")
        }
        let oat = input.oatC.isFinite ? input.oatC : Atmosphere.isaTemperatureC(pressureAltitudeFt: pa)
        if !input.oatC.isFinite { notes.append("OAT missing — ISA temperature assumed.") }
        let isa = Atmosphere.isaTemperatureC(pressureAltitudeFt: pa)
        let reference: Double
        let referenceLabel: String
        switch input.temperatureReference {
        case .isaAtPressureAltitude:
            reference = isa
            referenceLabel = "ISA"
        case .bookTemperature(let t):
            reference = t.isFinite ? t : isa
            referenceLabel = "book temperature"
        }
        let deviation = oat - reference
        let densityAltitude = Atmosphere.densityAltitudeFt(pressureAltitudeFt: pa, oatC: oat)

        // 1. Mass.
        let book = input.bookMass, actual = input.actualMass
        if book.isFinite, book > 0, actual.isFinite, actual > 0 {
            let increase = actual / book - 1
            let steps = max(0, increase / 0.10)
            let factor = scaledFactor(table.massPer10Percent, steps: steps, scaling: scaling)
            let detail = increase > 0
                ? "\(SkyAircraftSupport.fixed(increase * 100, 1)) % above the book mass: ×\(f(table.massPer10Percent)) per +10 %"
                : "At or below the book mass — no credit taken"
            factors.append(.init(kind: .mass, title: "Mass", detail: detail, factor: factor))
        } else {
            factors.append(.init(kind: .mass, title: "Mass", detail: "Mass unknown — not factored", factor: 1))
            notes.append("Book or actual mass missing — the mass factor was not applied.")
        }
        if let maxMass = SkyAircraftSupport.finite(input.maximumMass), actual.isFinite, actual > maxMass + 1e-6 {
            notes.append("The \(op == .takeoff ? "take-off" : "landing") mass exceeds the maximum permitted mass.")
        }

        // 2. Pressure altitude.
        factors.append(.init(kind: .pressureAltitude, title: "Pressure altitude",
                             detail: pa > 0 ? "\(SkyAircraftSupport.fixed(pa, 0)) ft: ×\(f(table.per1000FtPressureAltitude)) per 1000 ft"
                                 : "\(SkyAircraftSupport.fixed(pa, 0)) ft — no credit below sea level",
                             factor: scaledFactor(table.per1000FtPressureAltitude, steps: pa / 1000, scaling: scaling)))

        // 3. Temperature.
        let signed = deviation >= 0 ? "+" : "−"
        factors.append(.init(kind: .temperature, title: "Temperature",
                             detail: "OAT \(SkyAircraftSupport.fixed(oat, 0)) °C = \(referenceLabel) \(signed)\(SkyAircraftSupport.fixed(abs(deviation), 1)) °C"
                                 + (deviation > 0 ? ": ×\(f(table.per10CAboveReference)) per +10 °C" : " — no credit when colder"),
                             factor: scaledFactor(table.per10CAboveReference, steps: deviation / 10, scaling: scaling)))

        // 4. Surface.
        let surfaceFactor: Double
        switch input.surface {
        case .pavedDry: surfaceFactor = 1
        case .pavedWet: surfaceFactor = table.pavedWet
        case .grassDry: surfaceFactor = table.grassDry
        case .grassWet: surfaceFactor = table.grassWet
        case .grassVeryShortWet: surfaceFactor = table.grassVeryShortWet
        case .softGroundOrSnow:
            surfaceFactor = input.softSurfaceFactor.isFinite ? max(1.25, input.softSurfaceFactor) : 1.25
        }
        factors.append(.init(kind: .surface, title: "Surface", detail: input.surface.title, factor: surfaceFactor))
        if input.surface == .softGroundOrSnow {
            notes.append("Soft ground or snow: SSL 7 gives \"×1.25 or more\" — the real increase can be much larger; if in doubt, do not go.")
        }
        if input.surface == .pavedWet && op == .takeoff {
            notes.append("SSL 7 gives no take-off factor for a wet paved runway; check the POH.")
        }

        // 5. Slope.
        let slope = input.slopePercent.isFinite ? input.slopePercent : 0
        let adverse = op == .takeoff ? max(0, slope) : max(0, -slope)
        let slopeDetail: String
        if adverse > 0 {
            slopeDetail = "\(SkyAircraftSupport.fixed(adverse, 1)) % \(op == .takeoff ? "uphill" : "downhill"): ×\(f(table.adverseSlopePer2Percent)) per 2 %"
        } else if slope != 0 {
            slopeDetail = "\(SkyAircraftSupport.fixed(abs(slope), 1)) % \(slope > 0 ? "uphill" : "downhill") — favourable, no credit"
        } else {
            slopeDetail = "Level"
        }
        factors.append(.init(kind: .slope, title: "Slope", detail: slopeDetail,
                             factor: scaledFactor(table.adverseSlopePer2Percent, steps: adverse / 2, scaling: scaling)))

        // 6. Wind.
        var components: E6B.WindComponents?
        var crosswindExceeds = false
        if let heading = SkyAircraftSupport.finite(input.runwayHeadingTrue) {
            let c = E6B.windComponents(wind: input.wind, referenceDirection: heading)
            components = c
            var reference = input.referenceSpeedKt
            if !(reference.isFinite && reference > 0) {
                reference = fallbackReferenceSpeedKt
                notes.append("Reference speed unknown — \(SkyAircraftSupport.fixed(reference, 0)) kt assumed for the tailwind factor.")
            }
            let tail = c.maxTailwindKt
            if tail > 0 {
                let steps = tail / (0.10 * reference)
                factors.append(.init(kind: .tailwind, title: "Tailwind",
                                     detail: "\(SkyAircraftSupport.fixed(tail, 1)) kt\(c.gustHeadwindKt != nil ? " (gust)" : "") = \(SkyAircraftSupport.fixed(tail / reference * 100, 0)) % of \(SkyAircraftSupport.fixed(reference, 0)) kt: ×\(f(table.tailwindPer10PercentOfSpeed)) per 10 %",
                                     factor: scaledFactor(table.tailwindPer10PercentOfSpeed, steps: steps, scaling: scaling)))
                notes.append("Tailwind component \(SkyAircraftSupport.fixed(tail, 0)) kt — check the POH tailwind limitation; consider the other runway.")
            } else {
                let head = max(0, c.headwindKt)
                let credited = head * input.headwindCredit.fractionOfComponent
                let factor = max(minimumHeadwindFactor, 1 - input.headwindCredit.percentPer10Kt / 100 * credited / 10)
                let detail: String
                if head <= 0 {
                    detail = "Calm or pure crosswind"
                } else if credited <= 0 {
                    detail = "\(SkyAircraftSupport.fixed(head, 0)) kt headwind — no credit taken"
                } else {
                    detail = "\(SkyAircraftSupport.fixed(head, 0)) kt headwind, \(SkyAircraftSupport.fixed(input.headwindCredit.fractionOfComponent * 100, 0)) % credited at \(SkyAircraftSupport.fixed(input.headwindCredit.percentPer10Kt, 0)) % per 10 kt"
                }
                factors.append(.init(kind: .headwind, title: "Headwind", detail: detail, factor: factor))
            }
            if let maxX = SkyAircraftSupport.finite(input.maxCrosswindKt), c.maxCrosswindKt > maxX + 1e-9 {
                crosswindExceeds = true
                notes.append("Crosswind \(SkyAircraftSupport.fixed(c.maxCrosswindKt, 0)) kt exceeds the maximum demonstrated \(SkyAircraftSupport.fixed(maxX, 0)) kt.")
            }
            if input.runwayHeadingIsApproximate {
                notes.append("Runway direction derived from the designator — wind components are approximate (±5°).")
            }
        } else {
            factors.append(.init(kind: .headwind, title: "Wind", detail: "Runway direction unknown — wind not applied", factor: 1))
            if input.wind.speedKt > 0 || (input.wind.gustKt ?? 0) > 0 {
                notes.append("Runway direction unknown: the wind was not applied — check the head/tail and crosswind components yourself.")
            }
        }

        // 7. Additional factors.
        for extra in input.additionalFactors where extra.factor.isFinite && extra.factor > 0 {
            var e = extra
            e.kind = .additional
            factors.append(e)
        }

        let conditionFactor = factors.reduce(1.0) { $0 * $1.factor }
        let safety = input.applySafetyFactor && table.safetyFactor.isFinite && table.safetyFactor > 0 ? table.safetyFactor : 1
        factors.append(.init(kind: .safety, title: "Safety factor",
                             detail: input.applySafetyFactor ? "SSL 7 recommended factor for unfactored POH data" : "Not applied",
                             factor: safety))
        let total = conditionFactor * safety

        let bookRoll = SkyAircraftSupport.nonNegative(input.bookGroundRollM)
        let book50 = SkyAircraftSupport.nonNegative(input.bookDistance50ftM)
        if book50 <= 0 { notes.append("Book distance missing — enter the POH \(op == .takeoff ? "take-off" : "landing") distance.") }
        let requiredRoll = bookRoll * total, required50 = book50 * total

        // Checks.
        func check(_ kind: RunwayPerformanceDistanceCheck.Kind, required: Double,
                   available: (meters: Double, source: String)?) -> RunwayPerformanceDistanceCheck {
            guard let available, required > 0 else {
                return .init(kind: kind, requiredM: required, availableM: available?.meters, availableSource: available?.source,
                             marginPercent: nil, verdict: .unknown)
            }
            let margin = (available.meters / required - 1) * 100
            let verdict: RunwayPerformanceVerdict = required > available.meters + 1e-9 ? .insufficient
                : (margin < input.marginalThresholdPercent ? .marginal : .ok)
            return .init(kind: kind, requiredM: required, availableM: available.meters, availableSource: available.source,
                         marginPercent: margin, verdict: verdict)
        }
        var checks: [RunwayPerformanceDistanceCheck] = []
        if op == .takeoff {
            checks.append(check(.takeoffRun, required: requiredRoll, available: input.available.takeoffRun))
            checks.append(check(.takeoffDistance, required: required50, available: input.available.takeoffDistance))
            if let tora = input.available.toraM, let toda = input.available.todaM, toda > tora, required50 > tora {
                notes.append("The factored distance to 50 ft exceeds the TORA: the climb to 50 ft relies on the clearway.")
            }
        } else {
            checks.append(check(.landingDistance, required: required50, available: input.available.landingDistance))
        }
        if checks.contains(where: { $0.availableSource == "runway length" }) {
            notes.append("Declared distances not published — the runway length was used.")
        }
        let verdict = checks.map(\.verdict).max() ?? .unknown

        notes.append("Generic UK CAA Safety Sense 7 factors — the aircraft's POH/AFM performance data takes precedence.")

        return RunwayPerformanceResult(operation: op, factors: factors, conditionFactor: conditionFactor, safetyFactor: safety,
                                       totalFactor: total, bookGroundRollM: bookRoll, bookDistance50ftM: book50,
                                       conditionDistance50ftM: book50 * conditionFactor, requiredGroundRollM: requiredRoll,
                                       requiredDistance50ftM: required50, checks: checks, verdict: verdict, wind: components,
                                       maxCrosswindKt: SkyAircraftSupport.finite(input.maxCrosswindKt),
                                       crosswindExceedsMaximum: crosswindExceeds, pressureAltitudeFt: pa,
                                       densityAltitudeFt: densityAltitude, isaTemperatureC: isa, temperatureDeviationC: deviation,
                                       available: input.available, notes: notes)
    }

    /// Evaluates every runway end of an aerodrome for one operation, best verdict first
    /// (then largest margin) — handy for "which runway?" with the current wind.
    public static func evaluateAllRunways(of airport: Airport, operation: RunwayPerformanceOperation,
                                          aircraft: AircraftProfile, actualMass: Double, qnhHPa: Double, oatC: Double,
                                          wind: Wind, isWet: Bool = false,
                                          headwindCredit: RunwayPerformanceHeadwindCredit = .halfComponent,
                                          magneticModel: any MagneticModel = MagneticVariation.defaultModel,
                                          date: Date = Date()) -> [RunwayPerformanceRunwayOption] {
        var options: [RunwayPerformanceRunwayOption] = []
        for runway in airport.runways {
            for end in runway.ends {
                let input = RunwayPerformanceInput(operation: operation, aircraft: aircraft, actualMass: actualMass,
                                                   elevationFt: airport.elevationFt, qnhHPa: qnhHPa, oatC: oatC, wind: wind,
                                                   runway: runway, end: end, airportCoordinate: airport.coordinate,
                                                   isWet: isWet, headwindCredit: headwindCredit, magneticModel: magneticModel,
                                                   date: date)
                options.append(RunwayPerformanceRunwayOption(runwayDesignator: runway.designator, runwayEnd: end,
                                                             surface: runway.surface, result: evaluate(input)))
            }
        }
        return options.enumerated().sorted { lhs, rhs in
            let a = lhs.element.result, b = rhs.element.result
            if a.verdict != b.verdict { return a.verdict < b.verdict }
            let ma = a.checks.compactMap(\.marginPercent).min() ?? -.infinity
            let mb = b.checks.compactMap(\.marginPercent).min() ?? -.infinity
            if ma != mb { return ma > mb }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}

/// One runway direction of an aerodrome with its performance result.
public struct RunwayPerformanceRunwayOption: Hashable, Sendable, Identifiable {
    public var id: String { "\(runwayDesignator)|\(runwayEnd.ident)" }
    /// "07L/25R".
    public var runwayDesignator: String
    public var runwayEnd: RunwayEnd
    public var surface: RunwaySurface
    public var result: RunwayPerformanceResult

    public init(runwayDesignator: String, runwayEnd: RunwayEnd, surface: RunwaySurface, result: RunwayPerformanceResult) {
        self.runwayDesignator = runwayDesignator
        self.runwayEnd = runwayEnd
        self.surface = surface
        self.result = result
    }
}
