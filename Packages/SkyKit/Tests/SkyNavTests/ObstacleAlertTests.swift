import Foundation
import Testing
import SkyCore
@testable import SkyNav

private typealias F = NavFixtures

/// A point `nm` north (negative: south) of `base` on its meridian, optionally offset east.
private func north(of base: Coordinate, _ nm: Double, eastNM: Double = 0) -> Coordinate {
    let p = Coordinate(base.latitude + nm / nmPerDegreeLatitude, base.longitude)
    return eastNM == 0 ? p : Geodesy.destination(from: p, bearing: eastNM > 0 ? 90 : 270, distanceNM: abs(eastNM))
}

private let here = Coordinate(50.70, 3.90)  // open country between Ath and Enghien

private func turbine(_ id: String, _ c: Coordinate, top: Double, name: String? = nil, type: ObstacleType = .windTurbine) -> Obstacle {
    Obstacle(id: id, type: type, coordinate: c, elevationFt: top, heightAGLFt: 500, lighted: true, name: name)
}

private func engine(_ configure: (inout ObstacleAlertConfiguration) -> Void = { _ in },
                    terrain: (any ElevationProvider)? = nil) -> ObstacleAlertEngine {
    var c = ObstacleAlertConfiguration()
    configure(&c)
    return ObstacleAlertEngine(configuration: c, elevationProvider: terrain, magneticModel: F.fixedVariation)
}

@Suite struct ObstacleAlertTests {
    @Test func obstacleAheadAboveYouIsWarning() throws {
        let o = turbine("T1", north(of: here, 1), top: 1100)
        let alerts = engine().evaluate(F.state(here, alt: 1000, gs: 120, trk: 0), obstacles: [o])
        let a = try #require(alerts.first)
        #expect(alerts.count == 1)
        #expect(a.id == "obstacle-T1")
        #expect(a.source == .obstacle(o))
        #expect(!a.isTerrain)
        #expect(a.level == .warning)
        #expect(near(a.distanceNM, 1, 1e-6))
        #expect(near(a.timeToReachSeconds, 30, 1e-6))
        #expect(nearAngle(a.bearingTrue, 0, 1e-6))
        #expect(nearAngle(a.bearingMagnetic, 358, 1e-6))
        #expect(a.clockPosition == 12)
        #expect(near(a.clearanceFt, -100))
        #expect(near(a.predictedAltitudeFt, 1000))
        #expect(a.text == "Wind turbine · 1.0 NM at 12 o'clock · top 1100 ft · 100 ft above you")
        #expect(a.speechText == "Obstacle ahead, 12 o'clock, 1 mile, above your altitude")
    }

    @Test func clearanceAndTimeDecideTheLevel() throws {
        let e = engine()
        let state = F.state(here, alt: 1000, gs: 120, trk: 0)
        // Top 200 ft below the aircraft: caution.
        let below = try #require(e.evaluate(state, obstacles: [turbine("A", north(of: here, 1), top: 800, name: "Estinnes")]).first)
        #expect(below.level == .caution)
        #expect(near(below.clearanceFt, 200))
        #expect(below.text == "Wind turbine Estinnes · 1.0 NM at 12 o'clock · top 800 ft · 200 ft below you")
        #expect(below.speechText == "Obstacle, 12 o'clock, 1 mile, 200 feet below")
        // Top 400 ft below: no alert (clearance > 300 ft).
        #expect(e.evaluate(state, obstacles: [turbine("B", north(of: here, 1), top: 600)]).isEmpty)
        // Above the aircraft but 3 NM ahead (90 s > 60 s): caution.
        let far = try #require(e.evaluate(state, obstacles: [turbine("C", north(of: here, 3), top: 1100)]).first)
        #expect(far.level == .caution)
        #expect(near(far.timeToReachSeconds, 90, 1e-6))
        // Beyond the 2-minute corridor (4 NM at 120 kt).
        #expect(e.evaluate(state, obstacles: [turbine("D", north(of: here, 4.5), top: 1100)]).isEmpty)
        // Outside the ±0.5 NM corridor.
        #expect(e.evaluate(state, obstacles: [turbine("E", north(of: here, 1, eastNM: 0.8), top: 1100)]).isEmpty)
        let edge = try #require(e.evaluate(state, obstacles: [turbine("F", north(of: here, 1, eastNM: 0.45), top: 1100)]).first)
        #expect(edge.clockPosition == 1)
    }

    @Test func proximityRadiusCatchesObstaclesBehind() throws {
        let o = turbine("M", north(of: here, -0.2), top: 1050, type: .mast)
        let a = try #require(engine().evaluate(F.state(here, alt: 1000, gs: 120, trk: 0), obstacles: [o]).first)
        #expect(a.timeToReachSeconds == 0)
        #expect(a.clockPosition == 6)
        #expect(a.level == .warning)
        #expect(a.text.hasPrefix("Mast · 0.2 NM at 6 o'clock"))
        #expect(a.speechText == "Obstacle close, 6 o'clock, 0.2 miles, above your altitude")
    }

    @Test func descentIsExtrapolatedClimbIsNotCredited() throws {
        // 1500 ft descending 500 ft/min: at the obstacle (30 s) 1250 ft, top 1300 ft.
        let o = turbine("T", north(of: here, 1), top: 1300)
        let descending = try #require(engine().evaluate(F.state(here, alt: 1500, gs: 120, trk: 0, vs: -500), obstacles: [o]).first)
        #expect(near(descending.predictedAltitudeFt, 1250, 1e-6))
        #expect(near(descending.clearanceFt, -50, 1e-6))
        #expect(descending.level == .warning)
        // Climbing 1000 ft/min from 1000 ft towards a 1100 ft top: no credit by default.
        let low = turbine("T", north(of: here, 1), top: 1100)
        let climbing = F.state(here, alt: 1000, gs: 120, trk: 0, vs: 1000)
        let a = try #require(engine().evaluate(climbing, obstacles: [low]).first)
        #expect(near(a.predictedAltitudeFt, 1000))
        #expect(a.level == .warning)
        // With credit: 1500 ft at the obstacle → 400 ft clear → no alert.
        #expect(engine({ $0.creditClimb = true }).evaluate(climbing, obstacles: [low]).isEmpty)
    }

    @Test func noAlertsWhenSlowOrWithoutAltitude() {
        let o = turbine("T", north(of: here, 0.1), top: 1100)
        #expect(engine().evaluate(F.state(here, alt: 1000, gs: 20, trk: 0), obstacles: [o]).isEmpty)
        #expect(engine().evaluate(F.state(here, alt: nil, gs: 120, trk: 0), obstacles: [o]).isEmpty)
        #expect(engine().evaluate(F.state(here, alt: 1000, gs: nil, trk: 0), obstacles: [o]).isEmpty)
        let broken = Obstacle(id: "X", type: .other, coordinate: Coordinate(.nan, 3.9), elevationFt: 5000, heightAGLFt: 0)
        let infinite = Obstacle(id: "Y", type: .other, coordinate: north(of: here, 0.5), elevationFt: .infinity, heightAGLFt: 0)
        #expect(engine().evaluate(F.state(here, alt: 1000, gs: 120, trk: 0), obstacles: [broken, infinite]).isEmpty)
        // Without a track only the proximity radius applies.
        let close = engine().evaluate(F.state(here, alt: 1000, gs: 60, trk: nil), obstacles: [o])
        #expect(close.count == 1)
        #expect(close.first?.clockPosition == nil)
    }

    @Test func alertsAreSortedWarningFirst() {
        let state = F.state(here, alt: 1000, gs: 120, trk: 0)
        let alerts = engine().evaluate(state, obstacles: [turbine("far", north(of: here, 3), top: 1100),
                                                          turbine("near", north(of: here, 0.5), top: 900),
                                                          turbine("tall", north(of: here, 1.5), top: 1200)])
        #expect(alerts.map(\.id) == ["obstacle-tall", "obstacle-near", "obstacle-far"])
        #expect(alerts.map(\.level) == [.warning, .caution, .caution])
    }
}

@Suite struct TerrainAlertTests {
    @Test func flatTerrainClearance() throws {
        let state = F.state(here, alt: 1000, gs: 120, trk: 0)
        #expect(engine(terrain: ConstantElevationProvider(600)).evaluate(state, obstacles: []).isEmpty)
        let caution = try #require(engine(terrain: ConstantElevationProvider(900)).evaluate(state, obstacles: []).first)
        #expect(caution.isTerrain)
        #expect(caution.id == "terrain")
        #expect(caution.level == .caution, "100 ft clearance is not below the 100 ft warning threshold")
        let warning = try #require(engine(terrain: ConstantElevationProvider(950)).evaluate(state, obstacles: []).first)
        #expect(warning.level == .warning)
        #expect(warning.distanceNM == 0)
        #expect(warning.text == "Terrain below · elevation 950 ft · clearance 50 ft")
        #expect(warning.speechText == "Terrain below, 50 feet clearance")
        let atAltitude = try #require(engine(terrain: ConstantElevationProvider(1020)).evaluate(state, obstacles: []).first)
        #expect(atAltitude.speechText == "Terrain at your altitude")
        #expect(near(atAltitude.clearanceFt, -20))
    }

    @Test func risingGroundAhead() throws {
        // Ground rises to 1100 ft 0.6 NM ahead; samples every 0.25 NM → first in conflict at 0.75 NM.
        let ridge = RidgeElevationProvider(latitude: here.latitude + 0.01, lowFt: 200, highFt: 1100)
        let a = try #require(engine(terrain: ridge).evaluate(F.state(here, alt: 1000, gs: 120, trk: 0), obstacles: []).first)
        #expect(a.level == .warning)
        #expect(near(a.distanceNM, 0.75, 1e-9))
        #expect(near(a.timeToReachSeconds, 22.5, 1e-9))
        #expect(near(a.clearanceFt, -100))
        #expect(a.text == "Terrain ahead 0.8 NM · elevation 1100 ft · clearance -100 ft")
        #expect(a.speechText == "Terrain ahead, above your altitude")
        // Flying away from the ridge.
        #expect(engine(terrain: ridge).evaluate(F.state(here, alt: 1000, gs: 120, trk: 180), obstacles: []).isEmpty)
        // Inhibited near an aerodrome, and when switched off.
        #expect(engine(terrain: ridge).evaluate(F.state(here, alt: 1000, gs: 120, trk: 0), obstacles: [],
                                                terrainInhibitNear: [north(of: here, 1.5)]).isEmpty)
        #expect(engine({ $0.terrainEnabled = false }, terrain: ridge)
            .evaluate(F.state(here, alt: 1000, gs: 120, trk: 0), obstacles: []).isEmpty)
    }

    @Test func configurationDecodesLeniently() throws {
        let json = #"{"lookAheadMinutes": 3, "corridorHalfWidthNM": null, "creditClimb": "yes"}"#
        let c = try JSONDecoder().decode(ObstacleAlertConfiguration.self, from: Data(json.utf8))
        #expect(c.lookAheadMinutes == 3)
        #expect(c.corridorHalfWidthNM == 0.5)
        #expect(c.creditClimb == false)
    }
}

@Suite struct ObstacleAlertMonitorTests {
    @Test func hysteresisAndAcknowledgement() {
        var monitor = ObstacleAlertMonitor(engine: engine())
        let caution = turbine("C", north(of: here, 1), top: 800)
        var u = monitor.update(F.state(here, alt: 1000, gs: 120, trk: 0, t: 0), obstacles: [caution])
        #expect(u.alerts.isEmpty, "a caution must persist 1 s")
        u = monitor.update(F.state(here, alt: 1000, gs: 120, trk: 0, t: 1), obstacles: [caution])
        #expect(u.newAlerts.map(\.id) == ["obstacle-C"])
        monitor.acknowledgeAll()
        #expect(monitor.alerts.first?.isAcknowledged == true)
        let warning = turbine("C", north(of: here, 1), top: 1100)
        u = monitor.update(F.state(here, alt: 1000, gs: 120, trk: 0, t: 2), obstacles: [warning])
        #expect(u.newAlerts.map(\.level) == [.warning], "escalation is announced despite the acknowledgement")
        monitor.acknowledge(alertID: "obstacle-C")
        u = monitor.update(F.state(here, alt: 1000, gs: 120, trk: 0, t: 3), obstacles: [])
        #expect(u.alerts.count == 1)
        #expect(u.highestLevel == .warning)
        u = monitor.update(F.state(here, alt: 1000, gs: 120, trk: 0, t: 11), obstacles: [])
        #expect(u.alerts.isEmpty)
        #expect(u.highestLevel == nil)
        #expect(u.clearedAlertIDs == ["obstacle-C"])
        monitor.reset()
        #expect(monitor.alerts.isEmpty)
    }
}
