import Foundation
import SkyCore

/// Internal planar geometry (NM in a `LocalProjection`) used by the airspace avoidance router.
enum PlanarGeometry {
    @inline(__always) static func sub(_ a: PlanePoint, _ b: PlanePoint) -> PlanePoint { PlanePoint(x: a.x - b.x, y: a.y - b.y) }
    @inline(__always) static func cross(_ a: PlanePoint, _ b: PlanePoint) -> Double { a.x * b.y - a.y * b.x }
    @inline(__always) static func dot(_ a: PlanePoint, _ b: PlanePoint) -> Double { a.x * b.x + a.y * b.y }
    @inline(__always) static func distance(_ a: PlanePoint, _ b: PlanePoint) -> Double {
        let dx = a.x - b.x, dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }

    static func pointSegmentDistance(_ p: PlanePoint, _ a: PlanePoint, _ b: PlanePoint) -> Double {
        let ab = sub(b, a), ap = sub(p, a)
        let len2 = dot(ab, ab)
        guard len2 > 1e-18 else { return distance(p, a) }
        let t = max(0, min(1, dot(ap, ab) / len2))
        return distance(p, PlanePoint(x: a.x + ab.x * t, y: a.y + ab.y * t))
    }

    /// True when the segments intersect, including touching and collinear overlap.
    static func segmentsIntersect(_ p1: PlanePoint, _ p2: PlanePoint, _ q1: PlanePoint, _ q2: PlanePoint) -> Bool {
        let d1 = cross(sub(q2, q1), sub(p1, q1)), d2 = cross(sub(q2, q1), sub(p2, q1))
        let d3 = cross(sub(p2, p1), sub(q1, p1)), d4 = cross(sub(p2, p1), sub(q2, p1))
        if ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0)) { return true }
        func onSegment(_ a: PlanePoint, _ b: PlanePoint, _ p: PlanePoint) -> Bool {
            p.x >= min(a.x, b.x) - 1e-12 && p.x <= max(a.x, b.x) + 1e-12 && p.y >= min(a.y, b.y) - 1e-12 && p.y <= max(a.y, b.y) + 1e-12
        }
        if abs(d1) < 1e-14 && onSegment(q1, q2, p1) { return true }
        if abs(d2) < 1e-14 && onSegment(q1, q2, p2) { return true }
        if abs(d3) < 1e-14 && onSegment(p1, p2, q1) { return true }
        if abs(d4) < 1e-14 && onSegment(p1, p2, q2) { return true }
        return false
    }

    /// True only for a proper crossing (strictly opposite sides for both segments).
    static func segmentsProperlyCross(_ p1: PlanePoint, _ p2: PlanePoint, _ q1: PlanePoint, _ q2: PlanePoint) -> Bool {
        let d1 = cross(sub(q2, q1), sub(p1, q1)), d2 = cross(sub(q2, q1), sub(p2, q1))
        let d3 = cross(sub(p2, p1), sub(q1, p1)), d4 = cross(sub(p2, p1), sub(q2, p1))
        let eps = 1e-12
        return ((d1 > eps && d2 < -eps) || (d1 < -eps && d2 > eps)) && ((d3 > eps && d4 < -eps) || (d3 < -eps && d4 > eps))
    }

    static func segmentDistance(_ p1: PlanePoint, _ p2: PlanePoint, _ q1: PlanePoint, _ q2: PlanePoint) -> Double {
        if segmentsIntersect(p1, p2, q1, q2) { return 0 }
        return min(pointSegmentDistance(p1, q1, q2), pointSegmentDistance(p2, q1, q2),
                   pointSegmentDistance(q1, p1, p2), pointSegmentDistance(q2, p1, p2))
    }

    /// Ray-casting containment for a ring without closing duplicate.
    static func contains(_ p: PlanePoint, polygon pts: [PlanePoint]) -> Bool {
        guard pts.count >= 3 else { return false }
        var inside = false
        var j = pts.count - 1
        for i in 0..<pts.count {
            let a = pts[i], b = pts[j]
            if (a.y > p.y) != (b.y > p.y) {
                let x = b.x + (p.y - b.y) * (a.x - b.x) / (a.y - b.y)
                if p.x < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// Shoelace signed area (positive = counter-clockwise with x east / y north).
    static func signedArea(_ pts: [PlanePoint]) -> Double {
        guard pts.count >= 3 else { return 0 }
        var a = 0.0
        for i in 0..<pts.count {
            let p = pts[i], q = pts[(i + 1) % pts.count]
            a += p.x * q.y - q.x * p.y
        }
        return a / 2
    }

    /// Iterative Douglas–Peucker for an open polyline (end points kept), using the
    /// distance to the chord SEGMENT so every removed vertex lies within `tolerance`
    /// of the simplified polyline.
    static func douglasPeucker(_ pts: [PlanePoint], tolerance: Double) -> [PlanePoint] {
        guard pts.count > 2 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true
        keep[pts.count - 1] = true
        var stack: [(Int, Int)] = [(0, pts.count - 1)]
        while let (first, last) = stack.popLast() {
            guard last > first + 1 else { continue }
            var maxD = -1.0, index = first
            for i in (first + 1)..<last {
                let d = pointSegmentDistance(pts[i], pts[first], pts[last])
                if d > maxD { maxD = d; index = i }
            }
            if maxD > tolerance {
                keep[index] = true
                stack.append((first, index))
                stack.append((index, last))
            }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }

    /// Simplifies a closed ring (no closing duplicate). Returns the ring and the tolerance
    /// actually used (grown until the ring has at most `maxVertices` vertices).
    static func simplifyRing(_ ring: [PlanePoint], tolerance: Double, maxVertices: Int) -> (ring: [PlanePoint], tolerance: Double) {
        guard ring.count > 4 else { return (ring, 0) }
        // Split at vertex 0 and the vertex farthest from it.
        var far = 0, farD = -1.0
        for (i, p) in ring.enumerated() {
            let d = distance(p, ring[0])
            if d > farD { farD = d; far = i }
        }
        guard far > 0 else { return (ring, 0) }
        var t = max(0, tolerance)
        let cap = max(4, maxVertices)
        var attempt = 0
        while true {
            let a = douglasPeucker(Array(ring[0...far]), tolerance: t)
            let b = douglasPeucker(Array(ring[far...]) + [ring[0]], tolerance: t)
            var out = a
            out.append(contentsOf: b.dropFirst().dropLast())
            if out.count >= 3 && (out.count <= cap || attempt >= 40) {
                return (out, t)
            }
            if out.count < 3 { return (ring, 0) }
            t = t > 0 ? t * 1.5 : max(0.01, farD * 0.005)
            attempt += 1
        }
    }
}
