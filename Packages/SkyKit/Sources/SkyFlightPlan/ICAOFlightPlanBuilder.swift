import Foundation
import SkyCore

/// Builds an `ICAOFlightPlan` from a planned `Route` and an `AircraftProfile`.
///
/// ```swift
/// let output = ICAOFlightPlanBuilder().build(route: route, aircraft: aircraft, eobt: eobt,
///                                           totalEETSeconds: navLog.totalTimeSeconds,
///                                           personsOnBoard: 2, pilotInCommand: "Dupont",
///                                           firBoundaries: FPLFIRBoundary.boundaries(from: db.airspaces))
/// output.plan.message()   // "(FPL-OOABC-VG …"
/// ```
///
/// The result is a starting point: the pilot must review every field (and the
/// validator's findings) before filing.
public struct ICAOFlightPlanBuilder: Sendable {
    /// How intermediate route points are written in item 15.
    public enum PointNotation: String, Codable, CaseIterable, Sendable {
        /// Navaids by identifier; VRPs, user waypoints and intermediate
        /// aerodromes by coordinates (VRP codes are only unique per aerodrome).
        case standard
        /// Navaids, reporting points and aerodromes by identifier when it is a
        /// valid designator (2–5 letters), others by coordinates.
        case identifiers
        /// Every point by coordinates (`5054N00429E`).
        case coordinates
    }

    /// How the item 15 level is filled in.
    public enum LevelMode: Codable, Hashable, Sendable {
        /// `VFR` — no specific cruising level (the usual choice for VFR flights).
        case vfr
        /// From the route's altitudes: `A025` up to the transition altitude,
        /// `F055` above, with `POINT/N0105A035` change elements where a leg
        /// altitude changes.
        case routeAltitudes
        /// A fixed level.
        case fixed(FPLCruisingLevel)
    }

    public struct Options: Codable, Hashable, Sendable {
        public var flightRules: ICAOFlightPlan.FlightRules
        public var flightType: ICAOFlightPlan.FlightType
        /// Call sign to use instead of the registration in item 7.
        public var aircraftIdentification: String?
        public var numberOfAircraft: Int
        public var levelMode: LevelMode
        /// Overrides the aircraft's cruise TAS.
        public var cruisingSpeed: FPLCruisingSpeed?
        /// File the aircraft's cruise TAS in km/h (`K0190`) instead of knots.
        public var speedInKilometresPerHour: Bool
        /// Belgium: 4500 ft.
        public var transitionAltitudeFt: Double
        public var pointNotation: PointNotation
        /// Add `POINT/speedlevel` elements in `.routeAltitudes` mode.
        public var includeLevelChanges: Bool
        /// Always add DOF/ (recommended; required by Doc 4444 when filing more than 24 h ahead).
        public var includeDateOfFlight: Bool
        /// Add REG/ with the registration (Eurocontrol recommends it even when equal to item 7).
        public var includeRegistration: Bool
        /// Add EET/ FIR boundary estimates when FIR boundaries are supplied.
        public var includeFIREstimates: Bool
        /// Ignore FIR excursions shorter than this many seconds.
        public var minimumFIRDwellSeconds: TimeInterval
        /// Fuel on board at engine start (litres); defaults to the usable capacity.
        public var fuelOnBoardL: Double?
        /// Endurance to file instead of the computed one.
        public var enduranceOverride: FPLDuration?
        /// STS/ values (e.g. ["HOSP"]).
        public var specialHandling: [String]
        /// OPR/.
        public var operatorName: String?
        /// CODE/ — 24-bit aircraft address in hex.
        public var aircraftAddressHex: String?
        /// RMK/.
        public var remarks: String?
        /// Further item 18 entries (merged with the generated ones).
        public var additionalOtherInformation: [FPLItem18Entry]
        /// Item 19 N/.
        public var supplementaryRemarks: String?
        /// Include the aerodrome name before the position in DEP/, DEST/ and ALTN/.
        public var includeNamesForZZZZ: Bool

        public init(flightRules: ICAOFlightPlan.FlightRules = .vfr, flightType: ICAOFlightPlan.FlightType = .generalAviation,
                    aircraftIdentification: String? = nil, numberOfAircraft: Int = 1, levelMode: LevelMode = .vfr,
                    cruisingSpeed: FPLCruisingSpeed? = nil, speedInKilometresPerHour: Bool = false,
                    transitionAltitudeFt: Double = 4500, pointNotation: PointNotation = .standard,
                    includeLevelChanges: Bool = true, includeDateOfFlight: Bool = true, includeRegistration: Bool = true,
                    includeFIREstimates: Bool = true, minimumFIRDwellSeconds: TimeInterval = 0,
                    fuelOnBoardL: Double? = nil, enduranceOverride: FPLDuration? = nil, specialHandling: [String] = [],
                    operatorName: String? = nil, aircraftAddressHex: String? = nil, remarks: String? = nil,
                    additionalOtherInformation: [FPLItem18Entry] = [], supplementaryRemarks: String? = nil,
                    includeNamesForZZZZ: Bool = true) {
            self.flightRules = flightRules
            self.flightType = flightType
            self.aircraftIdentification = aircraftIdentification
            self.numberOfAircraft = numberOfAircraft
            self.levelMode = levelMode
            self.cruisingSpeed = cruisingSpeed
            self.speedInKilometresPerHour = speedInKilometresPerHour
            self.transitionAltitudeFt = transitionAltitudeFt
            self.pointNotation = pointNotation
            self.includeLevelChanges = includeLevelChanges
            self.includeDateOfFlight = includeDateOfFlight
            self.includeRegistration = includeRegistration
            self.includeFIREstimates = includeFIREstimates
            self.minimumFIRDwellSeconds = minimumFIRDwellSeconds
            self.fuelOnBoardL = fuelOnBoardL
            self.enduranceOverride = enduranceOverride
            self.specialHandling = specialHandling
            self.operatorName = operatorName
            self.aircraftAddressHex = aircraftAddressHex
            self.remarks = remarks
            self.additionalOtherInformation = additionalOtherInformation
            self.supplementaryRemarks = supplementaryRemarks
            self.includeNamesForZZZZ = includeNamesForZZZZ
        }
    }

    /// The built plan plus what the builder derived and assumed.
    public struct Output: Hashable, Sendable {
        public var plan: ICAOFlightPlan
        /// FIR boundary crossings used for EET/ (empty without FIR data).
        public var firCrossings: [FPLFIRCrossing]
        /// Plain-language notes on derived values and assumptions, for the pilot to review.
        public var notes: [String]
    }

    public var options: Options

    public init(options: Options = .init()) { self.options = options }

    /// Builds the flight plan.
    ///
    /// - Parameters:
    ///   - eobt: estimated off-block time; item 13 and DOF/ use its UTC time and date.
    ///   - totalEETSeconds: take-off to destination, e.g. from the nav log.
    ///   - personsOnBoard: nil files `P/TBN`.
    ///   - elapsedSecondsAtWaypoints: elapsed time at each route waypoint (from
    ///     take-off) for FIR estimates; when nil the total EET is spread in
    ///     proportion to distance.
    ///   - firBoundaries: FIR geometry for EET/ (see `FPLFIRBoundary.boundaries(from:)`).
    public func build(route: Route, aircraft: AircraftProfile, eobt: Date, totalEETSeconds: TimeInterval,
                      personsOnBoard: Int?, pilotInCommand: String, elapsedSecondsAtWaypoints: [TimeInterval]? = nil,
                      firBoundaries: [FPLFIRBoundary] = []) -> Output {
        var notes: [String] = []
        var plan = ICAOFlightPlan()
        var entries: [FPLItem18Entry] = []

        // Item 7.
        let override = options.aircraftIdentification.map(FPLText.code) ?? ""
        plan.aircraftIdentification = override.isEmpty ? FPLText.code(aircraft.callsignForFPL) : override

        // Item 8.
        plan.flightRules = options.flightRules
        plan.flightType = options.flightType

        // Item 9.
        plan.numberOfAircraft = FPLText.clamp(options.numberOfAircraft, 1, 99)
        let type = FPLText.code(aircraft.icaoType)
        if type.count >= 2, type.count <= 4, type != "ZZZZ", type.first.map(FPLText.isLetter) ?? false {
            plan.aircraftType = type
        } else {
            plan.aircraftType = "ZZZZ"
            let typText = FPLText.freeText(aircraft.model.isEmpty ? aircraft.icaoType : aircraft.model)
            if typText.isEmpty || typText == "ZZZZ" {
                notes.append("The aircraft has no ICAO type designator: item 9 is ZZZZ — enter the type in TYP/.")
            } else {
                entries.append(FPLItem18Entry(.typ, typText))
                notes.append("The aircraft has no ICAO type designator: item 9 is ZZZZ with TYP/\(typText).")
            }
        }
        plan.wakeTurbulenceCategory = aircraft.wakeCategory

        // Item 10.
        plan.comNavEquipment = FPLText.code(aircraft.equipment.comNav)
        plan.surveillanceEquipment = FPLText.code(aircraft.equipment.surveillance)

        // Item 13.
        let waypoints = route.waypoints
        if waypoints.isEmpty { notes.append("The route has no waypoints: departure and destination are empty.") }
        let dep = aerodrome(route.departure)
        plan.departureAerodrome = dep.designator
        if let t = dep.zzzzText {
            entries.append(FPLItem18Entry(.dep, t))
            notes.append("The departure has no ICAO location indicator: ZZZZ with DEP/\(t).")
        }
        plan.eobt = FPLTimeOfDay(date: eobt)

        // Item 15.
        let tas = aircraft.performance.cruiseTASKt
        let speed = options.cruisingSpeed
            ?? (options.speedInKilometresPerHour ? FPLCruisingSpeed(kilometresPerHour: UnitConversion.ktToKmh(tas))
                : FPLCruisingSpeed(knots: tas))
        plan.cruisingSpeed = speed
        let ta = options.transitionAltitudeFt
        let initialLevel: FPLCruisingLevel
        switch options.levelMode {
        case .vfr: initialLevel = .vfr
        case .fixed(let l): initialLevel = l
        case .routeAltitudes:
            initialLevel = FPLCruisingLevel(altitudeFt: waypoints.isEmpty ? route.cruiseAltitudeFt : route.altitude(forLegStartingAt: 0),
                                            transitionAltitudeFt: ta)
        }
        plan.cruisingLevel = initialLevel
        var tokens = ["DCT"]
        var currentLevel = initialLevel
        var lastPoint: String?
        if waypoints.count > 2 {
            for i in 1..<(waypoints.count - 1) {
                let base = pointToken(waypoints[i])
                var token = base
                if case .routeAltitudes = options.levelMode, options.includeLevelChanges {
                    let level = FPLCruisingLevel(altitudeFt: route.altitude(forLegStartingAt: i), transitionAltitudeFt: ta)
                    if level != currentLevel {
                        token += "/" + speed.text + level.text
                        currentLevel = level
                    }
                }
                if token == lastPoint { continue }
                lastPoint = base
                tokens += [token, "DCT"]
            }
        }
        plan.route = tokens.joined(separator: " ")

        // Item 16.
        let dest = aerodrome(route.destination)
        plan.destinationAerodrome = dest.designator
        if waypoints.count == 1 { notes.append("The route has a single waypoint: there is no destination.") }
        if let t = dest.zzzzText {
            entries.append(FPLItem18Entry(.dest, t))
            notes.append("The destination has no ICAO location indicator: ZZZZ with DEST/\(t).")
        }
        if !totalEETSeconds.isFinite || totalEETSeconds < 0 { notes.append("The total EET was invalid and has been set to 0000.") }
        plan.totalEET = FPLDuration(seconds: totalEETSeconds)
        var altnTexts: [String] = []
        for (i, alt) in route.alternates.enumerated() {
            guard i < 2 else {
                notes.append("Only two alternates can be filed in item 16; \(alt.label) was left out.")
                continue
            }
            let a = aerodrome(alt)
            plan.alternateAerodromes.append(a.designator)
            if let t = a.zzzzText { altnTexts.append(t) }
        }
        if !altnTexts.isEmpty { entries.append(FPLItem18Entry(.altn, altnTexts.joined(separator: " "))) }

        // Item 18.
        let sts = options.specialHandling.map(FPLText.code).filter { !$0.isEmpty }
        if !sts.isEmpty { entries.append(FPLItem18Entry(.sts, sts.joined(separator: " "))) }
        if let pbn = aircraft.equipment.pbn.map(FPLText.code), !pbn.isEmpty { entries.append(FPLItem18Entry(.pbn, pbn)) }
        if let extras = aircraft.equipment.item18Extras, !FPLText.collapse(extras).isEmpty {
            entries += FPLItem18Entry.parse(extras)
        }
        if options.includeDateOfFlight { entries.append(FPLItem18Entry(.dof, FPLDateOfFlight(date: eobt).text)) }
        let reg = FPLText.code(aircraft.registration)
        if options.includeRegistration, !reg.isEmpty { entries.append(FPLItem18Entry(.reg, reg)) }
        if let code = options.aircraftAddressHex.map(FPLText.code), !code.isEmpty { entries.append(FPLItem18Entry(.code, code)) }
        if let opr = options.operatorName.map(FPLText.freeText), !opr.isEmpty { entries.append(FPLItem18Entry(.opr, opr)) }
        if let rmk = options.remarks.map(FPLText.freeText), !rmk.isEmpty { entries.append(FPLItem18Entry(.rmk, rmk)) }
        entries += options.additionalOtherInformation

        var crossings: [FPLFIRCrossing] = []
        if options.includeFIREstimates {
            if firBoundaries.isEmpty {
                notes.append("No FIR boundary data: EET/ estimates were not computed.")
            } else {
                let calc = FPLFIRBoundaryCalculator(boundaries: firBoundaries, minimumDwellSeconds: options.minimumFIRDwellSeconds)
                if let t = elapsedSecondsAtWaypoints, t.count == waypoints.count {
                    crossings = calc.crossings(route: route, elapsedSecondsAtWaypoints: t)
                } else {
                    if elapsedSecondsAtWaypoints != nil {
                        notes.append("The waypoint times do not match the route; FIR estimates assume a constant ground speed.")
                    }
                    crossings = calc.crossings(route: route, totalEETSeconds: totalEETSeconds)
                }
                if !crossings.isEmpty {
                    entries.append(FPLItem18Entry(.eet, FPLFIRBoundaryCalculator.item18Text(for: crossings)))
                    notes.append("FIR boundary estimates: " + crossings.map { "\($0.firIdentifier) at \($0.elapsed.displayText)" }
                        .joined(separator: ", ") + ".")
                }
            }
        }
        plan.otherInformation = FPLItem18Entry.merged(entries)

        // Item 19.
        var s = FPLSupplementaryInformation()
        if let e = options.enduranceOverride {
            s.endurance = e
        } else if aircraft.performance.cruiseFuelLph > 0, aircraft.performance.cruiseFuelLph.isFinite {
            var fob = options.fuelOnBoardL ?? aircraft.fuel.usableL
            if aircraft.fuel.usableL > 0, fob > aircraft.fuel.usableL {
                notes.append("Fuel on board exceeds the usable capacity; the usable capacity was used for the endurance.")
                fob = aircraft.fuel.usableL
            }
            let taxi = max(0, aircraft.performance.taxiFuelL.isFinite ? aircraft.performance.taxiFuelL : 0)
            let flightFuel = max(0, fob.isFinite ? fob - taxi : 0)
            let e = FPLDuration(seconds: flightFuel / aircraft.performance.cruiseFuelLph * 3600, rounding: .down)
            s.endurance = e
            notes.append("Endurance \(e.displayText) = (\(FPLText.number(fob, decimals: 0)) L − \(FPLText.number(taxi, decimals: 0)) L taxi) "
                + "÷ \(FPLText.number(aircraft.performance.cruiseFuelLph, decimals: 1)) L/h cruise, rounded down.")
        } else {
            notes.append("The aircraft has no cruise fuel flow: enter the endurance (E/) manually.")
        }
        s.personsOnBoard = personsOnBoard.map { .count($0) } ?? .toBeNotified
        let eq = aircraft.equipment
        s.emergencyRadios = Set(FPLText.code(eq.emergencyRadios).compactMap { FPLSupplementaryInformation.EmergencyRadio(rawValue: String($0)) })
        s.survivalEquipment = Set(FPLText.code(eq.survivalEquipment).compactMap { FPLSupplementaryInformation.SurvivalEquipment(rawValue: String($0)) })
        s.lifeJackets = Set(FPLText.code(eq.jackets).compactMap { FPLSupplementaryInformation.LifeJacket(rawValue: String($0)) })
        if let n = eq.dinghyCount, n > 0 {
            s.dinghies = .init(number: n, totalCapacity: eq.dinghyCapacity ?? 0, covered: eq.dinghyCovered ?? false,
                               colour: FPLText.freeText(eq.dinghyColour ?? ""))
        }
        s.aircraftColourAndMarkings = FPLText.freeText(aircraft.colourAndMarkings)
        s.remarks = FPLText.freeText(options.supplementaryRemarks ?? "")
        s.pilotInCommand = FPLText.freeText(pilotInCommand)
        plan.supplementary = s

        return Output(plan: plan, firCrossings: crossings, notes: notes)
    }

    // MARK: - Helpers

    /// Item 13/16 designator and, for `ZZZZ`, the DEP/DEST/ALTN text "NAME 5054N00429E".
    private func aerodrome(_ wp: RouteWaypoint?) -> (designator: String, zzzzText: String?) {
        guard let wp else { return ("", nil) }
        let id = FPLText.code(wp.identifier ?? "")
        if wp.kind == .airport, FPLText.isLocationIndicator(id), id != "ZZZZ" { return (id, nil) }
        let pos = CoordinateFormat.icaoMinutes(wp.coordinate)
        let name = options.includeNamesForZZZZ && wp.kind != .coordinate ? FPLText.freeText(wp.name) : ""
        return ("ZZZZ", name.isEmpty ? pos : name + " " + pos)
    }

    /// Item 15 notation of an intermediate point.
    private func pointToken(_ wp: RouteWaypoint) -> String {
        let id = FPLText.code(wp.identifier ?? "")
        let valid = FPLSignificantPoint.isValidDesignator(id)
        let coordinate = CoordinateFormat.icaoMinutes(wp.coordinate)
        switch options.pointNotation {
        case .coordinates: return coordinate
        case .standard: return wp.kind == .navaid && valid ? id : coordinate
        case .identifiers: return [.navaid, .reportingPoint, .airport].contains(wp.kind) && valid ? id : coordinate
        }
    }
}
