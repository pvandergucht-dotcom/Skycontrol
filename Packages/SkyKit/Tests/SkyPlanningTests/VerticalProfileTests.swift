import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

/// Flat terrain at a fixed elevation.
struct FlatElevationProvider: ElevationProvider {
    var elevation: Double
    func elevationFt(at coordinate: Coordinate) -> Double? { elevation }
}

/// Elevation provider that has no data anywhere.
struct NoDataElevationProvider: ElevationProvider {
    func elevationFt(at coordinate: Coordinate) -> Double? { nil }
}

/// Synthetic routes due east of `Fixtures.origin`; x/y are NM east/north of the origin.
@Suite struct VerticalProfileTests {
    let builder = VerticalProfileBuilder()

    func at(_ x: Double, _ y: Double) -> Coordinate {
        LocalProjection(origin: Fixtures.origin).unproject(PlanePoint(x: x, y: y))
    }

    func box(_ xMin: Double, _ xMax: Double, _ yMin: Double = -3, _ yMax: Double = 3) -> [Coordinate] {
        Fixtures.rectangle(center: Fixtures.origin, xMin: xMin, xMax: xMax, yMin: yMin, yMax: yMax)
    }

    @Test func samplesEveryHalfNauticalMile() throws {
        let route = Fixtures.eastRoute(legs: [12, 8], cruise: 2000)
        let profile = builder.build(route: route)
        #expect(approx(profile.totalDistanceNM, 20, 1e-6))
        #expect(profile.samples.count == 41)
        #expect(profile.samples.first?.distanceNM == 0)
        #expect(approx(profile.samples.last?.distanceNM ?? 0, 20, 1e-6))
        #expect(approx(profile.samples[3].distanceNM, 1.5))
        #expect(profile.samples.allSatisfy { approx($0.plannedAltitudeFt, 2000) })
        #expect(profile.samples.allSatisfy { $0.terrainFt == nil && $0.heightAboveTerrainFt == nil })
        // Leg index: the sample at 12.5 NM is on the second leg, the one at 11.5 NM on the first.
        #expect(profile.samples[23].legIndex == 0)
        #expect(profile.samples[25].legIndex == 1)
        #expect(profile.waypointMarkers.map(\.label) == ["DEP", "WP1", "DEST"])
        #expect(approx(profile.waypointMarkers[1].distanceNM, 12, 1e-6))
        #expect(profile.conflicts.isEmpty && !profile.hasConflicts)
        #expect(profile.legMSAs.count == 2)
        #expect(profile.legMSAs.allSatisfy { $0.msaFt == nil && !$0.isBelowMSA })

        // A non-multiple length ends with an extra sample at the destination.
        let odd = builder.build(route: Fixtures.eastRoute(legs: [10.2]))
        #expect(odd.samples.count == 22)
        #expect(approx(odd.samples.last?.distanceNM ?? 0, 10.2, 1e-6))

        // The sample cap stretches the spacing: 20 NM with at most 11 samples → 2 NM.
        let capped = VerticalProfileBuilder(options: VerticalProfileOptions(maximumSamples: 11)).build(route: route)
        #expect(capped.samples.count == 11)
        #expect(approx(capped.samples[1].distanceNM, 2, 1e-9))
        #expect(approx(capped.samples.last?.distanceNM ?? 0, 20, 1e-6))
    }

    @Test func usesTheNavLogClimbAndDescent() throws {
        let route = Fixtures.eastRoute(legs: [30])
        let log = NavLogCalculator(aircraft: Fixtures.c172, magneticModel: FixedMagneticModel(0))
            .calculate(route: route, departureTime: Fixtures.summerMorning)
        let profile = builder.build(route: route, navLog: log)
        // Climb at 480 ft/NM from 0 ft: 1200 ft at 2.5 NM, cruise 3000 ft, descent to 1000 ft at the destination.
        #expect(approx(profile.samples[0].plannedAltitudeFt, 0))
        #expect(approx(profile.samples[5].plannedAltitudeFt, 1200, 1e-6))
        #expect(approx(profile.samples[30].plannedAltitudeFt, 3000))
        #expect(approx(profile.samples.last?.plannedAltitudeFt ?? 0, 1000, 1e-6))
        #expect(profile.altitudeProfile == log.altitudeProfile)
    }

    @Test func airspaceSlabsAndConflicts() throws {
        // Route 20 NM due east at 2000 ft (flat profile, no NavLog).
        let route = Fixtures.eastRoute(legs: [20], cruise: 2000)
        let ctr = Fixtures.airspace("EBXX CTR", .ctr, .d, lower: .ground, upper: .feetMSL(1500), ring: box(5, 10))
        let tma = Fixtures.airspace("EBXX TMA", .tma, .d, lower: .feetMSL(1500), upper: .flightLevel(55), ring: box(8, 15))
        let danger = Fixtures.airspace("EBD99", .danger, .unclassified, lower: .ground, upper: .feetMSL(3000), ring: box(16, 18))
        let fir = Fixtures.airspace("EBBU FIR", .fir, .g, lower: .ground, upper: .flightLevel(195), ring: box(-50, 50, -50, 50))
        let far = Fixtures.airspace("FAR", .ctr, .d, lower: .ground, upper: .feetMSL(2500), ring: box(5, 10, 20, 30))
        let profile = builder.build(route: route, airspaces: [danger, far, fir, tma, ctr])

        #expect(profile.slabs.map(\.airspace.id) == ["EBXX CTR", "EBXX TMA", "EBD99"])
        let ctrSlab = profile.slabs[0]
        #expect(approx(ctrSlab.startDistanceNM, 5, 0.03) && approx(ctrSlab.endDistanceNM, 10, 0.03))
        #expect(ctrSlab.lowerFt == 0 && ctrSlab.upperFt == 1500)
        #expect(!ctrSlab.isPenetrated) // 2000 ft is above the CTR
        #expect(ctrSlab.label == "EBXX CTR (D) GND – 1500 ft")
        let tmaSlab = profile.slabs[1]
        #expect(approx(tmaSlab.upperFt, 5500, 1e-9)) // FL055 at standard QNH
        #expect(tmaSlab.isPenetrated)
        #expect(tmaSlab.penetrationIntervals.count == 1)
        #expect(approx(tmaSlab.penetrationIntervals[0].lowerBound, 8, 0.03))
        #expect(approx(tmaSlab.penetrationIntervals[0].upperBound, 15, 0.03)) // flat-earth rectangle vs great circle
        #expect(tmaSlab.startLegIndex == 0 && tmaSlab.endLegIndex == 0)

        let airspaceConflicts = profile.conflicts(of: .airspace)
        #expect(airspaceConflicts.map { $0.airspace?.id } == ["EBXX TMA", "EBD99"])
        #expect(airspaceConflicts[0].message.contains("clearance/permission required"))
        #expect(airspaceConflicts[1].message.contains("check activation"))
        #expect(approx(airspaceConflicts[1].startDistanceNM, 16, 0.03))
        #expect(approx(airspaceConflicts[0].plannedAltitudeFt, 2000))
        #expect(airspaceConflicts[0].relatedID == "EBXX TMA")
        #expect(airspaceConflicts[0].shortfallFt == nil)

        // Low QNH lowers the FL055 limit: 5500 + (1000 − 1013.25)·27 = 5142.25 ft.
        let lowQNH = VerticalProfileBuilder(options: VerticalProfileOptions(qnhHPa: 1000))
            .build(route: route, airspaces: [tma])
        #expect(approx(lowQNH.slabs.first?.upperFt ?? 0, 5142.25, 1e-6))

        // Including FIRs is possible; the chart ceiling keeps UNL finite.
        let unl = Fixtures.airspace("EBR1", .restricted, .unclassified, lower: .feetMSL(2500), upper: .unlimited, ring: box(2, 4))
        let withUNL = VerticalProfileBuilder(options: VerticalProfileOptions(excludedSlabTypes: []))
            .build(route: route, airspaces: [unl, fir])
        #expect(withUNL.slabs.count == 2)
        let unlSlab = try #require(withUNL.slabs.first { $0.airspace.id == "EBR1" })
        #expect(unlSlab.upperFt == .infinity && unlSlab.upperFtForDisplay(ceiling: 6000) == 6000)
        #expect(!unlSlab.isPenetrated) // 2000 ft is below the 2500 ft base
        #expect(withUNL.conflicts.isEmpty)
    }

    @Test func aglLimitsUseTheTerrainBelow() throws {
        let route = Fixtures.eastRoute(legs: [20], cruise: 2000)
        let rmz = Fixtures.airspace("EBXX RMZ", .rmz, .g, lower: .feetAGL(1000), upper: .feetAGL(2500), ring: box(10, 16))
        let terrain = RidgeElevationProvider(origin: Fixtures.origin, ridgeFt: 900, baseFt: 100)
        let profile = builder.build(route: route, elevationProvider: terrain, airspaces: [rmz])
        let slab = try #require(profile.slabs.first)
        // Lowest base over the 100 ft plain, highest top over the 900 ft ridge.
        #expect(approx(slab.lowerFt, 1100) && approx(slab.upperFt, 3400))
        #expect(slab.isPenetrated)
        // An RMZ needs no clearance and is not special-use: no conflict.
        #expect(profile.conflicts(of: .airspace).isEmpty)
        #expect(!VerticalProfileBuilder.isConflictAirspace(rmz))
    }

    @Test func terrainConflictAndMSA() throws {
        // 20 NM at 2500 ft over a 2300 ft ridge between 12 and 14 NM (needs 2800 ft).
        let route = Fixtures.eastRoute(legs: [20], cruise: 2500)
        let terrain = RidgeElevationProvider(origin: Fixtures.origin)
        let profile = builder.build(route: route, elevationProvider: terrain)
        let conflicts = profile.conflicts(of: .terrain)
        #expect(conflicts.count == 1)
        let c = try #require(conflicts.first)
        #expect(c.startDistanceNM >= 12 - 1e-6 && c.startDistanceNM <= 12.5 + 1e-6)
        #expect(c.endDistanceNM >= 13.5 - 1e-6 && c.endDistanceNM <= 14 + 1e-6)
        #expect(approx(c.requiredAltitudeFt ?? 0, 2800))
        #expect(approx(c.shortfallFt ?? 0, 300))
        #expect(approx(c.plannedAltitudeFt, 2500))
        #expect(c.message.contains("2300 ft"))
        #expect(profile.highestTerrainFt == 2300)
        #expect(approx(profile.samples[0].heightAboveTerrainFt ?? 0, 2400))

        // MSA: 2300 + 1000 = 3300 ft; planned 2500 ft is below it.
        let msa = try #require(profile.legMSAs.first)
        #expect(msa.msaFt == 3300 && msa.highestTerrainFt == 2300)
        #expect(msa.isBelowMSA && !msa.isObstacleControlled)

        // At 3000 ft there is no conflict but still below the MSA.
        let higher = builder.build(route: Fixtures.eastRoute(legs: [20], cruise: 3000), elevationProvider: terrain)
        #expect(higher.conflicts.isEmpty)
        #expect(higher.legMSAs.first?.isBelowMSA == true)

        // MSA rounding: terrain 1543 ft → 2543 → 2600 ft.
        let plain = builder.build(route: route, elevationProvider: FlatElevationProvider(elevation: 1543))
        #expect(plain.legMSAs.first?.msaFt == 2600)
        #expect(plain.legMSAs.first?.isBelowMSA == true)
        // 2500 ft is more than 500 ft above the 1543 ft plain: no terrain conflict.
        #expect(plain.conflicts(of: .terrain).isEmpty)

        // The ridge lies 3 NM north of the route: no conflict but it still sets the MSA (5 NM corridor).
        let north = RidgeElevationProvider(origin: Fixtures.point(Fixtures.origin, 0, 3))
        let offset = builder.build(route: route, elevationProvider: north)
        #expect(offset.conflicts.isEmpty)
        #expect(offset.legMSAs.first?.msaFt == 3300)

        // Without terrain data: no MSA and no conflict.
        let noData = builder.build(route: route, elevationProvider: NoDataElevationProvider())
        #expect(noData.legMSAs.first?.msaFt == nil && noData.conflicts.isEmpty)
        #expect(noData.highestTerrainFt == nil)
    }

    @Test func terrainNearTheAerodromesIsExempt() throws {
        // A 2300 ft ridge 12–14 NM from the start of a 13.5 NM route: the ridge is within 2 NM of the destination.
        let route = Fixtures.eastRoute(legs: [13.5], cruise: 2500)
        let terrain = RidgeElevationProvider(origin: Fixtures.origin)
        #expect(builder.build(route: route, elevationProvider: terrain).conflicts.isEmpty)
        let strict = VerticalProfileBuilder(options: VerticalProfileOptions(terminalExemptionNM: 0))
        #expect(strict.build(route: route, elevationProvider: terrain).conflicts(of: .terrain).count == 1)
    }

    @Test func obstacleConflictsAreGroupedAndFiltered() throws {
        let route = Fixtures.eastRoute(legs: [20], cruise: 2500)
        let ground = FlatElevationProvider(elevation: 100)
        let turbine1 = Obstacle(id: "WT1", type: .windTurbine, coordinate: at(16, 0.5), elevationFt: 2100, heightAGLFt: 650,
                                lighted: true, name: "Windpark Oost")
        let turbine2 = Obstacle(id: "WT2", type: .windTurbine, coordinate: at(16.3, -0.4), elevationFt: 2050, heightAGLFt: 600)
        let mastOutside = Obstacle(id: "M1", type: .mast, coordinate: at(8, 1.5), elevationFt: 2200, heightAGLFt: 700)
        let nearDest = Obstacle(id: "M2", type: .mast, coordinate: at(19.5, 0.2), elevationFt: 2400, heightAGLFt: 900)
        let low = Obstacle(id: "C1", type: .chimney, coordinate: at(5, 0.2), elevationFt: 1900, heightAGLFt: 400)
        let farAway = Obstacle(id: "F1", type: .tower, coordinate: at(10, 30), elevationFt: 5000, heightAGLFt: 400)
        let broken = Obstacle(id: "BAD", type: .other, coordinate: at(10, 0), elevationFt: .nan, heightAGLFt: .nan)
        let profile = builder.build(route: route, elevationProvider: ground,
                                    obstacles: [turbine1, turbine2, mastOutside, nearDest, low, farAway, broken])

        let conflicts = profile.conflicts(of: .obstacle)
        #expect(conflicts.count == 1)
        let c = try #require(conflicts.first)
        #expect(c.obstacle?.id == "WT1")
        #expect(approx(c.startDistanceNM, 16, 0.05) && approx(c.endDistanceNM, 16.3, 0.05))
        #expect(approx(c.requiredAltitudeFt ?? 0, 2600) && approx(c.shortfallFt ?? 0, 100))
        #expect(c.message.contains("Windpark Oost") && c.message.contains("(2 obstacles)"))

        // Samples carry the nearby obstacles (1 NM corridor) but not the mast 1.5 NM off track.
        #expect(profile.samples.contains { $0.highestObstacle?.id == "WT1" })
        #expect(!profile.samples.contains { $0.highestObstacle?.id == "M1" })
        #expect(profile.highestObstacle?.id == "M2")

        // MSA: the mast 1.5 NM off track (inside the 5 NM corridor) is included; the highest is M2 2400 → 3400 ft.
        let msa = try #require(profile.legMSAs.first)
        #expect(msa.msaFt == 3400 && msa.highestObstacle?.id == "M2")
        #expect(msa.isObstacleControlled && msa.isBelowMSA)

        // Chart ceiling: planned 2500 ft (above the 2400 ft mast) + 1000 = 3500 ft.
        #expect(profile.suggestedChartCeilingFt == 3500)
    }

    @Test func degenerateRoutes() throws {
        let empty = builder.build(route: Route(name: "Empty", waypoints: []))
        #expect(empty.samples.isEmpty && empty.legMSAs.isEmpty && empty.totalDistanceNM == 0)

        let single = Route(name: "One", waypoints: [RouteWaypoint(name: "EBAW", kind: .airport, coordinate: Fixtures.ebaw.coordinate)],
                           cruiseAltitudeFt: 2000)
        let one = builder.build(route: single, elevationProvider: FlatElevationProvider(elevation: 39))
        #expect(one.samples.count == 1 && one.legMSAs.isEmpty && one.conflicts.isEmpty)
        #expect(one.waypointMarkers.count == 1)

        // Silly options do not crash.
        let silly = VerticalProfileBuilder(options: VerticalProfileOptions(sampleSpacingNM: .nan, obstacleCorridorNM: -1,
                                                                           terrainClearanceFt: .infinity, msaCorridorNM: .nan,
                                                                           msaTerrainSampleSpacingNM: 0, terminalExemptionNM: .nan,
                                                                           maximumSamples: -5))
        let p = silly.build(route: Fixtures.eastRoute(legs: [10]), elevationProvider: FlatElevationProvider(elevation: 100))
        #expect(!p.samples.isEmpty && p.samples.count <= 2)
        #expect(p.legMSAs.first?.msaFt == 1100)
    }
}
