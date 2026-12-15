import Foundation

/// A point of a planned route.
public struct RouteWaypoint: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case airport, navaid, reportingPoint, userWaypoint, coordinate
    }

    public var id: UUID
    /// Display name ("Antwerp", "HUL", "VRP N", "50°54'N 004°29'E").
    public var name: String
    /// Database identifier: ICAO code, navaid ident, VRP ident.
    public var identifier: String?
    public var kind: Kind
    public var coordinate: Coordinate
    /// The id of the referenced database object (Airport.id, Navaid.id, …).
    public var referenceID: String?
    /// Planned altitude (ft AMSL) for the leg that STARTS at this waypoint.
    /// nil means "use the route's cruise altitude".
    public var legAltitudeFt: Double?
    /// Optional elevation of the point (airports) — used for climb/descent planning.
    public var elevationFt: Double?
    public var notes: String?

    public init(id: UUID = UUID(), name: String, identifier: String? = nil, kind: Kind, coordinate: Coordinate,
                referenceID: String? = nil, legAltitudeFt: Double? = nil, elevationFt: Double? = nil, notes: String? = nil) {
        self.id = id
        self.name = name
        self.identifier = identifier
        self.kind = kind
        self.coordinate = coordinate
        self.referenceID = referenceID
        self.legAltitudeFt = legAltitudeFt
        self.elevationFt = elevationFt
        self.notes = notes
    }

    /// Short label for the map and nav log: identifier if present, else name.
    public var label: String { identifier ?? name }

    public static func airport(_ a: Airport) -> RouteWaypoint {
        RouteWaypoint(name: a.name, identifier: a.icao, kind: .airport, coordinate: a.coordinate,
                      referenceID: a.id, elevationFt: a.elevationFt)
    }
    public static func navaid(_ n: Navaid) -> RouteWaypoint {
        RouteWaypoint(name: n.name, identifier: n.ident, kind: .navaid, coordinate: n.coordinate,
                      referenceID: n.id, elevationFt: n.elevationFt)
    }
    public static func reportingPoint(_ p: ReportingPoint) -> RouteWaypoint {
        RouteWaypoint(name: p.name, identifier: p.ident, kind: .reportingPoint, coordinate: p.coordinate, referenceID: p.id)
    }
    public static func user(_ w: UserWaypoint) -> RouteWaypoint {
        RouteWaypoint(name: w.name, kind: .userWaypoint, coordinate: w.coordinate, referenceID: w.id.uuidString,
                      elevationFt: w.elevationFt)
    }
}

/// Pure geometry of one leg (no wind, no aircraft).
public struct RouteLeg: Hashable, Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var from: RouteWaypoint
    public var to: RouteWaypoint
    /// Initial great-circle true course.
    public var trueCourse: Double
    public var distanceNM: Double
    /// Planned altitude for this leg, ft AMSL.
    public var altitudeFt: Double

    public init(index: Int, from: RouteWaypoint, to: RouteWaypoint, trueCourse: Double, distanceNM: Double, altitudeFt: Double) {
        self.index = index
        self.from = from
        self.to = to
        self.trueCourse = trueCourse
        self.distanceNM = distanceNM
        self.altitudeFt = altitudeFt
    }
}

/// A planned VFR route.
public struct Route: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Departure first, destination last.
    public var waypoints: [RouteWaypoint]
    /// Default cruise altitude (ft AMSL) for legs without their own altitude.
    public var cruiseAltitudeFt: Double
    /// Alternate aerodromes.
    public var alternates: [RouteWaypoint]
    public var aircraftID: UUID?
    public var plannedDeparture: Date?
    public var notes: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), name: String = "", waypoints: [RouteWaypoint] = [], cruiseAltitudeFt: Double = 2500,
                alternates: [RouteWaypoint] = [], aircraftID: UUID? = nil, plannedDeparture: Date? = nil,
                notes: String? = nil, createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.waypoints = waypoints
        self.cruiseAltitudeFt = cruiseAltitudeFt
        self.alternates = alternates
        self.aircraftID = aircraftID
        self.plannedDeparture = plannedDeparture
        self.notes = notes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var departure: RouteWaypoint? { waypoints.first }
    public var destination: RouteWaypoint? { waypoints.count > 1 ? waypoints.last : nil }

    /// "EBAW – EBKT" style title, falling back to `name`.
    public var title: String {
        if !name.isEmpty { return name }
        guard let d = departure, let a = destination else { return departure?.label ?? "New route" }
        return "\(d.label) – \(a.label)"
    }

    /// Altitude flown on the leg that starts at waypoint `index`.
    public func altitude(forLegStartingAt index: Int) -> Double {
        guard waypoints.indices.contains(index) else { return cruiseAltitudeFt }
        return waypoints[index].legAltitudeFt ?? cruiseAltitudeFt
    }

    public var legs: [RouteLeg] {
        guard waypoints.count >= 2 else { return [] }
        return (0..<(waypoints.count - 1)).map { i in
            let a = waypoints[i], b = waypoints[i + 1]
            return RouteLeg(index: i, from: a, to: b,
                            trueCourse: Geodesy.initialBearing(a.coordinate, b.coordinate),
                            distanceNM: Geodesy.distanceNM(a.coordinate, b.coordinate),
                            altitudeFt: altitude(forLegStartingAt: i))
        }
    }

    public var totalDistanceNM: Double { legs.reduce(0) { $0 + $1.distanceNM } }

    public var boundingBox: BoundingBox? { BoundingBox(containing: (waypoints + alternates).map(\.coordinate)) }

    /// Inserts a waypoint into the leg closest to `coordinate` (rubber-banding).
    /// Returns the index at which it was inserted.
    @discardableResult
    public mutating func insertIntoNearestLeg(_ waypoint: RouteWaypoint) -> Int {
        guard waypoints.count >= 2 else { waypoints.append(waypoint); return waypoints.count - 1 }
        var best = 0, bestDistance = Double.infinity
        for i in 0..<(waypoints.count - 1) {
            let d = Geodesy.distanceToSegmentNM(waypoint.coordinate, waypoints[i].coordinate, waypoints[i + 1].coordinate)
            if d < bestDistance { bestDistance = d; best = i }
        }
        waypoints.insert(waypoint, at: best + 1)
        updatedAt = Date()
        return best + 1
    }

    /// The route flown backwards (return trip). Leg altitudes are kept per waypoint.
    public func reversed() -> Route {
        var r = self
        r.id = UUID()
        r.waypoints = waypoints.reversed()
        r.name = name.isEmpty ? "" : "\(name) (return)"
        r.createdAt = Date()
        r.updatedAt = Date()
        return r
    }

    /// Point and leg index at a given distance from the departure.
    public func position(atDistanceNM distance: Double) -> (coordinate: Coordinate, legIndex: Int)? {
        let legs = self.legs
        guard !legs.isEmpty else { return waypoints.first.map { ($0.coordinate, 0) } }
        var remaining = max(0, distance)
        for leg in legs {
            if remaining <= leg.distanceNM {
                let f = leg.distanceNM > 0 ? remaining / leg.distanceNM : 0
                return (Geodesy.interpolate(leg.from.coordinate, leg.to.coordinate, fraction: f), leg.index)
            }
            remaining -= leg.distanceNM
        }
        return (legs.last!.to.coordinate, legs.count - 1)
    }
}
