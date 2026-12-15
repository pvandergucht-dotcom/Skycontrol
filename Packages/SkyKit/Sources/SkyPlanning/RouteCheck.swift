import Foundation
import SkyCore

/// One finding of the route check.
public struct PlanningCheck: Codable, Hashable, Sendable, Identifiable {
    /// How serious a finding is.
    public enum Severity: Int, Codable, CaseIterable, Comparable, Sendable {
        case info = 0, caution = 1, warning = 2

        public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
        public var displayName: String {
            switch self { case .info: "Info"; case .caution: "Caution"; case .warning: "Warning" }
        }
    }

    /// What a finding is about.
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case routeIncomplete, duplicateWaypoint, shortLeg
        case airspaceProhibited, airspaceRestricted, airspaceClearanceRequired, airspaceSpecialUse, mandatoryZone
        case semicircularRule, aboveTransitionAltitude, belowMinimumSafeAltitude, terrainClearance, obstacleClearance
        case cruiseAltitudeNotReached, aboveServiceCeiling
        case fuelInsufficient, fuelExceedsCapacity, enduranceExceeded, unflyableWind
        case nightDeparture, nightArrival, twilight, smallDaylightMargin
        case destinationPPR, destinationClosed, destinationMilitary, departureClosed, alternateClosed
        /// Findings passed in by the caller (e.g. weight & balance from SkyAircraft).
        case external
    }

    public var id: String
    public var kind: Kind
    public var severity: Severity
    public var title: String
    public var detail: String
    public var legIndex: Int?
    public var distanceNM: Double?
    /// Airspace / airport / obstacle id the finding refers to.
    public var relatedID: String?

    public init(id: String? = nil, kind: Kind, severity: Severity, title: String, detail: String = "",
                legIndex: Int? = nil, distanceNM: Double? = nil, relatedID: String? = nil) {
        self.id = id ?? "\(kind.rawValue)|\(legIndex.map(String.init) ?? "-")|\(relatedID ?? "-")|\(distanceNM.map { PlanningFormat.fixed($0, 2) } ?? "-")"
        self.kind = kind
        self.severity = severity
        self.title = title
        self.detail = detail
        self.legIndex = legIndex
        self.distanceNM = distanceNM
        self.relatedID = relatedID
    }
}

/// The aggregated route check.
public struct RouteCheckReport: Codable, Hashable, Sendable {
    /// Findings, most severe first, then along the route.
    public var findings: [PlanningCheck]

    public init(findings: [PlanningCheck]) {
        self.findings = findings.enumerated().sorted { a, b in
            if a.element.severity != b.element.severity { return a.element.severity > b.element.severity }
            let da = a.element.distanceNM ?? -1, db = b.element.distanceNM ?? -1
            if da != db { return da < db }
            return a.offset < b.offset
        }.map(\.element)
    }

    public var highestSeverity: PlanningCheck.Severity? { findings.map(\.severity).max() }
    public var warnings: [PlanningCheck] { findings.filter { $0.severity == .warning } }
    public var cautions: [PlanningCheck] { findings.filter { $0.severity == .caution } }
    public var infos: [PlanningCheck] { findings.filter { $0.severity == .info } }
    /// No warnings and no cautions.
    public var isClear: Bool { !findings.contains { $0.severity >= .caution } }
    public func contains(_ kind: PlanningCheck.Kind) -> Bool { findings.contains { $0.kind == kind } }
    public func findings(of kind: PlanningCheck.Kind) -> [PlanningCheck] { findings.filter { $0.kind == kind } }
}

/// Options for `RouteChecker`.
public struct RouteCheckOptions: Codable, Hashable, Sendable {
    /// Legs shorter than this produce an info finding, NM.
    public var minimumLegLengthNM: Double
    /// Consecutive waypoints closer than this are duplicates, NM.
    public var duplicateThresholdNM: Double
    /// Arrivals within this many minutes of sunset produce an info finding.
    public var daylightMarginMinutes: Double
    public var levelAdvisor: CruisingLevelAdvisor
    public var checkSemicircularRule: Bool
    /// QNH for the cruising-level check (flight levels).
    public var qnhHPa: Double

    public init(minimumLegLengthNM: Double = 1.0, duplicateThresholdNM: Double = 0.05, daylightMarginMinutes: Double = 30,
                levelAdvisor: CruisingLevelAdvisor = .brusselsFIR, checkSemicircularRule: Bool = true,
                qnhHPa: Double = VerticalLimit.standardQNH) {
        self.minimumLegLengthNM = minimumLegLengthNM
        self.duplicateThresholdNM = duplicateThresholdNM
        self.daylightMarginMinutes = daylightMarginMinutes
        self.levelAdvisor = levelAdvisor
        self.checkSemicircularRule = checkSemicircularRule
        self.qnhHPa = qnhHPa
    }
}

/// Aggregates the planning results into a list of `PlanningCheck` findings.
/// Every input except the route is optional; checks whose inputs are missing are skipped.
public struct RouteChecker: Sendable {
    public var options: RouteCheckOptions
    public var magneticModel: any MagneticModel

    public init(options: RouteCheckOptions = RouteCheckOptions(), magneticModel: any MagneticModel = MagneticVariation.defaultModel) {
        self.options = options
        self.magneticModel = magneticModel
    }

    public func check(route: Route, aircraft: AircraftProfile? = nil, navLog: NavLog? = nil, fuelPlan: FuelPlan? = nil,
                      verticalProfile: VerticalProfile? = nil, airspaceBriefing: RouteAirspaceBriefing? = nil,
                      daylight: RouteDaylightReport? = nil, airports: [Airport] = [],
                      additionalFindings: [PlanningCheck] = []) -> RouteCheckReport {
        var out: [PlanningCheck] = []
        let geo = PlanningRouteGeometry(route: route)

        // MARK: Structure
        if route.waypoints.count < 2 {
            out.append(PlanningCheck(kind: .routeIncomplete, severity: .warning, title: "Route incomplete",
                                     detail: "A route needs at least a departure and a destination."))
        }
        for (k, leg) in geo.legs.enumerated() {
            let d = geo.legLength(k)
            if d < max(0, options.duplicateThresholdNM) {
                out.append(PlanningCheck(kind: .duplicateWaypoint, severity: .caution,
                                         title: "Duplicate waypoint \(leg.to.label)",
                                         detail: "\(leg.from.label) and \(leg.to.label) are at the same position (\(PlanningFormat.fixed(d, 2)) NM apart).",
                                         legIndex: k, distanceNM: geo.starts[k]))
            } else if d < options.minimumLegLengthNM {
                out.append(PlanningCheck(kind: .shortLeg, severity: .info, title: "Very short leg \(leg.from.label) → \(leg.to.label)",
                                         detail: "Leg of \(PlanningFormat.fixed(d, 2)) NM.", legIndex: k, distanceNM: geo.starts[k]))
            }
        }

        // MARK: Altitudes
        let date = navLog?.departureTime ?? route.plannedDeparture ?? Date()
        let advisor = options.levelAdvisor
        for (k, leg) in geo.legs.enumerated() where geo.legLength(k) >= max(0, options.duplicateThresholdNM) {
            let mc: Double
            if let l = navLog?.legs.first(where: { $0.index == k }) {
                mc = l.magneticCourse
            } else {
                let mid = Geodesy.interpolate(leg.from.coordinate, leg.to.coordinate, fraction: 0.5)
                mc = MagneticVariation.magnetic(fromTrue: leg.trueCourse, at: mid, date: date, model: magneticModel)
            }
            let cruiseFlown = navLog?.legs.first(where: { $0.index == k }).map { $0.cruiseDistanceNM > 0.05 } ?? true
            let alt = leg.altitudeFt
            let label = "\(leg.from.label) → \(leg.to.label)"
            if options.checkSemicircularRule && cruiseFlown {
                let terrain = verticalProfile?.samples.filter { $0.legIndex == k }.compactMap(\.terrainFt).min()
                let ground = terrain ?? min(leg.from.elevationFt ?? 0, leg.to.elevationFt ?? 0)
                let result = advisor.check(altitudeFt: alt, magneticTrack: mc, groundElevationFt: ground, qnhHPa: options.qnhHPa)
                if result.isApplicable, !result.isCompliant {
                    out.append(PlanningCheck(kind: .semicircularRule, severity: .caution,
                                             title: "Semicircular rule: \(label) at \(advisor.displayString(forAltitudeFt: alt))",
                                             detail: result.message, legIndex: k, distanceNM: geo.starts[k]))
                }
            }
            if advisor.isAboveTransitionAltitude(alt) {
                let fl = advisor.displayString(forAltitudeFt: alt)
                let whole = abs(alt / 100 - (alt / 100).rounded()) < 0.01
                out.append(PlanningCheck(kind: .aboveTransitionAltitude, severity: whole ? .info : .caution,
                                         title: "\(label) above the transition altitude",
                                         detail: whole
                                            ? "\(PlanningFormat.int(alt)) ft is above the transition altitude of \(PlanningFormat.int(advisor.transitionAltitudeFt)) ft: fly it as \(fl) on 1013 hPa."
                                            : "\(PlanningFormat.int(alt)) ft is above the transition altitude of \(PlanningFormat.int(advisor.transitionAltitudeFt)) ft and is not a whole flight level: plan a flight level such as \(fl).",
                                         legIndex: k, distanceNM: geo.starts[k]))
            }
            if let ceiling = aircraft?.performance.serviceCeilingFt, ceiling.isFinite, ceiling > 0, alt > ceiling {
                out.append(PlanningCheck(kind: .aboveServiceCeiling, severity: .warning, title: "\(label) above service ceiling",
                                         detail: "\(PlanningFormat.int(alt)) ft exceeds the aircraft's service ceiling of \(PlanningFormat.int(ceiling)) ft.",
                                         legIndex: k, distanceNM: geo.starts[k]))
            }
        }
        if let log = navLog {
            for p in log.verticalPoints where p.kind == .topOfClimb && !p.reachesPlannedAltitude {
                out.append(PlanningCheck(kind: .cruiseAltitudeNotReached, severity: .info, title: "Planned altitude not reached",
                                         detail: "The climb tops out at \(PlanningFormat.int(p.altitudeFt)) ft \(PlanningFormat.fixed(p.distanceFromDepartureNM, 1)) NM from departure before the descent begins.",
                                         legIndex: p.legIndex, distanceNM: p.distanceFromDepartureNM))
            }
            for leg in log.legs where !leg.isFlyable {
                out.append(PlanningCheck(kind: .unflyableWind, severity: .warning, title: "Leg \(leg.title) cannot be flown in this wind",
                                         detail: "Wind \(leg.wind) at \(PlanningFormat.int(leg.altitudeFt)) ft versus TAS \(PlanningFormat.int(leg.trueAirspeedKt)) kt: the course cannot be held or the ground speed is (near) zero.",
                                         legIndex: leg.index, distanceNM: leg.startDistanceNM))
            }
        }

        // MARK: Terrain, obstacles, MSA
        if let profile = verticalProfile {
            for c in profile.conflicts where c.kind != .airspace {
                out.append(PlanningCheck(kind: c.kind == .terrain ? .terrainClearance : .obstacleClearance, severity: .warning,
                                         title: c.kind == .terrain ? "Insufficient terrain clearance" : "Insufficient obstacle clearance",
                                         detail: c.message, legIndex: c.legIndex, distanceNM: c.startDistanceNM, relatedID: c.obstacle?.id))
            }
            for msa in profile.legMSAs where msa.isBelowMSA {
                guard let value = msa.msaFt, geo.legs.indices.contains(msa.legIndex) else { continue }
                let leg = geo.legs[msa.legIndex]
                out.append(PlanningCheck(kind: .belowMinimumSafeAltitude, severity: .caution,
                                         title: "\(leg.from.label) → \(leg.to.label) below MSA",
                                         detail: "Planned \(PlanningFormat.int(msa.plannedAltitudeFt)) ft is below the leg MSA of \(PlanningFormat.int(value)) ft (highest terrain/obstacle in the corridor + margin).",
                                         legIndex: msa.legIndex, distanceNM: geo.starts[msa.legIndex]))
            }
        }

        // MARK: Airspace
        if let briefing = airspaceBriefing {
            for c in briefing.crossings where c.relation.isInside {
                let a = c.airspace
                let s = c.penetrationIntervals.first?.lowerBound ?? c.entryDistanceNM
                let location = "from \(PlanningFormat.fixed(s, 1)) NM (\(a.lower) – \(a.upper))"
                if a.type == .prohibited {
                    out.append(PlanningCheck(kind: .airspaceProhibited, severity: .warning, title: "Enters prohibited area \(a.name)",
                                             detail: "The planned altitude is inside \(a.title) \(location). Flight is prohibited.",
                                             legIndex: c.entryLegIndex, distanceNM: s, relatedID: a.id))
                } else if [.restricted, .tsa, .tra, .danger].contains(a.type) || (a.type.isSpecialUse && a.type != .notam) {
                    let permanent = a.activation.kind == .permanent
                    let kind: PlanningCheck.Kind = a.type == .restricted ? .airspaceRestricted : .airspaceSpecialUse
                    let major = [.restricted, .tsa, .tra, .danger].contains(a.type)
                    out.append(PlanningCheck(kind: kind, severity: permanent && major ? .warning : .caution,
                                             title: "Enters \(a.type.shortLabel) \(a.name)",
                                             detail: "The planned altitude is inside \(a.title) \(location)." + (permanent
                                                ? " The area is active H24."
                                                : " Check activation (\(a.activation.schedule ?? a.activation.kind.rawValue)) before flight."),
                                             legIndex: c.entryLegIndex, distanceNM: s, relatedID: a.id))
                } else if a.type == .notam {
                    out.append(PlanningCheck(kind: .airspaceSpecialUse, severity: .caution, title: "Enters NOTAM area \(a.name)",
                                             detail: "The planned altitude is inside \(a.title) \(location). Read the NOTAM.",
                                             legIndex: c.entryLegIndex, distanceNM: s, relatedID: a.id))
                } else if a.requiresPermission {
                    let freq = a.frequencies.first.map { " Contact \($0.name ?? a.name) on \($0.formatted)." } ?? ""
                    out.append(PlanningCheck(kind: .airspaceClearanceRequired, severity: .caution,
                                             title: "Clearance required: \(a.title)",
                                             detail: "The planned altitude is inside \(a.title) \(location).\(freq)" + (a.activation.needsActivationCheck ? " Check activation (\(a.activation.schedule ?? a.activation.kind.rawValue))." : ""),
                                             legIndex: c.entryLegIndex, distanceNM: s, relatedID: a.id))
                } else if c.isMandatoryZone {
                    out.append(PlanningCheck(kind: .mandatoryZone, severity: .info, title: "\(a.type.shortLabel) \(a.name)",
                                             detail: a.type == .rmz ? "Radio mandatory zone: listen out and report \(location)." : "Transponder mandatory zone \(location).",
                                             legIndex: c.entryLegIndex, distanceNM: s, relatedID: a.id))
                }
            }
        } else if let profile = verticalProfile {
            for c in profile.conflicts where c.kind == .airspace {
                guard let a = c.airspace else { continue }
                let kind: PlanningCheck.Kind = a.type == .prohibited ? .airspaceProhibited
                    : (a.type == .restricted ? .airspaceRestricted : (a.requiresPermission ? .airspaceClearanceRequired : .airspaceSpecialUse))
                out.append(PlanningCheck(kind: kind, severity: a.type == .prohibited || a.type == .restricted ? .warning : .caution,
                                         title: "Enters \(a.title)", detail: c.message, legIndex: c.legIndex,
                                         distanceNM: c.startDistanceNM, relatedID: a.id))
            }
        }

        // MARK: Fuel and endurance
        if let fuel = fuelPlan {
            if !fuel.isSufficient {
                out.append(PlanningCheck(kind: .fuelInsufficient, severity: .warning, title: "Insufficient fuel",
                                         detail: fuel.explanation.first ?? ""))
            }
            if fuel.exceedsCapacity {
                out.append(PlanningCheck(kind: .fuelExceedsCapacity, severity: .warning, title: "Fuel exceeds tank capacity",
                                         detail: "\(PlanningFormat.fixed(fuel.onBoardL, 1)) L on board but the usable capacity is \(PlanningFormat.fixed(fuel.usableCapacityL, 1)) L."))
            }
        }
        if let log = navLog, log.totalTimeSeconds > 0 {
            var endurance: Double?
            if let fuel = fuelPlan, fuel.cruiseFuelLph > 0 {
                endurance = fuel.enduranceSeconds
            } else if let ac = aircraft, ac.performance.cruiseFuelLph > 0 {
                let fuelAtTakeoff = log.fuelAtTakeoffL ?? ac.fuel.usableL
                endurance = fuelAtTakeoff / ac.performance.cruiseFuelLph * 3600
            }
            if let e = endurance, log.totalTimeSeconds > e {
                out.append(PlanningCheck(kind: .enduranceExceeded, severity: .warning, title: "Route longer than endurance",
                                         detail: "Flight time \(PlanningFormat.hmm(log.totalTimeSeconds)) exceeds the fuel endurance of \(PlanningFormat.hmm(e))."))
            }
        }

        // MARK: Daylight
        if let day = daylight {
            for f in day.findings {
                let kind: PlanningCheck.Kind
                switch f.kind {
                case .departureBeforeCivilDawn, .departureAfterCivilDusk: kind = .nightDeparture
                case .arrivalAfterCivilDusk, .arrivalBeforeCivilDawn: kind = .nightArrival
                case .departureBeforeSunrise, .departureAfterSunset, .arrivalAfterSunset: kind = .twilight
                case .smallDaylightMargin: kind = .smallDaylightMargin
                }
                if kind == .smallDaylightMargin, f.minutes >= options.daylightMarginMinutes { continue }
                out.append(PlanningCheck(kind: kind, severity: f.severity, title: Self.daylightTitle(kind), detail: f.message))
            }
        }

        // MARK: Aerodromes
        if let dep = route.departure, let a = RouteAirspaceBriefingBuilder.matchAirport(dep, in: airports), a.type == .closed {
            out.append(PlanningCheck(kind: .departureClosed, severity: .warning, title: "Departure \(a.displayIdent) is closed",
                                     detail: a.remarks ?? "The aerodrome is marked closed.", relatedID: a.id))
        }
        if let dest = route.destination, let a = RouteAirspaceBriefingBuilder.matchAirport(dest, in: airports) {
            if a.type == .closed {
                out.append(PlanningCheck(kind: .destinationClosed, severity: .warning, title: "Destination \(a.displayIdent) is closed",
                                         detail: a.remarks ?? "The aerodrome is marked closed.", distanceNM: geo.totalDistanceNM, relatedID: a.id))
            }
            if a.ppr {
                out.append(PlanningCheck(kind: .destinationPPR, severity: .caution, title: "PPR at \(a.displayIdent)",
                                         detail: "Prior permission is required at \(a.name)" + (a.phone.map { " (\($0))" } ?? "") + ".",
                                         distanceNM: geo.totalDistanceNM, relatedID: a.id))
            }
            if a.type.isMilitary {
                out.append(PlanningCheck(kind: .destinationMilitary, severity: .caution, title: "\(a.displayIdent) is a military aerodrome",
                                         detail: "Civil use normally requires prior permission; check the AIP.",
                                         distanceNM: geo.totalDistanceNM, relatedID: a.id))
            }
        }
        for alt in route.alternates {
            if let a = RouteAirspaceBriefingBuilder.matchAirport(alt, in: airports), a.type == .closed {
                out.append(PlanningCheck(kind: .alternateClosed, severity: .caution, title: "Alternate \(a.displayIdent) is closed",
                                         detail: a.remarks ?? "The aerodrome is marked closed.", relatedID: a.id))
            }
        }

        out.append(contentsOf: additionalFindings)
        // Remove exact duplicates (same id).
        var seen = Set<String>()
        out = out.filter { seen.insert($0.id).inserted }
        return RouteCheckReport(findings: out)
    }

    private static func daylightTitle(_ kind: PlanningCheck.Kind) -> String {
        switch kind {
        case .nightDeparture: "Departure in EASA night"
        case .nightArrival: "Arrival in EASA night"
        case .twilight: "Flight in civil twilight"
        default: "Little daylight margin"
        }
    }
}
