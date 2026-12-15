import Foundation
import SkyCore

/// Which final reserve applies.
///
/// Based on EASA Part-NCO, NCO.OP.125 (aeroplanes, VFR) as understood at the time
/// of writing: by day the aeroplane must be able to fly to the aerodrome of
/// intended landing and thereafter for at least 30 minutes at normal cruising
/// altitude (10 minutes for local day flights that take off and land at the same
/// aerodrome and remain in sight of it); by night, 45 minutes. The rule was
/// restructured into a "fuel/energy scheme" by Regulation (EU) 2021/1296 — always
/// check the current text, your club/operator rules and the POH.
public enum FuelPlanReserveRule: Codable, Hashable, Sendable {
    /// 30 min by day, 45 min when departure or arrival falls in EASA night (sun > 6° below the horizon).
    case automatic
    /// 30 minutes.
    case day
    /// 45 minutes.
    case night
    /// 10 minutes: local flight by day, remaining in sight of the departure aerodrome.
    case localFlightDay
    /// A pilot-chosen number of minutes at cruise consumption.
    case customMinutes(Double)
}

/// How the alternate fuel is computed when the route has alternates.
public enum FuelPlanAlternatePolicy: String, Codable, CaseIterable, Sendable {
    /// No alternate fuel.
    case none
    /// The first alternate of the route.
    case first
    /// The alternate farthest from the destination (most conservative).
    case farthest
}

/// Options for `FuelPlanner`.
public struct FuelPlanOptions: Codable, Hashable, Sendable {
    /// Start-up and taxi fuel; nil uses `AircraftPerformance.taxiFuelL`.
    public var taxiFuelL: Double?
    /// Contingency as a percentage of trip fuel (default 5 %).
    public var contingencyPercent: Double
    /// Minimum contingency expressed in minutes at cruise consumption (0 = none).
    public var contingencyMinimumMinutes: Double
    public var finalReserve: FuelPlanReserveRule
    public var alternatePolicy: FuelPlanAlternatePolicy
    /// Altitude used for the alternate leg wind; nil uses the route's cruise altitude.
    public var alternateCruiseAltitudeFt: Double?
    /// Extra / discretionary fuel in litres (PIC's choice: holding, weather, ATC delays…).
    public var extraL: Double
    /// Extra / discretionary fuel in minutes at cruise consumption (added to `extraL`).
    public var extraMinutes: Double

    public init(taxiFuelL: Double? = nil, contingencyPercent: Double = 5, contingencyMinimumMinutes: Double = 0,
                finalReserve: FuelPlanReserveRule = .automatic, alternatePolicy: FuelPlanAlternatePolicy = .farthest,
                alternateCruiseAltitudeFt: Double? = nil, extraL: Double = 0, extraMinutes: Double = 0) {
        self.taxiFuelL = taxiFuelL
        self.contingencyPercent = contingencyPercent
        self.contingencyMinimumMinutes = contingencyMinimumMinutes
        self.finalReserve = finalReserve
        self.alternatePolicy = alternatePolicy
        self.alternateCruiseAltitudeFt = alternateCruiseAltitudeFt
        self.extraL = extraL
        self.extraMinutes = extraMinutes
    }
}

/// The leg from the destination to the alternate used for alternate fuel.
public struct FuelPlanAlternateLeg: Codable, Hashable, Sendable {
    public var ident: String
    public var distanceNM: Double
    public var groundSpeedKt: Double
    public var timeSeconds: Double

    public init(ident: String, distanceNM: Double, groundSpeedKt: Double) {
        self.ident = ident
        self.distanceNM = max(0, distanceNM.isFinite ? distanceNM : 0)
        let gs = groundSpeedKt.isFinite ? max(NavLogWindTriangle.minimumGroundSpeedKt, groundSpeedKt) : NavLogWindTriangle.minimumGroundSpeedKt
        self.groundSpeedKt = gs
        self.timeSeconds = self.distanceNM / gs * 3600
    }
}

/// One row of the fuel plan table.
public struct FuelPlanLine: Codable, Hashable, Sendable, Identifiable {
    public enum Item: String, Codable, CaseIterable, Sendable {
        case taxi, trip, contingency, alternate, finalReserve, extra, required, onBoard, surplus
    }

    public var id: Item { item }
    public var item: Item
    /// English label, e.g. "Final reserve (45 min, night)".
    public var label: String
    public var liters: Double
    /// Equivalent time at the relevant consumption, when meaningful.
    public var minutes: Double?

    public init(item: Item, label: String, liters: Double, minutes: Double? = nil) {
        self.item = item
        self.label = label
        self.liters = liters
        self.minutes = minutes
    }

    /// Fuel quantity in the user's unit, e.g. "15.0 L" / "4.0 USG".
    public func formattedFuel(_ formatter: UnitFormatter = UnitFormatter(),
                              densityKgPerL: Double = FuelType.avgas100LL.defaultDensityKgPerL) -> String {
        formatter.fuel(liters: liters, densityKgPerL: densityKgPerL)
    }
}

/// A fuel plan: taxi, trip, contingency, alternate, final reserve, extra; required
/// versus on board; landing fuel and endurance. All quantities in litres.
public struct FuelPlan: Codable, Hashable, Sendable {
    public enum ReserveBasis: String, Codable, Sendable {
        case day, night, localFlightDay, custom
    }

    public var taxiL: Double
    public var tripL: Double
    public var tripTimeSeconds: Double
    public var contingencyPercent: Double
    public var contingencyL: Double
    public var alternate: FuelPlanAlternateLeg?
    public var alternateL: Double
    public var finalReserveMinutes: Double
    public var finalReserveL: Double
    public var reserveBasis: ReserveBasis
    /// Whether the plan considered the flight a night flight.
    public var isNight: Bool
    public var extraL: Double
    /// Sum of all the above.
    public var requiredL: Double
    /// Usable fuel on board at engine start.
    public var onBoardL: Double
    /// Usable tank capacity of the aircraft.
    public var usableCapacityL: Double
    public var cruiseFuelLph: Double
    public var fuelType: FuelType
    public var densityKgPerL: Double

    public init(taxiL: Double, tripL: Double, tripTimeSeconds: Double, contingencyPercent: Double, contingencyL: Double,
                alternate: FuelPlanAlternateLeg?, alternateL: Double, finalReserveMinutes: Double, finalReserveL: Double,
                reserveBasis: ReserveBasis, isNight: Bool, extraL: Double, onBoardL: Double, usableCapacityL: Double,
                cruiseFuelLph: Double, fuelType: FuelType = .avgas100LL, densityKgPerL: Double = FuelType.avgas100LL.defaultDensityKgPerL) {
        self.taxiL = taxiL
        self.tripL = tripL
        self.tripTimeSeconds = tripTimeSeconds
        self.contingencyPercent = contingencyPercent
        self.contingencyL = contingencyL
        self.alternate = alternate
        self.alternateL = alternateL
        self.finalReserveMinutes = finalReserveMinutes
        self.finalReserveL = finalReserveL
        self.reserveBasis = reserveBasis
        self.isNight = isNight
        self.extraL = extraL
        self.requiredL = taxiL + tripL + contingencyL + alternateL + finalReserveL + extraL
        self.onBoardL = onBoardL
        self.usableCapacityL = usableCapacityL
        self.cruiseFuelLph = cruiseFuelLph
        self.fuelType = fuelType
        self.densityKgPerL = densityKgPerL
    }

    /// Fuel at take-off (on board − taxi).
    public var takeoffFuelL: Double { onBoardL - taxiL }
    /// Planned fuel at the destination (on board − taxi − trip).
    public var landingFuelL: Double { onBoardL - taxiL - tripL }
    /// On board − required (negative when short).
    public var surplusL: Double { onBoardL - requiredL }
    public var isSufficient: Bool { surplusL >= -1e-9 }
    /// Litres missing (0 when sufficient).
    public var shortfallL: Double { max(0, -surplusL) }
    public var exceedsCapacity: Bool { onBoardL > usableCapacityL + 1e-9 }
    /// Landing fuel is at least the final reserve.
    public var landingFuelCoversFinalReserve: Bool { landingFuelL >= finalReserveL - 1e-9 }

    /// Endurance from take-off on the fuel at take-off at cruise consumption (0 when unknown).
    public var enduranceSeconds: Double {
        guard cruiseFuelLph > 0 else { return 0 }
        return max(0, takeoffFuelL) / cruiseFuelLph * 3600
    }

    /// Endurance as HHMM (FPL item 19 "E/"), rounded down to the minute, e.g. "0312".
    public var enduranceHHMM: String {
        let minutes = Int(min(5999, max(0, (enduranceSeconds / 60).rounded(.down))))
        return PlanningFormat.pad2(minutes / 60) + PlanningFormat.pad2(minutes % 60)
    }

    /// Fuel-at-cruise minutes for a quantity (0 when consumption unknown).
    public func minutes(forLiters liters: Double) -> Double {
        cruiseFuelLph > 0 ? liters / cruiseFuelLph * 60 : 0
    }

    /// The fuel plan as table rows.
    public var lines: [FuelPlanLine] {
        var out: [FuelPlanLine] = [
            FuelPlanLine(item: .taxi, label: "Taxi", liters: taxiL),
            FuelPlanLine(item: .trip, label: "Trip", liters: tripL, minutes: tripTimeSeconds / 60),
            FuelPlanLine(item: .contingency, label: "Contingency (\(PlanningFormat.fixed(contingencyPercent, contingencyPercent.rounded() == contingencyPercent ? 0 : 1)) %)",
                         liters: contingencyL, minutes: minutes(forLiters: contingencyL)),
        ]
        if let alt = alternate {
            out.append(FuelPlanLine(item: .alternate, label: "Alternate (\(alt.ident), \(PlanningFormat.fixed(alt.distanceNM, 0)) NM)",
                                    liters: alternateL, minutes: alt.timeSeconds / 60))
        } else {
            out.append(FuelPlanLine(item: .alternate, label: "Alternate (none)", liters: 0))
        }
        let basis: String
        switch reserveBasis {
        case .day: basis = "day"
        case .night: basis = "night"
        case .localFlightDay: basis = "local, day"
        case .custom: basis = "custom"
        }
        out.append(FuelPlanLine(item: .finalReserve, label: "Final reserve (\(PlanningFormat.int(finalReserveMinutes)) min, \(basis))",
                                liters: finalReserveL, minutes: finalReserveMinutes))
        out.append(FuelPlanLine(item: .extra, label: "Extra / discretionary", liters: extraL, minutes: minutes(forLiters: extraL)))
        out.append(FuelPlanLine(item: .required, label: "Required", liters: requiredL))
        out.append(FuelPlanLine(item: .onBoard, label: "On board", liters: onBoardL))
        out.append(FuelPlanLine(item: .surplus, label: isSufficient ? "Surplus" : "SHORTFALL", liters: surplusL,
                                minutes: minutes(forLiters: surplusL)))
        return out
    }

    /// Plain-language explanation of the plan, including a clear statement when insufficient.
    public var explanation: [String] {
        var out: [String] = []
        let f = { (l: Double) in PlanningFormat.fixed(l, 1) + " L" }
        if isSufficient {
            out.append("Fuel on board \(f(onBoardL)) covers the required \(f(requiredL)) with \(f(surplusL)) to spare.")
        } else {
            out.append("INSUFFICIENT FUEL: \(f(onBoardL)) on board but \(f(requiredL)) required — short by \(f(shortfallL)). Add fuel, reduce the trip or plan a fuel stop.")
        }
        out.append("Planned landing fuel \(f(landingFuelL))" + (landingFuelCoversFinalReserve
            ? " (covers the final reserve of \(f(finalReserveL)))." : " — BELOW the final reserve of \(f(finalReserveL))."))
        switch reserveBasis {
        case .night:
            out.append("Final reserve 45 min applied because part of the flight is in EASA night (sun more than 6° below the horizon).")
        case .day:
            out.append("Final reserve 30 min (day VFR).")
        case .localFlightDay:
            out.append("Final reserve 10 min (local day flight remaining in sight of the aerodrome).")
        case .custom:
            out.append("Final reserve \(PlanningFormat.int(finalReserveMinutes)) min (custom).")
        }
        if exceedsCapacity {
            out.append("Fuel on board \(f(onBoardL)) exceeds the usable capacity of \(f(usableCapacityL)) — check the figure.")
        }
        if cruiseFuelLph <= 0 {
            out.append("Cruise consumption is not set: reserves and endurance could not be computed.")
        } else {
            out.append("Endurance from take-off \(enduranceHHMM.prefix(2))h\(enduranceHHMM.suffix(2)) at \(PlanningFormat.fixed(cruiseFuelLph, 1)) L/h.")
        }
        out.append("Reserves follow EASA Part-NCO NCO.OP.125 (VFR: 30 min day, 45 min night at normal cruising altitude) as understood by SkyControl — verify against the current regulation and your operator/club rules.")
        return out
    }
}

/// Builds `FuelPlan`s.
public enum FuelPlanner {
    /// Core planner from explicit trip figures.
    /// - Parameters:
    ///   - fuelOnBoardL: usable fuel at engine start.
    ///   - isNight: whether the flight is (partly) at night — used by `.automatic`.
    public static func plan(tripFuelL: Double, tripTimeSeconds: Double, aircraft: AircraftProfile, fuelOnBoardL: Double,
                            alternate: FuelPlanAlternateLeg? = nil, isNight: Bool = false,
                            options: FuelPlanOptions = FuelPlanOptions()) -> FuelPlan {
        let perf = aircraft.performance
        let burn = max(0, finite(perf.cruiseFuelLph))
        let taxi = max(0, finite(options.taxiFuelL ?? perf.taxiFuelL))
        let trip = max(0, finite(tripFuelL))
        let pct = max(0, finite(options.contingencyPercent))
        let contingency = max(trip * pct / 100, burn * max(0, finite(options.contingencyMinimumMinutes)) / 60)
        let alt = options.alternatePolicy == .none ? nil : alternate
        let altFuel = alt.map { burn * $0.timeSeconds / 3600 } ?? 0
        let reserveMinutes: Double
        let basis: FuelPlan.ReserveBasis
        switch options.finalReserve {
        case .automatic: reserveMinutes = isNight ? 45 : 30; basis = isNight ? .night : .day
        case .day: reserveMinutes = 30; basis = .day
        case .night: reserveMinutes = 45; basis = .night
        case .localFlightDay: reserveMinutes = 10; basis = .localFlightDay
        case .customMinutes(let m): reserveMinutes = max(0, finite(m)); basis = .custom
        }
        let extra = max(0, finite(options.extraL)) + burn * max(0, finite(options.extraMinutes)) / 60
        return FuelPlan(taxiL: taxi, tripL: trip, tripTimeSeconds: max(0, finite(tripTimeSeconds)),
                        contingencyPercent: pct, contingencyL: contingency, alternate: alt, alternateL: altFuel,
                        finalReserveMinutes: reserveMinutes, finalReserveL: burn * reserveMinutes / 60,
                        reserveBasis: basis, isNight: isNight, extraL: extra, onBoardL: finite(fuelOnBoardL),
                        usableCapacityL: finite(aircraft.fuel.usableL), cruiseFuelLph: burn,
                        fuelType: aircraft.fuel.type, densityKgPerL: aircraft.fuel.density)
    }

    /// Plans from a computed nav log: trip fuel/time from the log, alternate from the
    /// route's alternates (flown at cruise TAS with the wind at the alternate leg
    /// midpoint, if a wind provider is given) and night from the sun at departure and arrival.
    public static func plan(navLog: NavLog, route: Route, aircraft: AircraftProfile, fuelOnBoardL: Double,
                            options: FuelPlanOptions = FuelPlanOptions(),
                            windProvider: (any WindProvider)? = nil) -> FuelPlan {
        var night = false
        if let dep = route.departure {
            night = night || SunCalculator.isNight(at: navLog.departureTime, coordinate: dep.coordinate)
        }
        if let dest = route.destination ?? route.departure {
            night = night || SunCalculator.isNight(at: navLog.arrivalTime, coordinate: dest.coordinate)
        }
        let alt = alternateLeg(route: route, aircraft: aircraft, policy: options.alternatePolicy,
                               altitudeFt: options.alternateCruiseAltitudeFt ?? route.cruiseAltitudeFt,
                               time: navLog.arrivalTime, windProvider: windProvider)
        return plan(tripFuelL: navLog.totalFuelL, tripTimeSeconds: navLog.totalTimeSeconds, aircraft: aircraft,
                    fuelOnBoardL: fuelOnBoardL, alternate: alt, isNight: night, options: options)
    }

    /// The destination → alternate leg chosen by `policy`, or nil.
    public static func alternateLeg(route: Route, aircraft: AircraftProfile, policy: FuelPlanAlternatePolicy,
                                    altitudeFt: Double, time: Date,
                                    windProvider: (any WindProvider)? = nil) -> FuelPlanAlternateLeg? {
        guard policy != .none, let dest = route.destination ?? route.departure, !route.alternates.isEmpty else { return nil }
        let candidates = route.alternates.filter { $0.coordinate.isValid }
        let chosen: RouteWaypoint?
        switch policy {
        case .none: chosen = nil
        case .first: chosen = candidates.first
        case .farthest:
            chosen = candidates.max { Geodesy.distanceNM(dest.coordinate, $0.coordinate) < Geodesy.distanceNM(dest.coordinate, $1.coordinate) }
        }
        guard let a = chosen else { return nil }
        let d = Geodesy.distanceNM(dest.coordinate, a.coordinate)
        let tc = Geodesy.initialBearing(dest.coordinate, a.coordinate)
        let mid = Geodesy.interpolate(dest.coordinate, a.coordinate, fraction: 0.5)
        var wind = Wind.calm
        if let w = windProvider?.wind(at: mid, altitudeFt: altitudeFt, time: time), w.speedKt.isFinite, w.directionTrue.isFinite {
            wind = w
        }
        let sol = NavLogWindTriangle.solve(trueCourse: tc, trueAirspeedKt: aircraft.performance.cruiseTASKt, wind: wind)
        return FuelPlanAlternateLeg(ident: a.label, distanceNM: d, groundSpeedKt: sol.effectiveGroundSpeedKt)
    }

    private static func finite(_ v: Double) -> Double { v.isFinite ? v : 0 }
}
