import Foundation
import SkyCore

/// One breakpoint of a planned altitude profile.
public struct NavLogProfilePoint: Codable, Hashable, Sendable {
    /// Distance from the departure, NM.
    public var distanceNM: Double
    /// Planned altitude, ft AMSL.
    public var altitudeFt: Double

    public init(distanceNM: Double, altitudeFt: Double) {
        self.distanceNM = distanceNM
        self.altitudeFt = altitudeFt
    }
}

/// The planned altitude along the route as a piecewise-linear function of the
/// distance from departure (climbs and descents are straight lines between
/// breakpoints). Two consecutive points with the same distance describe an
/// instantaneous step (used when climb/descent modelling is off); at such a
/// step the value AFTER the step is returned.
public struct NavLogAltitudeProfile: Codable, Hashable, Sendable {
    /// Breakpoints in non-decreasing distance order.
    public var points: [NavLogProfilePoint]

    public init(points: [NavLogProfilePoint]) {
        let valid = points.filter { $0.distanceNM.isFinite && $0.altitudeFt.isFinite }
        // Stable ordering: points with equal distance keep their given order (steps).
        self.points = valid.enumerated()
            .sorted { $0.element.distanceNM != $1.element.distanceNM
                ? $0.element.distanceNM < $1.element.distanceNM : $0.offset < $1.offset }
            .map(\.element)
    }

    /// A profile that flies every leg at its planned altitude with instantaneous
    /// altitude changes at the waypoints (no climb/descent modelling).
    public static func flat(route: Route) -> NavLogAltitudeProfile {
        let geo = PlanningRouteGeometry(route: route)
        guard !geo.legs.isEmpty else {
            return NavLogAltitudeProfile(points: route.waypoints.isEmpty ? [] :
                [NavLogProfilePoint(distanceNM: 0, altitudeFt: route.altitude(forLegStartingAt: 0))])
        }
        var pts: [NavLogProfilePoint] = []
        for (k, leg) in geo.legs.enumerated() {
            let s0 = geo.starts[k]
            pts.append(NavLogProfilePoint(distanceNM: s0, altitudeFt: leg.altitudeFt))
            pts.append(NavLogProfilePoint(distanceNM: s0 + geo.legLength(k), altitudeFt: leg.altitudeFt))
        }
        return NavLogAltitudeProfile(points: pts)
    }

    public var totalDistanceNM: Double { points.last?.distanceNM ?? 0 }

    public var maximumAltitudeFt: Double? { points.map(\.altitudeFt).max() }
    public var minimumAltitudeFt: Double? { points.map(\.altitudeFt).min() }

    /// Planned altitude at a distance from the departure (clamped to the ends).
    public func altitude(atDistanceNM s: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        guard s.isFinite else { return first.altitudeFt }
        if s < first.distanceNM { return first.altitudeFt }
        if s >= last.distanceNM { return last.altitudeFt }
        // Last index whose distance is <= s (binary search).
        var lo = 0, hi = points.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if points[mid].distanceNM <= s { lo = mid } else { hi = mid - 1 }
        }
        let i = lo
        guard i + 1 < points.count else { return points[i].altitudeFt }
        let p = points[i], q = points[i + 1]
        let ds = q.distanceNM - p.distanceNM
        if ds < 1e-12 { return q.altitudeFt }
        return p.altitudeFt + (q.altitudeFt - p.altitudeFt) * (s - p.distanceNM) / ds
    }

    /// Lowest and highest planned altitude between two distances (inclusive).
    public func altitudeRange(fromNM: Double, toNM: Double) -> ClosedRange<Double> {
        let a = min(fromNM, toNM), b = max(fromNM, toNM)
        var lo = altitude(atDistanceNM: a), hi = lo
        let atB = altitude(atDistanceNM: b)
        lo = min(lo, atB); hi = max(hi, atB)
        for p in points where p.distanceNM > a && p.distanceNM < b {
            lo = min(lo, p.altitudeFt); hi = max(hi, p.altitudeFt)
        }
        return lo...hi
    }

    /// Sub-intervals of `[fromNM, toNM]` where the planned altitude lies within
    /// `lowerFt…upperFt` (inclusive). `upperFt` may be `.infinity`. Zero-length
    /// touches (e.g. an instantaneous step through the band) are ignored.
    public func intervals(withinLowerFt lowerFt: Double, upperFt: Double, fromNM: Double, toNM: Double) -> [ClosedRange<Double>] {
        guard points.count >= 1, fromNM.isFinite, toNM.isFinite, toNM > fromNM, !(lowerFt > upperFt) else { return [] }
        var result: [ClosedRange<Double>] = []
        // Treat the region before the first / after the last point as level.
        var pieces: [(NavLogProfilePoint, NavLogProfilePoint)] = []
        if let first = points.first, fromNM < first.distanceNM {
            pieces.append((NavLogProfilePoint(distanceNM: fromNM, altitudeFt: first.altitudeFt), first))
        }
        if points.count >= 2 {
            for i in 0..<(points.count - 1) { pieces.append((points[i], points[i + 1])) }
        }
        if let last = points.last, toNM > last.distanceNM {
            pieces.append((last, NavLogProfilePoint(distanceNM: toNM, altitudeFt: last.altitudeFt)))
        }
        for (p, q) in pieces {
            let ds = q.distanceNM - p.distanceNM
            guard ds > 1e-12 else { continue }
            let u = max(fromNM, p.distanceNM), v = min(toNM, q.distanceNM)
            guard v - u > 1e-12 else { continue }
            let m = (q.altitudeFt - p.altitudeFt) / ds
            let au = p.altitudeFt + m * (u - p.distanceNM)
            var s0 = u, s1 = v
            if abs(m) < 1e-12 {
                guard au >= lowerFt - 1e-9, au <= upperFt + 1e-9 else { continue }
            } else {
                // altitude(s) = au + m (s - u)
                let sAtLower = u + (lowerFt - au) / m
                let sAtUpper = upperFt.isInfinite ? (m > 0 ? Double.infinity : -Double.infinity) : u + (upperFt - au) / m
                if m > 0 {
                    s0 = max(s0, sAtLower)
                    s1 = min(s1, sAtUpper)
                } else {
                    s0 = max(s0, upperFt.isInfinite ? -Double.infinity : sAtUpper)
                    s1 = min(s1, sAtLower)
                }
            }
            if s1 - s0 > 1e-9 { result.append(s0...s1) }
        }
        return PlanningMath.merge(result, gap: 1e-6)
    }
}
