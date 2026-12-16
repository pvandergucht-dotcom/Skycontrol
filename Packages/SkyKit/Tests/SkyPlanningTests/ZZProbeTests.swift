import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

@Suite struct ZZProbeTests {
    let projection = LocalProjection(origin: Fixtures.origin)
    func at(_ x: Double, _ y: Double) -> Coordinate { projection.unproject(PlanePoint(x: x, y: y)) }
    func ring(_ pts: [(Double, Double)]) -> [Coordinate] { var r = pts.map { at($0.0, $0.1) }; r.append(r[0]); return r }

    func minClearance(_ points: [Coordinate], _ ring: [Coordinate], skipNearStartNM: Double = 0) -> Double {
        var best = Double.infinity
        var travelled = 0.0
        for i in 0..<(points.count - 1) {
            let d = Geodesy.distanceNM(points[i], points[i + 1])
            let n = max(1, Int(d / 0.05))
            for k in 0...n {
                let p = Geodesy.interpolate(points[i], points[i + 1], fraction: Double(k) / Double(n))
                let along = travelled + d * Double(k) / Double(n)
                if along < skipNearStartNM { continue }
                if PolygonMath.contains(p, ring: ring) { return 0 }
                best = min(best, PolygonMath.distanceToBoundaryNM(p, ring: ring))
            }
            travelled += d
        }
        return best
    }

    @Test func relaxedSegmentBuffer() throws {
        let sq = Fixtures.airspace("SQ", .restricted, .unclassified, lower: .ground, upper: .feetMSL(3000),
                                   ring: ring([(0, 0), (10, 0), (10, 10), (0, 10)]))
        let r = try #require(AirspaceAvoidanceRouter().route(from: at(-0.8, 0), to: at(0.2, 30), altitudeFt: 2000, airspaces: [sq]))
        print("PROBE relaxed: wps", r.route.waypoints.map { projection.project($0.coordinate) }, "clear", minClearance(r.route.waypoints.map(\.coordinate), sq.polygons[0]))
    }

    @Test func notchStart() throws {
        // U-shaped CTR with a notch; start inside the notch.
        let u = Fixtures.airspace("U", .ctr, .d, lower: .ground, upper: .feetMSL(3000),
                                  ring: ring([(0, 0), (4.6, 0), (4.6, 6), (5.4, 6), (5.4, 0), (10, 0), (10, 10), (0, 10)]))
        let r = AirspaceAvoidanceRouter().route(from: at(5, 1), to: at(5, -20), altitudeFt: 2000, airspaces: [u])
        print("PROBE notch:", r.map { $0.route.waypoints.map { projection.project($0.coordinate) } } as Any)
        // Many-vertex notch to force simplification.
        var pts: [(Double, Double)] = []
        for i in 0...40 { pts.append((Double(i) * 0.115, 0 + 0.02 * sin(Double(i)))) }
        pts += [(4.6, 6), (5.4, 6)]
        for i in 0...40 { pts.append((5.4 + Double(i) * 0.115, 0.02 * cos(Double(i)))) }
        pts += [(10, 10), (0, 10)]
        let u2 = Fixtures.airspace("U2", .ctr, .d, lower: .ground, upper: .feetMSL(3000), ring: ring(pts))
        let r2 = AirspaceAvoidanceRouter().route(from: at(5, 3), to: at(5, -20), altitudeFt: 2000, airspaces: [u2])
        print("PROBE notch2:", r2.map { $0.route.waypoints.map { projection.project($0.coordinate) } } as Any)
    }

    @Test func shallowBayStart() {
        let bay = Fixtures.airspace("BAY", .ctr, .d, lower: .ground, upper: .feetMSL(3000),
                                    ring: ring([(0, 0), (4.5, 0), (4.5, 0.2), (5.5, 0.2), (5.5, 0), (10, 0), (10, 10), (0, 10)]))
        let r = AirspaceAvoidanceRouter().route(from: at(5, 0.1), to: at(5, -20), altitudeFt: 2000, airspaces: [bay])
        print("PROBE bay:", r.map { $0.route.waypoints.map { projection.project($0.coordinate) } } as Any)
    }

    @Test func dedupDropsFindings() {
        let route = Fixtures.eastRoute(legs: [20])
        let a = PlanningCheck(kind: .external, severity: .warning, title: "Overweight")
        let b = PlanningCheck(kind: .external, severity: .warning, title: "CG aft of limit")
        let rep = RouteChecker().check(route: route, additionalFindings: [a, b])
        print("PROBE external count", rep.findings(of: .external).count)
    }

    @Test func climbNotFinished() {
        let route = Fixtures.eastRoute(legs: [4], cruise: 3000, depElevation: 0, destElevation: 2500)
        let log = NavLogCalculator(aircraft: Fixtures.c172).calculate(route: route, departureTime: Fixtures.summerMorning)
        print("PROBE vpoints", log.verticalPoints.map { ($0.label, $0.distanceFromDepartureNM, $0.reachesPlannedAltitude) })
    }

    @Test func hugeAltitude() {
        print("PROBE huge", PlanningFormat.fixed(1e300, 0).count)
    }
}
