import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

/// x/y are NM east/north of `Fixtures.origin` (local flat projection).
@Suite struct AirspaceAvoidanceTests {
    let router = AirspaceAvoidanceRouter()
    let projection = LocalProjection(origin: Fixtures.origin)

    func at(_ x: Double, _ y: Double) -> Coordinate { projection.unproject(PlanePoint(x: x, y: y)) }

    func box(_ xMin: Double, _ xMax: Double, _ yMin: Double, _ yMax: Double) -> [Coordinate] {
        Fixtures.rectangle(center: Fixtures.origin, xMin: xMin, xMax: xMax, yMin: yMin, yMax: yMax)
    }

    func circle(_ x: Double, _ y: Double, radius: Double, points: Int = 36) -> [Coordinate] {
        let c = at(x, y)
        var ring = (0..<points).map { Geodesy.destination(from: c, bearing: Double($0) * 360 / Double(points), distanceNM: radius) }
        if let first = ring.first { ring.append(first) }
        return ring
    }

    /// 10 × 10 NM restricted area, GND–3000 ft, centred 15 NM east of the origin.
    var square: Airspace {
        Fixtures.airspace("EBR99", .restricted, .unclassified, lower: .ground, upper: .feetMSL(3000), ring: box(10, 20, -5, 5))
    }

    /// Smallest distance from any point of the polyline to the boundary of `ring` (sampled every 0.1 NM),
    /// or 0 when a sample is inside.
    func clearance(of points: [Coordinate], from ring: [Coordinate]) -> Double {
        var best = Double.infinity
        for i in 0..<(points.count - 1) {
            let d = Geodesy.distanceNM(points[i], points[i + 1])
            let n = max(1, Int(d / 0.1))
            for k in 0...n {
                let p = Geodesy.interpolate(points[i], points[i + 1], fraction: Double(k) / Double(n))
                if PolygonMath.contains(p, ring: ring) { return 0 }
                best = min(best, PolygonMath.distanceToBoundaryNM(p, ring: ring))
            }
        }
        return best
    }

    func penetrates(_ route: Route, _ airspace: Airspace) -> Bool {
        route.legs.contains { leg in
            airspace.polygons.contains { ring in
                PolygonMath.insideIntervals(ring: ring, from: leg.from.coordinate, to: leg.to.coordinate)
                    .contains { $0.upperBound - $0.lowerBound > 1e-9 }
            }
        }
    }

    @Test func routesAroundASquare() throws {
        let result = try #require(router.route(from: at(0, 0), to: at(30, 0), altitudeFt: 2000, airspaces: [square]))
        #expect(approx(result.originalDistanceNM, 30, 0.05))
        // Around a corner with ~1.3 NM offset: ≈ 2·√(10² + 6.3²) + 10 ≈ 33.7 NM.
        #expect(result.distanceNM > 33 && result.distanceNM < 36.5)
        #expect(approx(result.extraDistanceNM, result.distanceNM - result.originalDistanceNM))
        #expect(!result.isUnchanged)
        #expect(result.addedWaypoints.count >= 2)
        #expect(result.addedWaypoints.map(\.name) == (1...result.addedWaypoints.count).map { "AVD\($0)" })
        #expect(result.avoidedAirspaceIDs == ["EBR99"] && result.ignoredAirspaceIDs.isEmpty)
        #expect(result.route.waypoints.first?.name == "DEP" && result.route.waypoints.last?.name == "DEST")
        #expect(result.route.cruiseAltitudeFt == 2000)
        #expect(!penetrates(result.route, square))
        // The lateral buffer (1 NM) is kept along the whole path.
        #expect(clearance(of: result.route.waypoints.map(\.coordinate), from: square.polygons[0]) >= 0.95)
        // All detour points are on the same side.
        let ys = result.addedWaypoints.map { projection.project($0.coordinate).y }
        #expect(ys.allSatisfy { $0 > 5 } || ys.allSatisfy { $0 < -5 })

        // A larger buffer gives a longer detour that still clears it.
        let wide = AirspaceAvoidanceRouter(options: AirspaceAvoidanceOptions(lateralBufferNM: 3, waypointNamePrefix: "DET"))
        let w = try #require(wide.route(from: at(0, 0), to: at(30, 0), altitudeFt: 2000, airspaces: [square]))
        #expect(w.distanceNM > result.distanceNM)
        #expect(clearance(of: w.route.waypoints.map(\.coordinate), from: square.polygons[0]) >= 2.9)
        #expect(w.addedWaypoints.first?.name == "DET1")
    }

    @Test func directWhenNothingIsInTheWay() throws {
        // Above the area (3500 ft > 3000 ft top): direct.
        let above = try #require(router.route(from: at(0, 0), to: at(30, 0), altitudeFt: 3500, airspaces: [square]))
        #expect(above.isUnchanged && above.route.waypoints.count == 2)
        #expect(approx(above.distanceNM, above.originalDistanceNM, 1e-9))
        #expect(above.avoidedAirspaceIDs.isEmpty)

        // Laterally clear: along y = 13, 8 NM north of the square's top edge.
        let clear = try #require(router.route(from: at(0, 13), to: at(30, 13), altitudeFt: 2000, airspaces: [square]))
        #expect(clear.isUnchanged)
        #expect(clear.avoidedAirspaceIDs == ["EBR99"]) // considered, but nothing needed

        // A class G RMZ is not avoided by default.
        let rmz = Fixtures.airspace("RMZ", .rmz, .g, lower: .ground, upper: .feetMSL(4500), ring: box(10, 20, -5, 5))
        #expect(try #require(router.route(from: at(0, 0), to: at(30, 0), altitudeFt: 2000, airspaces: [rmz])).isUnchanged)
    }

    @Test func endpointsInsideAnAirspace() throws {
        // Departing from inside the area: it is ignored (the pilot needs a clearance anyway).
        let result = try #require(router.route(from: at(15, 0), to: at(40, 0), altitudeFt: 2000, airspaces: [square]))
        #expect(result.isUnchanged && result.ignoredAirspaceIDs == ["EBR99"])
        let strict = AirspaceAvoidanceRouter(options: AirspaceAvoidanceOptions(ignoreAirspacesContainingEndpoints: false))
        #expect(strict.route(from: at(15, 0), to: at(40, 0), altitudeFt: 2000, airspaces: [square]) == nil)
    }

    @Test func endpointJustOutsideTheBuffer() throws {
        // The destination is 0.5 NM west of the area (inside the 1 NM buffer): reachable without entering it.
        let result = try #require(router.route(from: at(0, 3), to: at(9.5, 0), altitudeFt: 2000, airspaces: [square]))
        #expect(!penetrates(result.route, square))
        #expect(result.distanceNM < result.originalDistanceNM + 0.5)
    }

    @Test func enclosedDestinationHasNoRoute() throws {
        // The destination at x = 30 is fenced in by four overlapping walls.
        let walls = [
            Fixtures.airspace("W1", .prohibited, .unclassified, lower: .ground, upper: .flightLevel(95), ring: box(25, 26, -6, 6)),
            Fixtures.airspace("W2", .prohibited, .unclassified, lower: .ground, upper: .flightLevel(95), ring: box(34, 35, -6, 6)),
            Fixtures.airspace("W3", .prohibited, .unclassified, lower: .ground, upper: .flightLevel(95), ring: box(25, 35, 5, 6)),
            Fixtures.airspace("W4", .prohibited, .unclassified, lower: .ground, upper: .flightLevel(95), ring: box(25, 35, -6, -5)),
        ]
        #expect(router.route(from: at(0, 0), to: at(30, 0), altitudeFt: 2000, airspaces: walls) == nil)
        // From inside the fence to a point inside the fence is direct.
        let inside = try #require(router.route(from: at(29, 0), to: at(31, 0), altitudeFt: 2000, airspaces: walls))
        #expect(inside.isUnchanged)
    }

    @Test func thirtyAirspacesQuickly() throws {
        // Deterministic pseudo-random circles (r 1.5–3 NM) along a 60 NM route.
        var seed: UInt64 = 0x5EED_BE11
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(UInt64(1) << 53)
        }
        var airspaces: [Airspace] = []
        for i in 0..<30 {
            let x = 8 + next() * 44, y = -10 + next() * 20, r = 1.5 + next() * 1.5
            airspaces.append(Fixtures.airspace("C\(i)", .ctr, .d, lower: .ground, upper: .feetMSL(2500),
                                               ring: circle(x, y, radius: r)))
        }
        let clock = ContinuousClock()
        var result: AirspaceAvoidanceResult?
        let elapsed = clock.measure {
            result = router.route(from: at(0, 0), to: at(60, 0), altitudeFt: 2000, airspaces: airspaces)
        }
        let r = try #require(result)
        #expect(elapsed < .milliseconds(500), "took \(elapsed)")
        for a in airspaces { #expect(!penetrates(r.route, a), "penetrates \(a.id)") }
        #expect(r.distanceNM >= r.originalDistanceNM - 1e-6)
        #expect(r.distanceNM < r.originalDistanceNM * 1.6)

        // Larger, finely tessellated areas (72 points, r 3–6 NM) over 100 NM.
        var big: [Airspace] = []
        for i in 0..<30 {
            let x = 14 + next() * 72, y = -20 + next() * 40, radius = 3 + next() * 3
            big.append(Fixtures.airspace("B\(i)", .restricted, .unclassified, lower: .ground, upper: .feetMSL(4000),
                                         ring: circle(x, y, radius: radius, points: 72)))
        }
        var bigResult: AirspaceAvoidanceResult?
        let bigElapsed = clock.measure {
            bigResult = router.route(from: at(0, 0), to: at(100, 0), altitudeFt: 2500, airspaces: big)
        }
        let b = try #require(bigResult)
        #expect(bigElapsed < .milliseconds(500), "took \(bigElapsed)")
        for a in big { #expect(!penetrates(b.route, a), "penetrates \(a.id)") }
    }

    @Test func customFilter() throws {
        let tma = Fixtures.airspace("EBXX TMA", .tma, .d, lower: .feetMSL(1500), upper: .flightLevel(45), ring: box(10, 20, -5, 5))
        let danger = Fixtures.airspace("EBD42", .danger, .unclassified, lower: .ground, upper: .feetMSL(1500), ring: box(30, 36, -3, 3))
        let only = AirspaceAvoidanceRouter(options: AirspaceAvoidanceOptions(customFilter: { $0.type == .danger }))
        // At 2000 ft: the TMA is not selected by the filter, the danger area is below → direct.
        let r1 = try #require(only.route(from: at(0, 0), to: at(45, 0), altitudeFt: 2000, airspaces: [tma, danger]))
        #expect(r1.isUnchanged && r1.avoidedAirspaceIDs.isEmpty)
        // Ignoring altitude, the danger area is avoided whatever the planned altitude.
        let anyAlt = AirspaceAvoidanceRouter(options: AirspaceAvoidanceOptions(customFilter: { $0.type == .danger },
                                                                               customFilterIgnoresAltitude: true))
        let r2 = try #require(anyAlt.route(from: at(0, 0), to: at(45, 0), altitudeFt: 2000, airspaces: [tma, danger]))
        #expect(!r2.isUnchanged && r2.avoidedAirspaceIDs == ["EBD42"])
        #expect(!penetrates(r2.route, danger) && penetrates(r2.route, tma))
        // Default rules at 2000 ft: the TMA (class D) is avoided, the danger area is not.
        let r3 = try #require(router.route(from: at(0, 0), to: at(45, 0), altitudeFt: 2000, airspaces: [tma, danger]))
        #expect(r3.avoidedAirspaceIDs == ["EBXX TMA"] && !penetrates(r3.route, tma))
    }

    @Test func rerouteKeepsTheOriginalWaypoints() throws {
        // Two legs, each blocked by its own area.
        var route = Route(name: "Test", waypoints: [
            RouteWaypoint(name: "EBAW", identifier: "EBAW", kind: .airport, coordinate: at(0, 0), legAltitudeFt: 2000),
            RouteWaypoint(name: "MID", kind: .reportingPoint, coordinate: at(30, 0), legAltitudeFt: 2500),
            RouteWaypoint(name: "EBKT", identifier: "EBKT", kind: .airport, coordinate: at(30, 30)),
        ], cruiseAltitudeFt: 2500)
        route.notes = "keep me"
        let second = Fixtures.airspace("EBR98", .restricted, .unclassified, lower: .ground, upper: .feetMSL(4000),
                                       ring: box(25, 35, 10, 20))
        let result = try #require(router.reroute(route, airspaces: [square, second]))
        #expect(result.route.id == route.id && result.route.notes == "keep me")
        let names = result.route.waypoints.map(\.name)
        #expect(names.first == "EBAW" && names.last == "EBKT" && names.contains("MID"))
        #expect(result.addedWaypoints.map(\.name) == (1...result.addedWaypoints.count).map { "AVD\($0)" })
        #expect(Set(result.avoidedAirspaceIDs) == ["EBR99", "EBR98"])
        #expect(!penetrates(result.route, square) && !penetrates(result.route, second))
        // Inserted points inherit the altitude of the leg they split.
        let midIndex = try #require(names.firstIndex(of: "MID"))
        #expect(result.route.waypoints[1..<midIndex].allSatisfy { $0.legAltitudeFt == 2000 })
        #expect(result.route.waypoints[(midIndex + 1)..<(names.count - 1)].allSatisfy { $0.legAltitudeFt == 2500 })
        #expect(result.originalDistanceNM < result.distanceNM)

        // Short or empty routes come back unchanged.
        let single = Route(name: "One", waypoints: [route.waypoints[0]])
        #expect(router.reroute(single, airspaces: [square])?.isUnchanged == true)
    }

    @Test func shouldAvoidRules() {
        let ctr = Fixtures.airspace("CTR", .ctr, .d, lower: .ground, upper: .feetMSL(1500), ring: box(0, 1, 0, 1))
        #expect(AirspaceAvoidanceRouter.shouldAvoid(ctr, altitudeFt: 1000))
        #expect(!AirspaceAvoidanceRouter.shouldAvoid(ctr, altitudeFt: 2000))
        let tma = Fixtures.airspace("TMA", .tma, .c, lower: .feetMSL(2500), upper: .flightLevel(55), ring: box(0, 1, 0, 1))
        // FL055 with QNH 990: 5500 − 23.25·27 = 4872 ft → 5000 ft is above it.
        #expect(AirspaceAvoidanceRouter.shouldAvoid(tma, altitudeFt: 5000))
        #expect(!AirspaceAvoidanceRouter.shouldAvoid(tma, altitudeFt: 5000, qnhHPa: 990))
        let glide = Fixtures.airspace("GLD", .glidingSector, .g, lower: .ground, upper: .feetMSL(3000), ring: box(0, 1, 0, 1))
        #expect(!AirspaceAvoidanceRouter.shouldAvoid(glide, altitudeFt: 1000))
        let lfa = Fixtures.airspace("EBD", .danger, .unclassified, lower: .feetAGL(500), upper: .feetAGL(1500), ring: box(0, 1, 0, 1))
        #expect(AirspaceAvoidanceRouter.shouldAvoid(lfa, altitudeFt: 1000, groundElevationFt: 0))
        #expect(!AirspaceAvoidanceRouter.shouldAvoid(lfa, altitudeFt: 1000, groundElevationFt: 600))
    }

    @Test func invalidInput() {
        #expect(router.route(from: at(0, 0), to: at(30, 0), altitudeFt: .nan, airspaces: [square]) == nil)
        #expect(router.route(from: Coordinate(latitude: 95, longitude: 0), to: at(30, 0), altitudeFt: 2000, airspaces: [square]) == nil)
        // Same point: nothing to do.
        let same = router.route(from: at(0, 0), to: at(0, 0), altitudeFt: 2000, airspaces: [square])
        #expect(same?.isUnchanged == true)
        // Degenerate polygons are skipped.
        let broken = Airspace(id: "B", name: "B", type: .prohibited, airspaceClass: .unclassified, lower: .ground,
                              upper: .unlimited, polygons: [[at(10, 0), at(11, 0)], []])
        #expect(router.route(from: at(0, 0), to: at(30, 0), altitudeFt: 2000, airspaces: [broken])?.isUnchanged == true)
    }
}
