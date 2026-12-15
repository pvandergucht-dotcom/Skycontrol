import Foundation

/// Spherical-earth navigation maths. Distances are nautical miles, angles are
/// degrees true in [0, 360). The spherical model is accurate to ~0.5 % which is
/// well inside VFR navigation tolerances.
public enum Geodesy {
    /// Mean earth radius in nautical miles (6371.0088 km / 1.852).
    public static let earthRadiusNM = 3440.069

    @inline(__always) public static func rad(_ deg: Double) -> Double { deg * .pi / 180 }
    @inline(__always) public static func deg(_ rad: Double) -> Double { rad * 180 / .pi }

    /// Normalises an angle to [0, 360).
    public static func normalize(_ degrees: Double) -> Double {
        let r = degrees.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// Signed smallest difference `b - a`, in (-180, 180].
    public static func angleDifference(_ a: Double, _ b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    /// Great-circle distance (haversine).
    public static func distanceNM(_ a: Coordinate, _ b: Coordinate) -> Double {
        let φ1 = rad(a.latitude), φ2 = rad(b.latitude)
        let dφ = φ2 - φ1, dλ = rad(b.longitude - a.longitude)
        let h = sin(dφ / 2) * sin(dφ / 2) + cos(φ1) * cos(φ2) * sin(dλ / 2) * sin(dλ / 2)
        return 2 * earthRadiusNM * atan2(sqrt(h), sqrt(max(0, 1 - h)))
    }

    /// Initial great-circle bearing from `a` to `b`, degrees true.
    public static func initialBearing(_ a: Coordinate, _ b: Coordinate) -> Double {
        let φ1 = rad(a.latitude), φ2 = rad(b.latitude), dλ = rad(b.longitude - a.longitude)
        let y = sin(dλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(dλ)
        return normalize(deg(atan2(y, x)))
    }

    /// Bearing on arrival at `b` when flying the great circle from `a`.
    public static func finalBearing(_ a: Coordinate, _ b: Coordinate) -> Double {
        normalize(initialBearing(b, a) + 180)
    }

    /// The point `distanceNM` from `start` along initial bearing `bearing`.
    public static func destination(from start: Coordinate, bearing: Double, distanceNM: Double) -> Coordinate {
        let δ = distanceNM / earthRadiusNM, θ = rad(bearing)
        let φ1 = rad(start.latitude), λ1 = rad(start.longitude)
        let φ2 = asin(sin(φ1) * cos(δ) + cos(φ1) * sin(δ) * cos(θ))
        let λ2 = λ1 + atan2(sin(θ) * sin(δ) * cos(φ1), cos(δ) - sin(φ1) * sin(φ2))
        return Coordinate(latitude: deg(φ2), longitude: deg(λ2)).normalized
    }

    /// The point a `fraction` (0…1) of the way along the great circle from `a` to `b`.
    public static func interpolate(_ a: Coordinate, _ b: Coordinate, fraction f: Double) -> Coordinate {
        let d = distanceNM(a, b) / earthRadiusNM
        guard d > 1e-12 else { return a }
        let φ1 = rad(a.latitude), λ1 = rad(a.longitude), φ2 = rad(b.latitude), λ2 = rad(b.longitude)
        let A = sin((1 - f) * d) / sin(d), B = sin(f * d) / sin(d)
        let x = A * cos(φ1) * cos(λ1) + B * cos(φ2) * cos(λ2)
        let y = A * cos(φ1) * sin(λ1) + B * cos(φ2) * sin(λ2)
        let z = A * sin(φ1) + B * sin(φ2)
        return Coordinate(latitude: deg(atan2(z, sqrt(x * x + y * y))), longitude: deg(atan2(y, x)))
    }

    /// Signed cross-track distance of `point` from the great circle `a`→`b`.
    /// Positive when the point is to the RIGHT of the course.
    public static func crossTrackNM(_ point: Coordinate, from a: Coordinate, to b: Coordinate) -> Double {
        let δ13 = distanceNM(a, point) / earthRadiusNM
        let θ13 = rad(initialBearing(a, point)), θ12 = rad(initialBearing(a, b))
        return asin(sin(δ13) * sin(θ13 - θ12)) * earthRadiusNM
    }

    /// Distance along the course `a`→`b` to the foot of the perpendicular from `point`.
    /// Negative when the point lies behind `a`.
    public static func alongTrackNM(_ point: Coordinate, from a: Coordinate, to b: Coordinate) -> Double {
        let δ13 = distanceNM(a, point) / earthRadiusNM
        let δxt = crossTrackNM(point, from: a, to: b) / earthRadiusNM
        let cosXT = max(1e-12, cos(δxt))
        let δat = acos(max(-1, min(1, cos(δ13) / cosXT)))
        let θ13 = rad(initialBearing(a, point)), θ12 = rad(initialBearing(a, b))
        let sign: Double = cos(θ12 - θ13) >= 0 ? 1 : -1
        return sign * δat * earthRadiusNM
    }

    /// Shortest distance from `point` to the segment `a`–`b`.
    public static func distanceToSegmentNM(_ point: Coordinate, _ a: Coordinate, _ b: Coordinate) -> Double {
        let legLength = distanceNM(a, b)
        guard legLength > 1e-9 else { return distanceNM(point, a) }
        let along = alongTrackNM(point, from: a, to: b)
        if along <= 0 { return distanceNM(point, a) }
        if along >= legLength { return distanceNM(point, b) }
        return abs(crossTrackNM(point, from: a, to: b))
    }

    /// Closest point on segment `a`–`b` to `point`, with its fraction along the segment.
    public static func closestPointOnSegment(_ point: Coordinate, _ a: Coordinate, _ b: Coordinate) -> (coordinate: Coordinate, fraction: Double) {
        let legLength = distanceNM(a, b)
        guard legLength > 1e-9 else { return (a, 0) }
        let f = max(0, min(1, alongTrackNM(point, from: a, to: b) / legLength))
        return (interpolate(a, b, fraction: f), f)
    }

    /// A closed ring approximating a circle. The first point is repeated at the end.
    public static func circle(center: Coordinate, radiusNM: Double, segments: Int = 72) -> [Coordinate] {
        let n = max(8, segments)
        var ring = (0..<n).map { i in
            destination(from: center, bearing: Double(i) * 360 / Double(n), distanceNM: radiusNM)
        }
        ring.append(ring[0])
        return ring
    }

    /// Points along an arc of a circle, from `startBearing` to `endBearing`
    /// (bearings from the centre, degrees true), both ends included.
    public static func arc(center: Coordinate, radiusNM: Double, startBearing: Double, endBearing: Double,
                           clockwise: Bool, stepDegrees: Double = 3) -> [Coordinate] {
        var sweep = clockwise ? normalize(endBearing - startBearing) : -normalize(startBearing - endBearing)
        if abs(sweep) < 1e-9 { sweep = clockwise ? 360 : -360 }
        let steps = max(1, Int((abs(sweep) / max(0.5, stepDegrees)).rounded(.up)))
        return (0...steps).map { i in
            destination(from: center, bearing: startBearing + sweep * Double(i) / Double(steps), distanceNM: radiusNM)
        }
    }

    /// Splits a great-circle leg into points no more than `maxStepNM` apart (both ends included).
    public static func densify(_ a: Coordinate, _ b: Coordinate, maxStepNM: Double) -> [Coordinate] {
        let d = distanceNM(a, b)
        let n = max(1, Int((d / max(0.01, maxStepNM)).rounded(.up)))
        return (0...n).map { interpolate(a, b, fraction: Double($0) / Double(n)) }
    }
}

/// A flat point in nautical miles (x east, y north) of a `LocalProjection`.
public struct PlanePoint: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

/// Equirectangular projection centred on an origin. Accurate enough for the
/// polygon tests and intersections the EFB needs (errors well under 1 % within
/// ~150 NM of the origin).
public struct LocalProjection: Sendable {
    public let origin: Coordinate
    private let cosLat: Double

    public init(origin: Coordinate) {
        self.origin = origin
        self.cosLat = cos(origin.latitude * .pi / 180)
    }

    public func project(_ c: Coordinate) -> PlanePoint {
        var dLon = c.longitude - origin.longitude
        if dLon > 180 { dLon -= 360 }
        if dLon < -180 { dLon += 360 }
        return PlanePoint(x: dLon * 60 * cosLat, y: (c.latitude - origin.latitude) * 60)
    }

    public func unproject(_ p: PlanePoint) -> Coordinate {
        Coordinate(latitude: origin.latitude + p.y / 60,
                   longitude: origin.longitude + p.x / (60 * max(1e-9, cosLat)))
    }
}

/// Planar polygon operations on rings of coordinates (first point may or may
/// not be repeated at the end — both are accepted).
public enum PolygonMath {
    /// Ray-casting point-in-polygon test.
    public static func contains(_ point: Coordinate, ring: [Coordinate]) -> Bool {
        guard ring.count >= 3 else { return false }
        let proj = LocalProjection(origin: point)
        let pts = ring.map(proj.project)
        var inside = false
        var j = pts.count - 1
        for i in 0..<pts.count {
            let pi = pts[i], pj = pts[j]
            if (pi.y > 0) != (pj.y > 0) {
                let xCross = pj.x + (0 - pj.y) * (pi.x - pj.x) / (pi.y - pj.y)
                if 0 < xCross { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// Fractions (0…1, ascending, de-duplicated) along `a`→`b` where the segment crosses the ring boundary.
    public static func boundaryCrossings(ring: [Coordinate], from a: Coordinate, to b: Coordinate) -> [Double] {
        guard ring.count >= 2 else { return [] }
        let mid = Coordinate(latitude: (a.latitude + b.latitude) / 2, longitude: (a.longitude + b.longitude) / 2)
        let proj = LocalProjection(origin: mid)
        let p = proj.project(a), q = proj.project(b)
        let r = PlanePoint(x: q.x - p.x, y: q.y - p.y)
        var result: [Double] = []
        let pts = ring.map(proj.project)
        for i in 0..<pts.count {
            let s0 = pts[i], s1 = pts[(i + 1) % pts.count]
            if i == pts.count - 1 && s0 == pts[0] { continue }
            let s = PlanePoint(x: s1.x - s0.x, y: s1.y - s0.y)
            let denom = r.x * s.y - r.y * s.x
            if abs(denom) < 1e-12 { continue }
            let qp = PlanePoint(x: s0.x - p.x, y: s0.y - p.y)
            let t = (qp.x * s.y - qp.y * s.x) / denom
            let u = (qp.x * r.y - qp.y * r.x) / denom
            if t >= 0, t <= 1, u >= 0, u < 1 { result.append(t) }
        }
        result.sort()
        var deduped: [Double] = []
        for t in result where deduped.last.map({ abs($0 - t) > 1e-9 }) ?? true { deduped.append(t) }
        return deduped
    }

    /// The parts of the segment `a`→`b` that lie inside the ring, as fraction ranges.
    public static func insideIntervals(ring: [Coordinate], from a: Coordinate, to b: Coordinate) -> [ClosedRange<Double>] {
        let crossings = boundaryCrossings(ring: ring, from: a, to: b)
        var inside = contains(a, ring: ring)
        var start: Double? = inside ? 0 : nil
        var intervals: [ClosedRange<Double>] = []
        for t in crossings {
            if inside, let s = start { if t > s { intervals.append(s...t) }; start = nil } else { start = t }
            inside.toggle()
        }
        if inside, let s = start, s < 1 { intervals.append(s...1) }
        return intervals
    }

    /// Shortest distance from `point` to the ring's boundary, in NM.
    public static func distanceToBoundaryNM(_ point: Coordinate, ring: [Coordinate]) -> Double {
        guard ring.count >= 2 else { return ring.first.map { Geodesy.distanceNM(point, $0) } ?? .infinity }
        var best = Double.infinity
        for i in 0..<(ring.count - 1) {
            best = min(best, Geodesy.distanceToSegmentNM(point, ring[i], ring[i + 1]))
        }
        if ring.first != ring.last, let f = ring.first, let l = ring.last {
            best = min(best, Geodesy.distanceToSegmentNM(point, l, f))
        }
        return best
    }

    /// Area-weighted centroid (planar), falling back to the vertex average.
    public static func centroid(ring: [Coordinate]) -> Coordinate? {
        guard let first = ring.first else { return nil }
        let proj = LocalProjection(origin: first)
        let pts = ring.map(proj.project)
        var a = 0.0, cx = 0.0, cy = 0.0
        for i in 0..<pts.count {
            let p0 = pts[i], p1 = pts[(i + 1) % pts.count]
            let cross = p0.x * p1.y - p1.x * p0.y
            a += cross; cx += (p0.x + p1.x) * cross; cy += (p0.y + p1.y) * cross
        }
        if abs(a) < 1e-12 {
            let n = Double(pts.count)
            return proj.unproject(PlanePoint(x: pts.map(\.x).reduce(0, +) / n, y: pts.map(\.y).reduce(0, +) / n))
        }
        a *= 0.5
        return proj.unproject(PlanePoint(x: cx / (6 * a), y: cy / (6 * a)))
    }
}
