import Foundation
import SkyCore

/// Options for `AirspaceAvoidanceRouter`.
///
/// Performance caps: each polygon ring is simplified with Douglas–Peucker
/// (`simplificationToleranceNM`, grown until the ring has at most
/// `maximumVerticesPerRing` vertices) and the tolerance actually used is added to
/// the lateral buffer, so the simplified, buffered obstacle always contains the
/// original airspace plus the requested buffer. At most `maximumPolygons` rings
/// (those nearest the direct track) are used as obstacles; the result is then
/// verified against every avoided airspace and rejected (nil) if it still enters one.
public struct AirspaceAvoidanceOptions: Sendable {
    /// Minimum lateral distance kept from avoided airspace, NM (default 1).
    public var lateralBufferNM: Double
    public var simplificationToleranceNM: Double
    public var maximumVerticesPerRing: Int
    public var maximumPolygons: Int
    /// Initial search margin around the direct track (grown automatically when needed), NM.
    public var searchMarginNM: Double
    /// QNH for flight-level limits (nil = 1013.25 hPa).
    public var qnhHPa: Double?
    /// Ground elevation for AGL/GND limits (nil = 0 ft).
    public var groundElevationFt: Double?
    /// Replaces the default avoidance filter (`AirspaceAvoidanceRouter.shouldAvoid`)
    /// when set. Called only for airspaces whose vertical band contains the altitude
    /// unless `customFilterIgnoresAltitude` is true.
    public var customFilter: (@Sendable (Airspace) -> Bool)?
    public var customFilterIgnoresAltitude: Bool
    /// Airspaces containing the departure or destination are not avoided (you need
    /// their clearance anyway). When false, such a route is impossible (nil).
    public var ignoreAirspacesContainingEndpoints: Bool
    /// Name prefix of the inserted waypoints ("AVD1", "AVD2"…).
    public var waypointNamePrefix: String

    public init(lateralBufferNM: Double = 1, simplificationToleranceNM: Double = 0.25, maximumVerticesPerRing: Int = 24,
                maximumPolygons: Int = 80, searchMarginNM: Double = 20, qnhHPa: Double? = nil,
                groundElevationFt: Double? = nil, customFilter: (@Sendable (Airspace) -> Bool)? = nil,
                customFilterIgnoresAltitude: Bool = false, ignoreAirspacesContainingEndpoints: Bool = true,
                waypointNamePrefix: String = "AVD") {
        self.lateralBufferNM = lateralBufferNM
        self.simplificationToleranceNM = simplificationToleranceNM
        self.maximumVerticesPerRing = maximumVerticesPerRing
        self.maximumPolygons = maximumPolygons
        self.searchMarginNM = searchMarginNM
        self.qnhHPa = qnhHPa
        self.groundElevationFt = groundElevationFt
        self.customFilter = customFilter
        self.customFilterIgnoresAltitude = customFilterIgnoresAltitude
        self.ignoreAirspacesContainingEndpoints = ignoreAirspacesContainingEndpoints
        self.waypointNamePrefix = waypointNamePrefix
    }
}

/// The outcome of an avoidance search.
public struct AirspaceAvoidanceResult: Hashable, Sendable {
    /// The route with the inserted avoidance waypoints.
    public var route: Route
    /// The inserted `.coordinate` waypoints (empty when the direct track is clear).
    public var addedWaypoints: [RouteWaypoint]
    public var distanceNM: Double
    /// Length of the original route (direct between the given points).
    public var originalDistanceNM: Double
    /// Ids of the airspaces treated as obstacles.
    public var avoidedAirspaceIDs: [String]
    /// Ids of airspaces that would have been avoided but contain an end point.
    public var ignoredAirspaceIDs: [String]

    public init(route: Route, addedWaypoints: [RouteWaypoint], distanceNM: Double, originalDistanceNM: Double,
                avoidedAirspaceIDs: [String], ignoredAirspaceIDs: [String]) {
        self.route = route
        self.addedWaypoints = addedWaypoints
        self.distanceNM = distanceNM
        self.originalDistanceNM = originalDistanceNM
        self.avoidedAirspaceIDs = avoidedAirspaceIDs
        self.ignoredAirspaceIDs = ignoredAirspaceIDs
    }

    public var extraDistanceNM: Double { distanceNM - originalDistanceNM }
    public var isUnchanged: Bool { addedWaypoints.isEmpty }
}

/// Finds a short route around airspace at a given altitude: a visibility graph over
/// the outward-offset vertices of the (simplified, buffered) avoided polygons plus
/// the end points, searched with A* (Euclidean heuristic, lazy edge evaluation) in a
/// local equirectangular projection centred between the end points (accurate to
/// well under 1 % within ~150 NM).
public struct AirspaceAvoidanceRouter: Sendable {
    public var options: AirspaceAvoidanceOptions

    public init(options: AirspaceAvoidanceOptions = AirspaceAvoidanceOptions()) {
        self.options = options
    }

    /// Default filter: the airspace's vertical band contains `altitudeFt` and it
    /// requires a clearance/permission or is prohibited, restricted or danger.
    public static func shouldAvoid(_ airspace: Airspace, altitudeFt: Double, groundElevationFt: Double? = nil,
                                   qnhHPa: Double? = nil) -> Bool {
        guard airspace.verticalBand.contains(altitudeFt: altitudeFt, groundElevationFt: groundElevationFt, qnh: qnhHPa) else { return false }
        return airspace.requiresPermission || [.prohibited, .restricted, .danger].contains(airspace.type)
    }

    /// Route between two points at `altitudeFt`. Returns nil when no path exists.
    public func route(from: Coordinate, to: Coordinate, altitudeFt: Double, airspaces: [Airspace]) -> AirspaceAvoidanceResult? {
        route(from: RouteWaypoint(name: "DEP", kind: .coordinate, coordinate: from),
              to: RouteWaypoint(name: "DEST", kind: .coordinate, coordinate: to),
              altitudeFt: altitudeFt, airspaces: airspaces)
    }

    /// Route between two waypoints at `altitudeFt` (the end points keep their identity;
    /// inserted waypoints inherit the leg altitude of `from`, and the returned route's
    /// cruise altitude is `altitudeFt`).
    public func route(from: RouteWaypoint, to: RouteWaypoint, altitudeFt: Double, airspaces: [Airspace]) -> AirspaceAvoidanceResult? {
        guard let leg = solveLeg(from: from.coordinate, to: to.coordinate, altitudeFt: altitudeFt, airspaces: airspaces) else { return nil }
        let added = leg.points.enumerated().map { i, c in
            RouteWaypoint(name: "\(options.waypointNamePrefix)\(i + 1)", kind: .coordinate, coordinate: c,
                          legAltitudeFt: from.legAltitudeFt)
        }
        let route = Route(name: "", waypoints: [from] + added + [to], cruiseAltitudeFt: altitudeFt)
        return AirspaceAvoidanceResult(route: route, addedWaypoints: added, distanceNM: route.totalDistanceNM,
                                       originalDistanceNM: Geodesy.distanceNM(from.coordinate, to.coordinate),
                                       avoidedAirspaceIDs: leg.avoided, ignoredAirspaceIDs: leg.ignored)
    }

    /// Re-routes every leg of `route` around airspace at that leg's planned altitude,
    /// keeping all original waypoints. Returns nil if any leg cannot be solved.
    public func reroute(_ route: Route, airspaces: [Airspace]) -> AirspaceAvoidanceResult? {
        guard route.waypoints.count >= 2 else {
            return AirspaceAvoidanceResult(route: route, addedWaypoints: [], distanceNM: route.totalDistanceNM,
                                           originalDistanceNM: route.totalDistanceNM, avoidedAirspaceIDs: [], ignoredAirspaceIDs: [])
        }
        var waypoints: [RouteWaypoint] = []
        var added: [RouteWaypoint] = []
        var avoided: [String] = [], ignored: [String] = []
        var counter = 0
        for i in 0..<(route.waypoints.count - 1) {
            let a = route.waypoints[i], b = route.waypoints[i + 1]
            let alt = route.altitude(forLegStartingAt: i)
            guard let leg = solveLeg(from: a.coordinate, to: b.coordinate, altitudeFt: alt, airspaces: airspaces) else { return nil }
            waypoints.append(a)
            for c in leg.points {
                counter += 1
                let w = RouteWaypoint(name: "\(options.waypointNamePrefix)\(counter)", kind: .coordinate, coordinate: c,
                                      legAltitudeFt: a.legAltitudeFt)
                waypoints.append(w)
                added.append(w)
            }
            for id in leg.avoided where !avoided.contains(id) { avoided.append(id) }
            for id in leg.ignored where !ignored.contains(id) { ignored.append(id) }
        }
        if let last = route.waypoints.last { waypoints.append(last) }
        var r = route
        r.waypoints = waypoints
        return AirspaceAvoidanceResult(route: r, addedWaypoints: added, distanceNM: r.totalDistanceNM,
                                       originalDistanceNM: route.totalDistanceNM,
                                       avoidedAirspaceIDs: avoided, ignoredAirspaceIDs: ignored)
    }

    // MARK: - Core

    private struct LegSolution {
        var points: [Coordinate]
        var avoided: [String]
        var ignored: [String]
    }

    private struct PlanarObstacle {
        var airspaceID: String
        var points: [PlanePoint]
        var minX: Double, minY: Double, maxX: Double, maxY: Double
        /// Required clearance (lateral buffer + simplification tolerance).
        var buffer: Double
        var relaxStart = false
        var relaxGoal = false
    }

    private func isAvoided(_ a: Airspace, altitudeFt: Double) -> Bool {
        if let filter = options.customFilter {
            if options.customFilterIgnoresAltitude { return filter(a) }
            return a.verticalBand.contains(altitudeFt: altitudeFt, groundElevationFt: options.groundElevationFt, qnh: options.qnhHPa) && filter(a)
        }
        return Self.shouldAvoid(a, altitudeFt: altitudeFt, groundElevationFt: options.groundElevationFt, qnhHPa: options.qnhHPa)
    }

    private func solveLeg(from: Coordinate, to: Coordinate, altitudeFt: Double, airspaces: [Airspace]) -> LegSolution? {
        guard from.isValid, to.isValid, altitudeFt.isFinite else { return nil }
        var avoid: [Airspace] = []
        var ignored: [String] = []
        for a in airspaces where !a.polygons.isEmpty && isAvoided(a, altitudeFt: altitudeFt) {
            if a.contains(from) || a.contains(to) {
                if options.ignoreAirspacesContainingEndpoints { ignored.append(a.id); continue }
                return nil
            }
            avoid.append(a)
        }
        let direct = Geodesy.distanceNM(from, to)
        let clearance = max(0, options.lateralBufferNM.isFinite ? options.lateralBufferNM : 1)
            + max(0, options.simplificationToleranceNM) * 8 + 1
        let near = BoundingBox(containing: [from, to])?.expanded(byNM: clearance)
        let relevant = avoid.filter { a in a.boundingBox.map { b in near.map { $0.intersects(b) } ?? true } ?? false }
        if relevant.isEmpty || direct < 1e-6 {
            return LegSolution(points: [], avoided: avoid.map(\.id), ignored: ignored)
        }
        var margin = max(options.searchMarginNM.isFinite ? options.searchMarginNM : 20, direct * 0.25, 5)
        for _ in 0..<4 {
            guard let base = BoundingBox(containing: [from, to]) else { return nil }
            let region = base.expanded(byNM: margin)
            let inRegion = avoid.filter { $0.boundingBox.map { region.intersects($0) } ?? false }
            let search = searchPath(from: from, to: to, airspaces: inRegion)
            guard let found = search.path else { return nil }
            if pathIsClear([from] + found + [to], avoid: avoid) {
                return LegSolution(points: found, avoided: avoid.map(\.id), ignored: ignored)
            }
            // Blocked by an airspace dropped by the polygon cap: give up (documented).
            if search.capped || inRegion.count == avoid.count { return nil }
            // Blocked by something outside the search region: widen it.
            margin *= 2
        }
        return nil
    }

    /// Verifies a geodesic polyline against the original (unsimplified) airspace polygons.
    private func pathIsClear(_ points: [Coordinate], avoid: [Airspace]) -> Bool {
        guard points.count >= 2 else { return true }
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            guard let legBox = BoundingBox(containing: [a, b])?.expanded(byNM: 0.2) else { continue }
            for airspace in avoid {
                guard let box = airspace.boundingBox, box.intersects(legBox) else { continue }
                for ring in airspace.polygons where ring.count >= 3 {
                    if !PolygonMath.insideIntervals(ring: ring, from: a, to: b).filter({ $0.upperBound - $0.lowerBound > 1e-9 }).isEmpty {
                        return false
                    }
                }
            }
        }
        return true
    }

    private func searchPath(from: Coordinate, to: Coordinate, airspaces: [Airspace]) -> (path: [Coordinate]?, capped: Bool) {
        let mid = Geodesy.interpolate(from, to, fraction: 0.5)
        let proj = LocalProjection(origin: mid)
        let start = proj.project(from), goal = proj.project(to)
        let lateral = max(0, options.lateralBufferNM.isFinite ? options.lateralBufferNM : 1)

        // Build planar obstacles.
        var obstacles: [PlanarObstacle] = []
        for a in airspaces {
            for ring in a.polygons where ring.count >= 3 {
                var pts: [PlanePoint] = []
                for c in ring where c.isValid {
                    let p = proj.project(c)
                    if let last = pts.last, PlanarGeometry.distance(last, p) < 1e-9 { continue }
                    pts.append(p)
                }
                if pts.count >= 2, let f = pts.first, let l = pts.last, PlanarGeometry.distance(f, l) < 1e-9 { pts.removeLast() }
                guard pts.count >= 3 else { continue }
                if PlanarGeometry.signedArea(pts) < 0 { pts.reverse() }
                let simplified = PlanarGeometry.simplifyRing(pts, tolerance: max(0, options.simplificationToleranceNM),
                                                             maxVertices: options.maximumVerticesPerRing)
                var ringPts = simplified.ring
                if PlanarGeometry.signedArea(ringPts) < 0 { ringPts.reverse() }
                let xs = ringPts.map(\.x), ys = ringPts.map(\.y)
                obstacles.append(PlanarObstacle(airspaceID: a.id, points: ringPts,
                                                minX: xs.min() ?? 0, minY: ys.min() ?? 0, maxX: xs.max() ?? 0, maxY: ys.max() ?? 0,
                                                buffer: lateral + simplified.tolerance))
            }
        }
        var capped = false
        let maxPolys = max(1, options.maximumPolygons)
        if obstacles.count > maxPolys {
            capped = true
            func dist(_ o: PlanarObstacle) -> Double {
                let c = PlanePoint(x: (o.minX + o.maxX) / 2, y: (o.minY + o.maxY) / 2)
                return PlanarGeometry.pointSegmentDistance(c, start, goal)
            }
            obstacles = Array(obstacles.sorted { dist($0) < dist($1) }.prefix(maxPolys))
        }
        // End points closer than the buffer: allow segments from that end point to graze it.
        for i in obstacles.indices {
            let o = obstacles[i]
            obstacles[i].relaxStart = minimumDistance(start, o) < o.buffer
            obstacles[i].relaxGoal = minimumDistance(goal, o) < o.buffer
            if PlanarGeometry.contains(start, polygon: o.points) || PlanarGeometry.contains(goal, polygon: o.points) {
                // The simplified polygon swallowed an end point: treat it as touching.
                obstacles[i].relaxStart = obstacles[i].relaxStart || PlanarGeometry.contains(start, polygon: o.points)
                obstacles[i].relaxGoal = obstacles[i].relaxGoal || PlanarGeometry.contains(goal, polygon: o.points)
            }
        }

        // Nodes: 0 = start, 1 = goal, then offset corners.
        var nodes: [PlanePoint] = [start, goal]
        for o in obstacles {
            let pts = o.points
            let n = pts.count
            let radius = o.buffer * 1.05 + 0.02
            for i in 0..<n {
                let prev = pts[(i - 1 + n) % n], v = pts[i], next = pts[(i + 1) % n]
                let e1 = PlanarGeometry.sub(v, prev), e2 = PlanarGeometry.sub(next, v)
                let l1 = (e1.x * e1.x + e1.y * e1.y).squareRoot(), l2 = (e2.x * e2.x + e2.y * e2.y).squareRoot()
                guard l1 > 1e-9, l2 > 1e-9 else { continue }
                guard PlanarGeometry.cross(e1, e2) > 1e-9 * l1 * l2 else { continue } // reflex or straight
                let n1 = PlanePoint(x: e1.y / l1, y: -e1.x / l1)
                let n2 = PlanePoint(x: e2.y / l2, y: -e2.x / l2)
                let phi = atan2(PlanarGeometry.cross(n1, n2), PlanarGeometry.dot(n1, n2))
                guard phi > 0 else { continue }
                let k = max(1, Int((phi / (Double.pi / 3)).rounded(.up)))
                let delta = phi / Double(k)
                let r = radius / cos(delta / 2)
                let base = atan2(n1.y, n1.x)
                for j in 0..<k {
                    let theta = base + (Double(j) + 0.5) * delta
                    let node = PlanePoint(x: v.x + r * cos(theta), y: v.y + r * sin(theta))
                    if nodeIsFree(node, obstacles) { nodes.append(node) }
                }
            }
        }

        func blocked(_ i: Int, _ j: Int) -> Bool {
            let p = nodes[i], q = nodes[j]
            let sMinX = min(p.x, q.x), sMaxX = max(p.x, q.x), sMinY = min(p.y, q.y), sMaxY = max(p.y, q.y)
            let mid = PlanePoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2)
            for o in obstacles {
                let b = o.buffer
                if sMaxX + b < o.minX || sMinX - b > o.maxX || sMaxY + b < o.minY || sMinY - b > o.maxY { continue }
                let relaxed = ((i == 0 || j == 0) && o.relaxStart) || ((i == 1 || j == 1) && o.relaxGoal)
                let need = relaxed ? 0 : b
                let pts = o.points
                let n = pts.count
                for e in 0..<n {
                    let a = pts[e], c = pts[(e + 1) % n]
                    if need > 0 {
                        if PlanarGeometry.segmentDistance(p, q, a, c) < need - 1e-9 { return true }
                    } else if PlanarGeometry.segmentsProperlyCross(p, q, a, c) {
                        return true
                    }
                }
                if PlanarGeometry.contains(mid, polygon: pts) { return true }
            }
            return false
        }

        // A* with lazy edge evaluation.
        let count = nodes.count
        var g = [Double](repeating: .infinity, count: count)
        var parent = [Int](repeating: -1, count: count)
        var closed = [Bool](repeating: false, count: count)
        var open: [Int] = [0]
        var inOpen = [Bool](repeating: false, count: count)
        inOpen[0] = true
        g[0] = 0
        let h = nodes.map { PlanarGeometry.distance($0, goal) }
        var reached = false
        while !open.isEmpty {
            var bestIndex = 0
            var bestF = Double.infinity
            for (idx, node) in open.enumerated() {
                let f = g[node] + h[node]
                if f < bestF { bestF = f; bestIndex = idx }
            }
            let u = open.remove(at: bestIndex)
            inOpen[u] = false
            if u == 1 { reached = true; break }
            closed[u] = true
            for v in 0..<count where !closed[v] && v != u {
                let candidate = g[u] + PlanarGeometry.distance(nodes[u], nodes[v])
                if candidate >= g[v] - 1e-12 { continue }
                if blocked(u, v) { continue }
                g[v] = candidate
                parent[v] = u
                if !inOpen[v] { open.append(v); inOpen[v] = true }
            }
        }
        guard reached else { return (nil, capped) }
        var chain: [Int] = []
        var cur = parent[1]
        var guardCount = 0
        while cur > 0, guardCount < count + 1 {
            chain.append(cur)
            cur = parent[cur]
            guardCount += 1
        }
        guard cur == 0 else { return (nil, capped) }
        return (chain.reversed().map { proj.unproject(nodes[$0]) }, capped)
    }

    private func minimumDistance(_ p: PlanePoint, _ o: PlanarObstacle) -> Double {
        if PlanarGeometry.contains(p, polygon: o.points) { return 0 }
        var best = Double.infinity
        let n = o.points.count
        for e in 0..<n {
            best = min(best, PlanarGeometry.pointSegmentDistance(p, o.points[e], o.points[(e + 1) % n]))
        }
        return best
    }

    private func nodeIsFree(_ p: PlanePoint, _ obstacles: [PlanarObstacle]) -> Bool {
        for o in obstacles {
            if p.x + o.buffer < o.minX || p.x - o.buffer > o.maxX || p.y + o.buffer < o.minY || p.y - o.buffer > o.maxY { continue }
            if minimumDistance(p, o) < o.buffer - 1e-9 { return false }
        }
        return true
    }
}
