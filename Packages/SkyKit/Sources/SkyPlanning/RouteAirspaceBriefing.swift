import Foundation
import SkyCore

/// Vertical relation between the planned altitude and an airspace.
public enum RouteAirspaceVerticalRelation: Codable, Hashable, Sendable {
    /// The planned altitude is inside the airspace for at least part of the crossing.
    case inside
    /// The planned altitude stays below the lower limit by the given margin.
    case below(byFt: Double)
    /// The planned altitude stays above the upper limit by the given margin.
    case above(byFt: Double)

    public var isInside: Bool { if case .inside = self { return true }; return false }

    /// Vertical margin in ft (0 when inside).
    public var marginFt: Double {
        switch self {
        case .inside: 0
        case .below(let ft), .above(let ft): ft
        }
    }

    /// "Inside", "500 ft below", "300 ft above".
    public var displayText: String {
        switch self {
        case .inside: "Inside"
        case .below(let ft): "\(PlanningFormat.int(ft)) ft below"
        case .above(let ft): "\(PlanningFormat.int(ft)) ft above"
        }
    }
}

/// Side of the route on which an airspace lies.
public enum RouteAirspaceSide: String, Codable, Sendable {
    case left, right
}

/// An airspace the route crosses laterally.
public struct RouteAirspaceCrossing: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(airspace.id)@\(PlanningFormat.fixed(entryDistanceNM, 3))" }
    public var airspace: Airspace
    public var entryDistanceNM: Double
    public var exitDistanceNM: Double
    public var entryCoordinate: Coordinate
    public var exitCoordinate: Coordinate
    public var entryLegIndex: Int
    public var exitLegIndex: Int
    /// The route starts inside (the departure is inside the airspace).
    public var startsInside: Bool
    /// The route ends inside (the destination is inside the airspace).
    public var endsInside: Bool
    /// Lower / upper limit in ft AMSL along the crossing (lowest lower, highest upper).
    public var lowerFt: Double
    public var upperFt: Double
    /// Planned altitude range during the crossing.
    public var plannedAltitudeRange: ClosedRange<Double>
    public var relation: RouteAirspaceVerticalRelation
    /// Distance intervals where the planned altitude is inside.
    public var penetrationIntervals: [ClosedRange<Double>]
    public var estimatedEntryTime: Date?
    public var estimatedExitTime: Date?

    public init(airspace: Airspace, entryDistanceNM: Double, exitDistanceNM: Double, entryCoordinate: Coordinate,
                exitCoordinate: Coordinate, entryLegIndex: Int, exitLegIndex: Int, startsInside: Bool, endsInside: Bool,
                lowerFt: Double, upperFt: Double, plannedAltitudeRange: ClosedRange<Double>,
                relation: RouteAirspaceVerticalRelation, penetrationIntervals: [ClosedRange<Double>],
                estimatedEntryTime: Date? = nil, estimatedExitTime: Date? = nil) {
        self.airspace = airspace
        self.entryDistanceNM = entryDistanceNM
        self.exitDistanceNM = exitDistanceNM
        self.entryCoordinate = entryCoordinate
        self.exitCoordinate = exitCoordinate
        self.entryLegIndex = entryLegIndex
        self.exitLegIndex = exitLegIndex
        self.startsInside = startsInside
        self.endsInside = endsInside
        self.lowerFt = lowerFt
        self.upperFt = upperFt
        self.plannedAltitudeRange = plannedAltitudeRange
        self.relation = relation
        self.penetrationIntervals = penetrationIntervals
        self.estimatedEntryTime = estimatedEntryTime
        self.estimatedExitTime = estimatedExitTime
    }

    public var lengthNM: Double { exitDistanceNM - entryDistanceNM }
    /// VFR flight inside needs a clearance or permission (`Airspace.requiresPermission`).
    public var requiresClearance: Bool { airspace.requiresPermission }
    public var isSpecialUse: Bool { airspace.type.isSpecialUse }
    public var needsActivationCheck: Bool { airspace.activation.needsActivationCheck }
    public var frequencies: [Frequency] { airspace.frequencies }
    public var activation: AirspaceActivation { airspace.activation }
    /// Radio- or transponder-mandatory zone.
    public var isMandatoryZone: Bool { airspace.type == .rmz || airspace.type == .tmz }
    /// "GND – 2500 ft".
    public var limitsText: String { "\(airspace.lower) – \(airspace.upper)" }
}

/// An airspace near the route that is not entered laterally.
public struct RouteAirspaceNearby: Codable, Hashable, Sendable, Identifiable {
    public var id: String { airspace.id }
    public var airspace: Airspace
    /// Shortest lateral distance between the route and the airspace boundary.
    public var lateralDistanceNM: Double
    /// Distance from departure of the point of closest approach.
    public var alongRouteDistanceNM: Double
    public var legIndex: Int
    public var side: RouteAirspaceSide
    public var closestRouteCoordinate: Coordinate
    /// Vertical relation at the point of closest approach.
    public var relation: RouteAirspaceVerticalRelation

    public init(airspace: Airspace, lateralDistanceNM: Double, alongRouteDistanceNM: Double, legIndex: Int,
                side: RouteAirspaceSide, closestRouteCoordinate: Coordinate, relation: RouteAirspaceVerticalRelation) {
        self.airspace = airspace
        self.lateralDistanceNM = lateralDistanceNM
        self.alongRouteDistanceNM = alongRouteDistanceNM
        self.legIndex = legIndex
        self.side = side
        self.closestRouteCoordinate = closestRouteCoordinate
        self.relation = relation
    }
}

/// A radio frequency in the order it will be used along the route.
public struct RouteFrequencyEntry: Codable, Hashable, Sendable, Identifiable {
    public enum Role: String, Codable, CaseIterable, Sendable {
        case departure, enRoute, information, destination, alternate
        public var displayName: String {
            switch self {
            case .departure: "Departure"
            case .enRoute: "En route"
            case .information: "FIS"
            case .destination: "Destination"
            case .alternate: "Alternate"
            }
        }
    }

    public var id: String { "\(role.rawValue)-\(frequency.formatted)-\(stationName)" }
    public var frequency: Frequency
    public var role: Role
    /// Aerodrome ident or airspace name the frequency belongs to.
    public var stationName: String
    /// Distance from departure where the frequency is first needed.
    public var distanceNM: Double

    public init(frequency: Frequency, role: Role, stationName: String, distanceNM: Double) {
        self.frequency = frequency
        self.role = role
        self.stationName = stationName
        self.distanceNM = distanceNM
    }

    /// "Antwerp Tower 119.705" style label.
    public var displayText: String {
        let name = frequency.name ?? "\(stationName) \(frequency.type.rawValue)"
        return "\(name) \(frequency.formatted)"
    }
}

/// Everything the route crosses or skirts, plus frequencies in order of use.
public struct RouteAirspaceBriefing: Codable, Hashable, Sendable {
    /// Lateral crossings sorted along the route.
    public var crossings: [RouteAirspaceCrossing]
    /// Airspaces within the buffer but not entered, sorted along the route.
    public var nearby: [RouteAirspaceNearby]
    /// De-duplicated frequencies in order of use.
    public var frequencies: [RouteFrequencyEntry]

    public init(crossings: [RouteAirspaceCrossing], nearby: [RouteAirspaceNearby], frequencies: [RouteFrequencyEntry]) {
        self.crossings = crossings
        self.nearby = nearby
        self.frequencies = frequencies
    }

    /// Crossings where the planned altitude is inside the airspace.
    public var penetrations: [RouteAirspaceCrossing] { crossings.filter { $0.relation.isInside } }
    /// Penetrations needing a clearance or permission.
    public var clearancesRequired: [RouteAirspaceCrossing] { penetrations.filter(\.requiresClearance) }
}

/// Builds a `RouteAirspaceBriefing`.
public struct RouteAirspaceBriefingBuilder: Sendable {
    /// Lateral buffer for "nearby" airspaces, NM (default 2).
    public var nearbyBufferNM: Double
    /// QNH for flight-level limits (nil = 1013.25 hPa).
    public var qnhHPa: Double?
    /// Include FIR/UIR (and FIS sector) crossings in `crossings`. Their FIS frequencies are listed either way.
    public var includeFIRsInCrossings: Bool

    public init(nearbyBufferNM: Double = 2, qnhHPa: Double? = nil, includeFIRsInCrossings: Bool = true) {
        self.nearbyBufferNM = nearbyBufferNM
        self.qnhHPa = qnhHPa
        self.includeFIRsInCrossings = includeFIRsInCrossings
    }

    /// Builds the briefing.
    /// - Parameters:
    ///   - navLog: when given, its climb/descent profile and times are used; otherwise legs are level.
    ///   - airports: aerodromes used to find departure/destination/alternate frequencies.
    ///   - airportLookup: optional resolver tried before `airports`.
    public func build(route: Route, navLog: NavLog? = nil, airspaces: [Airspace],
                      elevationProvider: (any ElevationProvider)? = nil, airports: [Airport] = [],
                      airportLookup: ((RouteWaypoint) -> Airport?)? = nil) -> RouteAirspaceBriefing {
        let geo = PlanningRouteGeometry(route: route)
        let profile = navLog?.altitudeProfile ?? NavLogAltitudeProfile.flat(route: route)
        let qnh = qnhHPa
        let buffer = max(0, nearbyBufferNM.isFinite ? nearbyBufferNM : 2)
        func terrain(_ c: Coordinate) -> Double? {
            guard let e = elevationProvider?.elevationFt(at: c), e.isFinite else { return nil }
            return e
        }
        func limits(_ airspace: Airspace, grounds: [Double?]) -> (Double, Double) {
            let known = grounds.compactMap { $0 }
            if known.isEmpty {
                return (airspace.lower.altitudeFt(groundElevationFt: nil, qnh: qnh),
                        airspace.upper.altitudeFt(groundElevationFt: nil, qnh: qnh))
            }
            let lows = known.map { airspace.lower.altitudeFt(groundElevationFt: $0, qnh: qnh) }
            let highs = known.map { airspace.upper.altitudeFt(groundElevationFt: $0, qnh: qnh) }
            return (lows.min() ?? 0, highs.max() ?? .infinity)
        }
        func relation(range: ClosedRange<Double>, lower: Double, upper: Double, inside: Bool) -> RouteAirspaceVerticalRelation {
            if inside { return .inside }
            if range.upperBound < lower { return .below(byFt: lower - range.upperBound) }
            if range.lowerBound > upper { return .above(byFt: range.lowerBound - upper) }
            return .inside
        }

        var crossings: [RouteAirspaceCrossing] = []
        var nearby: [RouteAirspaceNearby] = []
        let routeBox = geo.boundingBox
        for airspace in airspaces {
            guard let box = airspace.boundingBox, let rb = routeBox, box.intersects(rb.expanded(byNM: buffer + 0.1)) else { continue }
            let intervals = geo.legs.isEmpty ? [] : VerticalProfileBuilder.routeIntervals(inside: airspace, geometry: geo)
            if !intervals.isEmpty {
                for iv in intervals {
                    let entry = geo.position(atDistanceNM: iv.lowerBound)
                    let exit = geo.position(atDistanceNM: iv.upperBound)
                    var grounds: [Double?] = [terrain(entry.coordinate), terrain(exit.coordinate)]
                    if elevationProvider != nil {
                        let n = max(1, min(500, Int(((iv.upperBound - iv.lowerBound) / 1.0).rounded(.up))))
                        if n >= 2 {
                            for i in 1..<n {
                                let s = iv.lowerBound + (iv.upperBound - iv.lowerBound) * Double(i) / Double(n)
                                grounds.append(terrain(geo.position(atDistanceNM: s).coordinate))
                            }
                        }
                    }
                    let (lower, upper) = limits(airspace, grounds: grounds)
                    let inside = profile.intervals(withinLowerFt: lower, upperFt: upper, fromNM: iv.lowerBound, toNM: iv.upperBound)
                    let range = profile.altitudeRange(fromNM: iv.lowerBound, toNM: iv.upperBound)
                    let rel = relation(range: range, lower: lower, upper: upper, inside: !inside.isEmpty)
                    crossings.append(RouteAirspaceCrossing(
                        airspace: airspace, entryDistanceNM: iv.lowerBound, exitDistanceNM: iv.upperBound,
                        entryCoordinate: entry.coordinate, exitCoordinate: exit.coordinate,
                        entryLegIndex: entry.legIndex,
                        exitLegIndex: geo.legIndex(atDistanceNM: max(iv.lowerBound, iv.upperBound - 1e-9)),
                        startsInside: iv.lowerBound < 1e-6, endsInside: iv.upperBound > geo.totalDistanceNM - 1e-6,
                        lowerFt: lower, upperFt: upper, plannedAltitudeRange: range, relation: rel,
                        penetrationIntervals: inside,
                        estimatedEntryTime: navLog?.eta(atDistanceNM: iv.lowerBound),
                        estimatedExitTime: navLog?.eta(atDistanceNM: iv.upperBound)))
                }
            } else if let near = closestApproach(airspace: airspace, geometry: geo), near.distance <= buffer {
                let s = near.along
                let pos = geo.position(atDistanceNM: s)
                let (lower, upper) = limits(airspace, grounds: [terrain(pos.coordinate)])
                let a = profile.altitude(atDistanceNM: s)
                let rel = relation(range: a...a, lower: lower, upper: upper, inside: a >= lower && a <= upper)
                nearby.append(RouteAirspaceNearby(airspace: airspace, lateralDistanceNM: near.distance,
                                                  alongRouteDistanceNM: s, legIndex: pos.legIndex,
                                                  side: near.side, closestRouteCoordinate: pos.coordinate, relation: rel))
            }
        }
        crossings.sort { $0.entryDistanceNM != $1.entryDistanceNM ? $0.entryDistanceNM < $1.entryDistanceNM : $0.airspace.id < $1.airspace.id }
        nearby.sort { $0.alongRouteDistanceNM != $1.alongRouteDistanceNM ? $0.alongRouteDistanceNM < $1.alongRouteDistanceNM : $0.airspace.id < $1.airspace.id }

        let frequencies = Self.frequencies(route: route, totalDistanceNM: geo.totalDistanceNM, crossings: crossings,
                                           airports: airports, airportLookup: airportLookup)
        let visibleCrossings = includeFIRsInCrossings ? crossings
            : crossings.filter { ![.fir, .uir, .fisSector].contains($0.airspace.type) }
        return RouteAirspaceBriefing(crossings: visibleCrossings, nearby: nearby, frequencies: frequencies)
    }

    // MARK: - Frequencies

    /// Order of aerodrome frequencies for departure (ATIS first, tower last) and arrival.
    static let departureOrder: [FrequencyType] = [.atis, .delivery, .ground, .apron, .tower, .afis, .radio, .unicom, .multicom, .departure, .approach, .information, .radar]
    static let arrivalOrder: [FrequencyType] = [.atis, .approach, .radar, .information, .tower, .afis, .radio, .unicom, .multicom, .ground, .apron]

    static func frequencies(route: Route, totalDistanceNM: Double, crossings: [RouteAirspaceCrossing], airports: [Airport],
                            airportLookup: ((RouteWaypoint) -> Airport?)?) -> [RouteFrequencyEntry] {
        var out: [RouteFrequencyEntry] = []
        var seen = Set<String>()
        func add(_ f: Frequency, _ role: RouteFrequencyEntry.Role, _ station: String, _ s: Double) {
            guard f.mhz.isFinite, f.mhz > 0 else { return }
            let key = f.formatted
            guard !seen.contains(key) else { return }
            seen.insert(key)
            out.append(RouteFrequencyEntry(frequency: f, role: role, stationName: station, distanceNM: s))
        }
        func airport(for w: RouteWaypoint) -> Airport? {
            if let a = airportLookup?(w) { return a }
            return Self.matchAirport(w, in: airports)
        }
        func ordered(_ a: Airport, _ order: [FrequencyType]) -> [Frequency] {
            var result: [Frequency] = []
            for t in order { result += a.frequencies.filter { $0.type == t } }
            result += a.frequencies.filter { f in !order.contains(f.type) && f.type != .emergency && f.type != .volmet }
            return result
        }

        if let dep = route.departure, let a = airport(for: dep) {
            for f in ordered(a, departureOrder) { add(f, .departure, a.displayIdent, 0) }
        }
        // En route: FIS of FIR-type airspace (lateral), ATC of airspaces actually entered.
        for c in crossings {
            let isFIS = [.fir, .uir, .fisSector].contains(c.airspace.type)
            if isFIS {
                for f in c.airspace.frequencies where f.type != .emergency {
                    add(f, .information, c.airspace.name, c.entryDistanceNM)
                }
            } else if c.relation.isInside {
                let s = c.penetrationIntervals.first?.lowerBound ?? c.entryDistanceNM
                for f in c.airspace.frequencies where f.type != .emergency {
                    add(f, .enRoute, c.airspace.name, s)
                }
            }
        }
        if let dest = route.destination, let a = airport(for: dest) {
            for f in ordered(a, arrivalOrder) { add(f, .destination, a.displayIdent, totalDistanceNM) }
        }
        for alt in route.alternates {
            if let a = airport(for: alt), let f = a.primaryFrequency { add(f, .alternate, a.displayIdent, totalDistanceNM) }
        }
        // Keep en-route entries in along-route order while departure stays first and destination last.
        let dep = out.filter { $0.role == .departure }
        let mid = out.filter { $0.role == .enRoute || $0.role == .information }.enumerated()
            .sorted { $0.element.distanceNM != $1.element.distanceNM ? $0.element.distanceNM < $1.element.distanceNM : $0.offset < $1.offset }
            .map(\.element)
        let end = out.filter { $0.role == .destination || $0.role == .alternate }
        return dep + mid + end
    }

    /// Finds the airport a route waypoint refers to: by reference id, ICAO ident, or
    /// (for airport waypoints) the nearest airport within 1 NM.
    public static func matchAirport(_ waypoint: RouteWaypoint, in airports: [Airport]) -> Airport? {
        if let ref = waypoint.referenceID, let a = airports.first(where: { $0.id == ref }) { return a }
        if let ident = waypoint.identifier?.uppercased(), !ident.isEmpty,
           let a = airports.first(where: { $0.icao?.uppercased() == ident }) { return a }
        guard waypoint.kind == .airport else { return nil }
        let near = airports.map { ($0, Geodesy.distanceNM($0.coordinate, waypoint.coordinate)) }
            .filter { $0.1 <= 1.0 }
            .min { $0.1 < $1.1 }
        return near?.0
    }

    // MARK: - Geometry

    /// Closest approach between the route polyline and the airspace boundary.
    /// For non-intersecting planar polylines the minimum is attained at a vertex
    /// of one of them, so vertices of both are tested.
    private func closestApproach(airspace: Airspace, geometry geo: PlanningRouteGeometry) -> (distance: Double, along: Double, side: RouteAirspaceSide)? {
        var best: (distance: Double, along: Double, side: RouteAirspaceSide)?
        for ring in airspace.polygons where ring.count >= 2 {
            // Airspace vertices against route legs.
            for v in ring {
                guard let p = geo.project(v) else { continue }
                if let b = best, b.distance <= p.distanceNM { continue }
                best = (p.distanceNM, p.alongNM, p.crossTrackNM >= 0 ? .right : .left)
            }
            // Route vertices against airspace edges.
            for (i, w) in geo.waypoints.enumerated() {
                let d = PolygonMath.distanceToBoundaryNM(w.coordinate, ring: ring)
                guard d.isFinite else { continue }
                if let b = best, b.distance <= d { continue }
                let along = geo.waypointDistances.indices.contains(i) ? geo.waypointDistances[i] : 0
                var side: RouteAirspaceSide = .right
                if let c = PolygonMath.centroid(ring: ring), let p = geo.project(c) { side = p.crossTrackNM >= 0 ? .right : .left }
                best = (d, along, side)
            }
        }
        return best
    }
}
