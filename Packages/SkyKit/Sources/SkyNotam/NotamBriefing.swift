import Foundation
import SkyCore

/// What to brief: route corridor, altitudes, time window and aerodromes.
public struct NotamBriefingRequest: Hashable, Sendable {
    /// The planned route; nil for an aerodrome-only briefing.
    public var route: Route?
    /// Half-width of the corridor around the route centre-line, NM.
    public var corridorHalfWidthNM: Double
    /// Fixed altitude band to brief (ft AMSL / FL). Nil: use the route's leg
    /// altitudes. Either way the first and last legs (and legs to alternates) are
    /// briefed down to the ground, because the aircraft climbs out of and descends
    /// into the aerodromes through every lower level.
    public var altitudeBand: VerticalBand?
    /// Added above and below the flight altitudes when testing NOTAM vertical limits.
    public var verticalMarginFt: Double
    /// Start of the time window (UTC).
    public var start: Date
    /// End of the time window (UTC).
    public var end: Date
    /// Aerodromes of interest (ICAO). Empty: departure, destination and alternates of `route`.
    public var aerodromes: [String]
    /// FIRs whose FIR-wide NOTAMs are included (default Brussels FIR).
    public var firs: [String]
    /// Include NOTAMs whose Q-line traffic is IFR only.
    public var includeIFROnly: Bool
    /// Include checklist NOTAMs (QKKKK).
    public var includeChecklists: Bool
    /// Also brief the legs from the destination to each alternate.
    public var includeAlternateLegs: Bool
    /// Terrain elevation assumed under AGL upper limits (conservative; Belgium's highest
    /// point, Signal de Botrange, is about 2277 ft).
    public var maxTerrainElevationFt: Double

    public init(route: Route?, start: Date, end: Date, corridorHalfWidthNM: Double = 10,
                altitudeBand: VerticalBand? = nil, verticalMarginFt: Double = 1000, aerodromes: [String] = [],
                firs: [String] = ["EBBU"], includeIFROnly: Bool = false, includeChecklists: Bool = false,
                includeAlternateLegs: Bool = true, maxTerrainElevationFt: Double = 2300) {
        self.route = route
        self.start = min(start, end)
        self.end = max(start, end)
        self.corridorHalfWidthNM = max(0, corridorHalfWidthNM)
        self.altitudeBand = altitudeBand
        self.verticalMarginFt = max(0, verticalMarginFt)
        self.aerodromes = aerodromes
        self.firs = firs
        self.includeIFROnly = includeIFROnly
        self.includeChecklists = includeChecklists
        self.includeAlternateLegs = includeAlternateLegs
        self.maxTerrainElevationFt = maxTerrainElevationFt
    }

    /// A request for a route flown from `departure` for `duration` seconds, with a
    /// margin before and after (default 1 h each side).
    public static func forRoute(_ route: Route, departure: Date, duration: TimeInterval,
                                margin: TimeInterval = 3600, corridorHalfWidthNM: Double = 10) -> NotamBriefingRequest {
        NotamBriefingRequest(route: route, start: departure.addingTimeInterval(-margin),
                             end: departure.addingTimeInterval(max(0, duration) + margin), corridorHalfWidthNM: corridorHalfWidthNM)
    }

    /// Aerodromes with their role: explicit list, else from the route.
    var aerodromeRoles: [(icao: String, role: NotamBriefingItem.AerodromeRole)] {
        var out: [(String, NotamBriefingItem.AerodromeRole)] = []
        func add(_ code: String?, _ role: NotamBriefingItem.AerodromeRole) {
            guard let c = code?.uppercased(), c.count == 4, c.allSatisfy(\.isNotamAlphanumeric), !out.contains(where: { $0.0 == c }) else { return }
            out.append((c, role))
        }
        let routeDep = route?.departure.flatMap(Self.icao)
        let routeDest = route?.destination.flatMap(Self.icao)
        let routeAlts = route?.alternates.compactMap(Self.icao) ?? []
        if aerodromes.isEmpty {
            add(routeDep, .departure)
            add(routeDest, .destination)
            routeAlts.forEach { add($0, .alternate) }
            // Aerodromes used as intermediate waypoints (touch-and-go, overhead joins).
            route?.waypoints.dropFirst().dropLast().compactMap(Self.icao).forEach { add($0, .other) }
        } else {
            for a in aerodromes {
                let u = a.uppercased()
                let role: NotamBriefingItem.AerodromeRole = u == routeDep ? .departure : u == routeDest ? .destination
                    : routeAlts.contains(u) ? .alternate : .other
                add(u, role)
            }
        }
        return out
    }

    static func icao(_ w: RouteWaypoint) -> String? {
        guard w.kind == .airport, let id = w.identifier?.uppercased(), id.count == 4 else { return nil }
        return id
    }
}

/// One NOTAM in a briefing, with why it was included.
public struct NotamBriefingItem: Identifiable, Hashable, Sendable {
    /// Why an aerodrome is part of the briefing.
    public enum AerodromeRole: String, Codable, Sendable, CaseIterable {
        case departure, destination, alternate, other

        public var displayName: String {
            switch self {
            case .departure: "Departure"
            case .destination: "Destination"
            case .alternate: "Alternate"
            case .other: "Aerodrome"
            }
        }
    }

    /// Why the NOTAM was included.
    public enum Relevance: Hashable, Sendable {
        /// Item A names an aerodrome of interest.
        case aerodrome(icao: String, role: AerodromeRole)
        /// The NOTAM area lies within the corridor around the route.
        case enRoute(distanceFromRouteNM: Double, alongRouteNM: Double)
        /// FIR-wide NOTAM without specific geometry.
        case firWide(fir: String)

        /// "EBAW (departure)", "En route · 2.3 NM from track at 14 NM", "FIR-wide EBBU".
        public var displayText: String {
            switch self {
            case .aerodrome(let icao, let role): return "\(icao) (\(role.displayName.lowercased()))"
            case .enRoute(let d, let along):
                let dist = d < 0.05 ? "on track" : String(format: "%.1f NM from track", d)
                return "En route · \(dist) at \(Int(along.rounded())) NM"
            case .firWide(let fir): return "FIR-wide \(fir)"
            }
        }
    }

    public var id: String { notam.id }
    public var notam: Notam
    /// Why it is in the briefing.
    public var relevance: Relevance
    public var category: NotamCategory
    /// Periods within the briefing window during which the NOTAM is (possibly) in force.
    public var activePeriods: [DateInterval]
    /// True when item D could not be interpreted (the whole validity is assumed active).
    public var scheduleNotInterpreted: Bool

    public init(notam: Notam, relevance: Relevance, category: NotamCategory, activePeriods: [DateInterval],
                scheduleNotInterpreted: Bool) {
        self.notam = notam
        self.relevance = relevance
        self.category = category
        self.activePeriods = activePeriods
        self.scheduleNotInterpreted = scheduleNotInterpreted
    }
}

/// The filtered, de-duplicated and sorted NOTAM briefing for a flight.
public struct NotamBriefing: Hashable, Sendable {
    /// Why a NOTAM was left out.
    public enum ExclusionReason: String, Codable, Sendable, CaseIterable {
        case cancellation, superseded, duplicate, checklist, ifrOnly, outsideTimeWindow, outsideCorridor, outsideAltitudeBand

        public var displayName: String {
            switch self {
            case .cancellation: "Cancellation message"
            case .superseded: "Replaced or cancelled"
            case .duplicate: "Duplicate"
            case .checklist: "Checklist"
            case .ifrOnly: "IFR only"
            case .outsideTimeWindow: "Not in force during the flight"
            case .outsideCorridor: "Away from the route"
            case .outsideAltitudeBand: "Outside the altitude band"
            }
        }
    }

    /// A NOTAM left out of the briefing and the reason.
    public struct Exclusion: Hashable, Sendable {
        public var notamID: String
        public var reason: ExclusionReason
    }

    /// A UI section: one per aerodrome, then en route, then FIR-wide.
    public struct Section: Identifiable, Hashable, Sendable {
        /// What the section groups.
        public enum Kind: Hashable, Sendable {
            case aerodrome(icao: String, role: NotamBriefingItem.AerodromeRole)
            case enRoute
            case firWide
        }
        public var id: String { title }
        public var kind: Kind
        /// "EBAW · Departure", "En route", "FIR-wide".
        public var title: String
        public var items: [NotamBriefingItem]
    }

    /// The request the briefing was built for.
    public var request: NotamBriefingRequest
    /// Included NOTAMs: aerodromes (in request order), en route (along the route), FIR-wide.
    public var items: [NotamBriefingItem]
    /// NOTAMs left out, with the reason (for "12 NOTAMs hidden" style UI).
    public var exclusions: [Exclusion]

    /// Items grouped for display (empty sections omitted).
    public var sections: [Section] {
        var out: [Section] = []
        for (icao, role) in request.aerodromeRoles {
            let its = items.filter { if case .aerodrome(let i, _) = $0.relevance { return i == icao }; return false }
            if !its.isEmpty { out.append(Section(kind: .aerodrome(icao: icao, role: role), title: "\(icao) · \(role.displayName)", items: its)) }
        }
        let en = items.filter { if case .enRoute = $0.relevance { return true }; return false }
        if !en.isEmpty { out.append(Section(kind: .enRoute, title: "En route", items: en)) }
        let fir = items.filter { if case .firWide = $0.relevance { return true }; return false }
        if !fir.isEmpty { out.append(Section(kind: .firWide, title: "FIR-wide", items: fir)) }
        return out
    }

    /// Number of excluded NOTAMs per reason.
    public var exclusionCounts: [ExclusionReason: Int] {
        exclusions.reduce(into: [:]) { $0[$1.reason, default: 0] += 1 }
    }

    // MARK: - Building

    /// Builds the briefing from every NOTAM available (several FIRs/sources may be mixed).
    public static func build(from notams: [Notam], request: NotamBriefingRequest) -> NotamBriefing {
        var exclusions: [Exclusion] = []
        let (current, removed) = removingSuperseded(notams)
        exclusions += removed

        let roles = request.aerodromeRoles
        let path = routePath(request)
        let legs = flightLegs(request)
        let firSet = Set(request.firs.map { $0.uppercased() })

        var ranked: [(item: NotamBriefingItem, key: SortKey)] = []
        for n in current {
            if n.isChecklist && !request.includeChecklists { exclusions.append(.init(notamID: n.id, reason: .checklist)); continue }
            if n.isIFROnly && !request.includeIFROnly { exclusions.append(.init(notamID: n.id, reason: .ifrOnly)); continue }
            let periods = n.activePeriods(from: request.start, to: request.end)
            if periods.isEmpty { exclusions.append(.init(notamID: n.id, reason: .outsideTimeWindow)); continue }
            let category = n.category
            let notInterpreted = n.hasUninterpretedSchedule

            // 1. Aerodromes of interest.
            if let idx = roles.firstIndex(where: { n.locations.contains($0.icao) }) {
                let r = roles[idx]
                let item = NotamBriefingItem(notam: n, relevance: .aerodrome(icao: r.icao, role: r.role), category: category,
                                             activePeriods: periods, scheduleNotInterpreted: notInterpreted)
                ranked.append((item, SortKey(group: 0, primary: Double(idx), category: category, start: n.validFrom)))
                continue
            }

            let scope = n.qLine?.scope ?? []
            let aerodromeOnly = scope == [.aerodrome] && ![.airspaceWarnings, .obstacles].contains(category)
            let areas = n.areas

            // 2. En route: geometry within the corridor and the altitude band.
            if !areas.isEmpty {
                guard !aerodromeOnly, !path.isEmpty else { exclusions.append(.init(notamID: n.id, reason: .outsideCorridor)); continue }
                guard let hit = closestApproach(areas: areas, legs: legs, path: path), hit.distance <= request.corridorHalfWidthNM else {
                    exclusions.append(.init(notamID: n.id, reason: .outsideCorridor)); continue
                }
                let nearbyLegs = legs.filter { leg in areas.contains { $0.distanceNM(toSegmentFrom: leg.from, to: leg.to) <= request.corridorHalfWidthNM } }
                guard verticallyRelevant(n, legs: nearbyLegs.isEmpty ? legs : nearbyLegs, request: request) else {
                    exclusions.append(.init(notamID: n.id, reason: .outsideAltitudeBand)); continue
                }
                let item = NotamBriefingItem(notam: n, relevance: .enRoute(distanceFromRouteNM: hit.distance, alongRouteNM: hit.along),
                                             category: category, activePeriods: periods, scheduleNotInterpreted: notInterpreted)
                ranked.append((item, SortKey(group: 1, primary: hit.along, category: category, start: n.validFrom)))
                continue
            }

            // 3. FIR-wide NOTAMs without geometry.
            let firs = ([n.qLine?.fir] + n.locations.map { Optional($0) }).compactMap { $0?.uppercased() }
            if !aerodromeOnly, let fir = firs.first(where: firSet.contains) {
                guard verticallyRelevant(n, legs: legs, request: request) else {
                    exclusions.append(.init(notamID: n.id, reason: .outsideAltitudeBand)); continue
                }
                let item = NotamBriefingItem(notam: n, relevance: .firWide(fir: fir), category: category,
                                             activePeriods: periods, scheduleNotInterpreted: notInterpreted)
                ranked.append((item, SortKey(group: 2, primary: 0, category: category, start: n.validFrom)))
                continue
            }
            exclusions.append(.init(notamID: n.id, reason: .outsideCorridor))
        }
        ranked.sort { $0.key < $1.key }
        return NotamBriefing(request: request, items: ranked.map(\.item), exclusions: exclusions)
    }

    /// Removes NOTAMC messages, NOTAMs replaced or cancelled by another NOTAM in
    /// the list, and duplicates (same issuer and number). Order is preserved.
    public static func currentNotams(_ notams: [Notam]) -> [Notam] { removingSuperseded(notams).current }

    static func removingSuperseded(_ notams: [Notam]) -> (current: [Notam], removed: [Exclusion]) {
        var removed: [Exclusion] = []
        let replacing = notams.filter { $0.kind != .new && $0.referencedIdentifier != nil }
        var seen: [String: Int] = [:]
        var current: [Notam] = []
        for n in notams {
            if n.kind == .cancel { removed.append(.init(notamID: n.id, reason: .cancellation)); continue }
            if replacing.contains(where: { $0.references(n) }) { removed.append(.init(notamID: n.id, reason: .superseded)); continue }
            if let idx = seen[n.id] {
                // Keep the copy that parsed most cleanly.
                if n.parseIssues.count < current[idx].parseIssues.count { current[idx] = n }
                removed.append(.init(notamID: n.id, reason: .duplicate))
                continue
            }
            seen[n.id] = current.count
            current.append(n)
        }
        return (current, removed)
    }

    // MARK: - Geometry helpers

    struct Leg { var from: Coordinate; var to: Coordinate; var lowerFt: Double; var upperFt: Double; var startDistanceNM: Double }

    struct SortKey: Comparable {
        var group: Int
        var primary: Double
        var category: NotamCategory
        var start: Date?
        static func < (a: SortKey, b: SortKey) -> Bool {
            if a.group != b.group { return a.group < b.group }
            if a.primary != b.primary { return a.primary < b.primary }
            if a.category != b.category { return a.category < b.category }
            return (a.start ?? .distantPast) < (b.start ?? .distantPast)
        }
    }

    static func routePath(_ request: NotamBriefingRequest) -> [Coordinate] {
        guard let r = request.route else { return [] }
        return r.waypoints.map(\.coordinate)
    }

    /// Route legs with the altitude band flown on each (and legs to the alternates).
    static func flightLegs(_ request: NotamBriefingRequest) -> [Leg] {
        guard let route = request.route, let firstPoint = route.waypoints.first else { return [] }
        let margin = request.verticalMarginFt
        func band(_ altitude: Double, fromGround: Bool) -> (Double, Double) {
            if let b = request.altitudeBand {
                let lo = b.lower.altitudeFt(groundElevationFt: 0), hi = b.upper.altitudeFt(groundElevationFt: request.maxTerrainElevationFt)
                return (fromGround ? 0 : max(0, lo - margin), hi + margin)
            }
            return (fromGround ? 0 : max(0, altitude - margin), altitude + margin)
        }
        let routeLegs = route.legs
        var out: [Leg] = []
        var distance = 0.0
        if routeLegs.isEmpty {
            let (lo, hi) = band(route.cruiseAltitudeFt, fromGround: true)
            out.append(Leg(from: firstPoint.coordinate, to: firstPoint.coordinate, lowerFt: lo, upperFt: hi, startDistanceNM: 0))
        }
        for leg in routeLegs {
            let terminal = leg.index == 0 || leg.index == routeLegs.count - 1
            let (lo, hi) = band(leg.altitudeFt, fromGround: terminal)
            out.append(Leg(from: leg.from.coordinate, to: leg.to.coordinate, lowerFt: lo, upperFt: hi, startDistanceNM: distance))
            distance += leg.distanceNM
        }
        if request.includeAlternateLegs, let dest = route.destination {
            for alt in route.alternates {
                let (lo, hi) = band(route.cruiseAltitudeFt, fromGround: true)
                out.append(Leg(from: dest.coordinate, to: alt.coordinate, lowerFt: lo, upperFt: hi, startDistanceNM: distance))
            }
        }
        return out
    }

    /// Closest distance from the areas to the flight path and where along the route it is.
    static func closestApproach(areas: [NotamArea], legs: [Leg], path: [Coordinate]) -> (distance: Double, along: Double)? {
        var best: (Double, Double)?
        for leg in legs {
            for a in areas {
                let d = a.distanceNM(toSegmentFrom: leg.from, to: leg.to)
                guard best.map({ d < $0.0 }) ?? true else { continue }
                let legLength = Geodesy.distanceNM(leg.from, leg.to)
                let foot = legLength > 1e-6 ? Geodesy.closestPointOnSegment(a.center, leg.from, leg.to).fraction * legLength : 0
                best = (d, leg.startDistanceNM + foot)
            }
        }
        if best == nil, let p = path.first {
            let d = areas.map { $0.distanceNM(from: p) }.min() ?? .infinity
            best = (d, 0)
        }
        return best
    }

    /// True when the NOTAM's vertical band overlaps the band flown on any of `legs`
    /// (unknown limits count as overlapping).
    static func verticallyRelevant(_ n: Notam, legs: [Leg], request: NotamBriefingRequest) -> Bool {
        guard let band = n.verticalBand else { return true }
        let lo = band.lower.altitudeFt(groundElevationFt: 0)
        let hi = band.upper.altitudeFt(groundElevationFt: request.maxTerrainElevationFt)
        if legs.isEmpty {
            guard let b = request.altitudeBand else { return true }
            let flo = max(0, b.lower.altitudeFt(groundElevationFt: 0) - request.verticalMarginFt)
            let fhi = b.upper.altitudeFt(groundElevationFt: request.maxTerrainElevationFt) + request.verticalMarginFt
            return lo <= fhi && hi >= flo
        }
        return legs.contains { lo <= $0.upperFt && hi >= $0.lowerFt }
    }
}
