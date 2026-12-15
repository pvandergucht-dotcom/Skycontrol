import Foundation
import SkyCore

/// Planar geometry of a CG envelope in the arm (x) – mass (y) plane.
struct WeightBalanceEnvelopeShape: Sendable {
    let name: String
    /// Cleaned vertices: finite, no consecutive duplicates, closing point removed.
    let xs: [Double]
    let ys: [Double]
    let minX: Double, maxX: Double, minY: Double, maxY: Double

    /// Returns nil for envelopes that cannot be evaluated: fewer than three distinct
    /// vertices, non-finite values or zero area.
    init?(_ envelope: CGEnvelope) {
        var px: [Double] = [], py: [Double] = []
        for p in envelope.points where p.arm.isFinite && p.mass.isFinite {
            if let lx = px.last, let ly = py.last, lx == p.arm, ly == p.mass { continue }
            px.append(p.arm)
            py.append(p.mass)
        }
        if px.count > 1, let fx = px.first, let fy = py.first, let lx = px.last, let ly = py.last, fx == lx, fy == ly {
            px.removeLast()
            py.removeLast()
        }
        guard px.count >= 3, let x0 = px.min(), let x1 = px.max(), let y0 = py.min(), let y1 = py.max(),
              x1 > x0, y1 > y0 else { return nil }
        // Shoelace area must be non-zero (not all points collinear).
        var area = 0.0
        for i in 0..<px.count {
            let j = (i + 1) % px.count
            area += px[i] * py[j] - px[j] * py[i]
        }
        guard abs(area) > 1e-12 * (x1 - x0) * (y1 - y0) else { return nil }
        name = envelope.name
        xs = px
        ys = py
        minX = x0; maxX = x1; minY = y0; maxY = y1
    }

    var count: Int { xs.count }
    var spanX: Double { maxX - minX }
    var spanY: Double { maxY - minY }

    /// Normalised coordinates (0…1 across the envelope's bounding box).
    private func normalized(_ x: Double, _ y: Double) -> (Double, Double) {
        ((x - minX) / spanX, (y - minY) / spanY)
    }

    /// Point-in-polygon with an inclusive boundary (a point exactly on a limit is legal).
    func contains(x: Double, y: Double) -> Bool {
        guard x.isFinite, y.isFinite else { return false }
        if distanceToBoundaryNormalized(x: x, y: y) <= 1e-9 { return true }
        var inside = false
        var j = count - 1
        for i in 0..<count {
            let yi = ys[i], yj = ys[j]
            if (yi > y) != (yj > y) {
                let xCross = xs[j] + (y - yj) * (xs[i] - xs[j]) / (yi - yj)
                if x < xCross { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// Smallest distance from the point to any edge, in normalised units.
    func distanceToBoundaryNormalized(x: Double, y: Double) -> Double {
        let (u, v) = normalized(x, y)
        var best = Double.infinity
        for i in 0..<count {
            let j = (i + 1) % count
            let (ax, ay) = normalized(xs[i], ys[i])
            let (bx, by) = normalized(xs[j], ys[j])
            best = min(best, Self.distanceToSegment(px: u, py: v, ax: ax, ay: ay, bx: bx, by: by))
        }
        return best
    }

    /// Signed normalised distance: positive inside, negative outside.
    func signedNormalizedDistance(x: Double, y: Double) -> Double {
        let d = distanceToBoundaryNormalized(x: x, y: y)
        return contains(x: x, y: y) ? d : -d
    }

    /// Forward-most and aft-most boundary arms at mass `y` (nil when the mass is outside
    /// the envelope's mass range). For the convex envelopes of POH charts this is the
    /// legal CG range at that mass.
    func armExtent(atMass y: Double) -> (min: Double, max: Double)? {
        guard y >= minY - 1e-12 * spanY, y <= maxY + 1e-12 * spanY else { return nil }
        var values: [Double] = []
        for i in 0..<count {
            let j = (i + 1) % count
            let y0 = ys[i], y1 = ys[j]
            if y0 == y1 {
                if abs(y - y0) <= 1e-12 * spanY { values.append(xs[i]); values.append(xs[j]) }
            } else if (y >= min(y0, y1)) && (y <= max(y0, y1)) {
                values.append(xs[i] + (y - y0) * (xs[j] - xs[i]) / (y1 - y0))
            }
        }
        guard let lo = values.min(), let hi = values.max() else { return nil }
        return (lo, hi)
    }

    /// Lowest and highest boundary masses at arm `x` (nil when outside the arm range).
    func massExtent(atArm x: Double) -> (min: Double, max: Double)? {
        guard x >= minX - 1e-12 * spanX, x <= maxX + 1e-12 * spanX else { return nil }
        var values: [Double] = []
        for i in 0..<count {
            let j = (i + 1) % count
            let x0 = xs[i], x1 = xs[j]
            if x0 == x1 {
                if abs(x - x0) <= 1e-12 * spanX { values.append(ys[i]); values.append(ys[j]) }
            } else if (x >= min(x0, x1)) && (x <= max(x0, x1)) {
                values.append(ys[i] + (x - x0) * (ys[j] - ys[i]) / (x1 - x0))
            }
        }
        guard let lo = values.min(), let hi = values.max() else { return nil }
        return (lo, hi)
    }

    /// Full check of one condition.
    func check(arm: Double, mass: Double) -> WeightBalanceEnvelopeCheck {
        let below = mass < minY
        let y = below ? minY : mass
        let inside = contains(x: arm, y: y)
        let extent = armExtent(atMass: y)
        let vertical = massExtent(atArm: arm)
        return WeightBalanceEnvelopeCheck(
            envelopeName: name,
            isInside: inside,
            forwardMargin: extent.map { arm - $0.min },
            aftMargin: extent.map { $0.max - arm },
            massMargin: vertical.map { $0.max - mass },
            normalizedEdgeDistance: signedNormalizedDistance(x: arm, y: y),
            isBelowChart: below
        )
    }

    static func distanceToSegment(px: Double, py: Double, ax: Double, ay: Double, bx: Double, by: Double) -> Double {
        let dx = bx - ax, dy = by - ay
        let len2 = dx * dx + dy * dy
        var t = len2 > 0 ? ((px - ax) * dx + (py - ay) * dy) / len2 : 0
        t = max(0, min(1, t))
        let cx = ax + t * dx - px, cy = ay + t * dy - py
        return (cx * cx + cy * cy).squareRoot()
    }
}
