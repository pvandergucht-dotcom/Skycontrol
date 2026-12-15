import Foundation
import SkyCore

/// Computes a navigation log (PLOG) for a route and aircraft.
///
/// Method
/// - Courses are initial great-circle true courses (`Route.legs`); the magnetic
///   variation is evaluated at each leg midpoint for the departure date.
/// - Winds come from the `WindProvider` at the leg midpoint, at the leg's planned
///   altitude (cruise) or at the mean altitude of the climb/descent portion, at the
///   time the aircraft is estimated to pass the midpoint (still-air estimate).
///   With no provider the air is calm.
/// - The vertical profile is the highest profile that never exceeds the planned leg
///   altitudes, starts at the departure elevation, ends at destination elevation +
///   pattern height and respects the climb and descent gradients
///   (rate × 60 / ground speed, ft per NM). Consequences:
///   - The top of climb (TOC) may fall on a later leg when a leg is short.
///   - A mid-route climb starts at the waypoint where the higher leg begins.
///   - A mid-route descent is planned to reach the lower altitude AT the waypoint
///     where the lower leg begins (conservative for airspace with a lower base).
///   - On short routes the climb may meet the descent before the planned altitude is
///     reached (`NavLogVerticalPoint.reachesPlannedAltitude == false`).
/// - Climb, cruise and descent portions burn `climbFuelLph`, `cruiseFuelLph` and
///   `descentFuelLph` respectively. Taxi fuel is NOT included (see `FuelPlanner`).
/// - Times start at take-off (`departureTime`); add taxi time yourself.
public struct NavLogCalculator: Sendable {
    public var aircraft: AircraftProfile
    public var windProvider: (any WindProvider)?
    public var magneticModel: any MagneticModel
    public var options: NavLogOptions

    public init(aircraft: AircraftProfile, windProvider: (any WindProvider)? = nil,
                magneticModel: any MagneticModel = MagneticVariation.defaultModel,
                options: NavLogOptions = NavLogOptions()) {
        self.aircraft = aircraft
        self.windProvider = windProvider
        self.magneticModel = magneticModel
        self.options = options
    }

    /// Computes the nav log for `route` with take-off at `departureTime`
    /// (defaults to `route.plannedDeparture`, else now).
    public func calculate(route: Route, departureTime: Date? = nil) -> NavLog {
        let etd = departureTime ?? route.plannedDeparture ?? Date()
        let geo = PlanningRouteGeometry(route: route)
        let perf = aircraft.performance
        let n = geo.legs.count

        let depElev = Self.finite(options.departureElevationFt ?? route.departure?.elevationFt ?? 0)
        let destElev: Double = route.destination == nil
            ? depElev
            : Self.finite(options.destinationElevationFt ?? route.destination?.elevationFt ?? 0)
        let pattern = Self.finite(options.patternAltitudeAboveDestinationFt)
        let descentTarget = destElev + max(0, pattern)

        guard n > 0 else {
            let profile = route.waypoints.isEmpty ? NavLogAltitudeProfile(points: [])
                : NavLogAltitudeProfile(points: [NavLogProfilePoint(distanceNM: 0, altitudeFt: depElev)])
            return NavLog(routeID: route.id, routeTitle: route.title, departureTime: etd, legs: [], verticalPoints: [],
                          altitudeProfile: profile, departureElevationFt: depElev, destinationElevationFt: destElev,
                          descentTargetAltitudeFt: descentTarget, fuelAtTakeoffL: options.fuelAtTakeoffL,
                          totalDistanceNM: 0, totalTimeSeconds: 0, totalFuelL: 0, arrivalTime: etd)
        }

        let cruiseTAS = Self.finite(perf.cruiseTASKt)
        let climbTAS = Self.finite(perf.climbTASKt)
        let descentTAS = Self.finite(perf.descentTASKt)

        // Per-leg context: midpoint, estimated time over the midpoint, target altitude, variation.
        var midCoords: [Coordinate] = []
        var midTimes: [Date] = []
        var targets: [Double] = []
        var variations: [Double] = []
        var courses: [Double] = []
        for (k, leg) in geo.legs.enumerated() {
            let mid = Geodesy.interpolate(leg.from.coordinate, leg.to.coordinate, fraction: 0.5)
            midCoords.append(mid)
            let stillAir = cruiseTAS > 0 ? (geo.starts[k] + geo.legLength(k) / 2) / cruiseTAS * 3600 : 0
            midTimes.append(etd.addingTimeInterval(stillAir.isFinite ? stillAir : 0))
            targets.append(Self.finite(leg.altitudeFt))
            let v = magneticModel.variation(at: mid, date: etd)
            variations.append(v.isFinite ? v : 0)
            courses.append(leg.trueCourse.isFinite ? leg.trueCourse : 0)
        }

        func wind(_ k: Int, _ altitudeFt: Double) -> Wind {
            guard let provider = windProvider,
                  let w = provider.wind(at: midCoords[k], altitudeFt: altitudeFt, time: midTimes[k]),
                  w.speedKt.isFinite, w.directionTrue.isFinite else { return .calm }
            return w
        }

        let cruiseSolutions = (0..<n).map { k in
            NavLogWindTriangle.solve(trueCourse: courses[k], trueAirspeedKt: cruiseTAS, wind: wind(k, targets[k]))
        }
        var climbSolutions = [NavLogWindSolution?](repeating: nil, count: n)
        var descentSolutions = [NavLogWindSolution?](repeating: nil, count: n)

        // MARK: Vertical profile per leg
        var legPoints: [[NavLogProfilePoint]] = []
        if options.modelClimbAndDescent {
            // Forward pass: climb-limited profile that never exceeds the planned altitude.
            var forward: [[NavLogProfilePoint]] = []
            var a = depElev
            for k in 0..<n {
                let s0 = geo.starts[k], length = geo.legLength(k), target = targets[k]
                var pts: [NavLogProfilePoint] = []
                if a > target { a = target }
                pts.append(NavLogProfilePoint(distanceNM: s0, altitudeFt: a))
                if a < target - 1e-6 {
                    let sol = NavLogWindTriangle.solve(trueCourse: courses[k], trueAirspeedKt: climbTAS,
                                                       wind: wind(k, (a + target) / 2))
                    climbSolutions[k] = sol
                    let g = Self.gradient(rateFpm: perf.climbRateFpm, solution: sol)
                    let need = g.isInfinite ? 0 : (target - a) / g
                    if need < length - 1e-9 {
                        pts.append(NavLogProfilePoint(distanceNM: s0 + max(0, need), altitudeFt: target))
                        pts.append(NavLogProfilePoint(distanceNM: s0 + length, altitudeFt: target))
                        a = target
                    } else {
                        a = min(target, a + g * length)
                        pts.append(NavLogProfilePoint(distanceNM: s0 + length, altitudeFt: a))
                    }
                } else {
                    pts.append(NavLogProfilePoint(distanceNM: s0 + length, altitudeFt: a))
                }
                forward.append(pts)
            }
            // Backward pass: clip with the descent cone from the destination (and from
            // every lower leg that follows a higher one).
            var final = [[NavLogProfilePoint]](repeating: [], count: n)
            var b = min(forward[n - 1].last?.altitudeFt ?? descentTarget, descentTarget)
            for k in stride(from: n - 1, through: 0, by: -1) {
                let pts = forward[k]
                let sEnd = geo.starts[k] + geo.legLength(k)
                let maxF = pts.map(\.altitudeFt).max() ?? b
                if maxF > b + 1e-6 {
                    let sol = NavLogWindTriangle.solve(trueCourse: courses[k], trueAirspeedKt: descentTAS,
                                                       wind: wind(k, (b + maxF) / 2))
                    descentSolutions[k] = sol
                    let g = Self.gradient(rateFpm: perf.descentRateFpm, solution: sol)
                    final[k] = Self.clip(pts, belowConeEndingAt: sEnd, altitude: b, gradient: g)
                } else {
                    final[k] = pts
                }
                b = final[k].first?.altitudeFt ?? b
            }
            legPoints = final.map(Self.simplify)
        } else {
            for k in 0..<n {
                let s0 = geo.starts[k]
                legPoints.append([NavLogProfilePoint(distanceNM: s0, altitudeFt: targets[k]),
                                  NavLogProfilePoint(distanceNM: s0 + geo.legLength(k), altitudeFt: targets[k])])
            }
        }

        // MARK: Segments, times and fuel
        let cruiseBurn = max(0, Self.finite(perf.cruiseFuelLph))
        let climbBurn = max(0, Self.finite(perf.climbFuelLph))
        let descentBurn = max(0, Self.finite(perf.descentFuelLph))
        var legs: [NavLogLeg] = []
        var cumTime = 0.0, cumFuel = 0.0
        for k in 0..<n {
            let leg = geo.legs[k]
            let pts = legPoints[k]
            var segs: [NavLogSegment] = []
            var usedClimb = false, usedDescent = false
            if pts.count >= 2 {
                for i in 0..<(pts.count - 1) {
                    let p = pts[i], q = pts[i + 1]
                    let d = q.distanceNM - p.distanceNM
                    guard d > 1e-9 else { continue }
                    let da = q.altitudeFt - p.altitudeFt
                    let phase: NavLogPhase = abs(da) < 0.5 ? .cruise : (da > 0 ? .climb : .descent)
                    let sol: NavLogWindSolution
                    let burn: Double
                    switch phase {
                    case .cruise:
                        sol = cruiseSolutions[k]; burn = cruiseBurn
                    case .climb:
                        usedClimb = true
                        sol = climbSolutions[k] ?? NavLogWindTriangle.solve(
                            trueCourse: courses[k], trueAirspeedKt: climbTAS, wind: wind(k, (p.altitudeFt + q.altitudeFt) / 2))
                        burn = climbBurn
                    case .descent:
                        usedDescent = true
                        sol = descentSolutions[k] ?? NavLogWindTriangle.solve(
                            trueCourse: courses[k], trueAirspeedKt: descentTAS, wind: wind(k, (p.altitudeFt + q.altitudeFt) / 2))
                        burn = descentBurn
                    }
                    let gs = sol.effectiveGroundSpeedKt
                    let time = d / gs * 3600
                    let fuel = burn * time / 3600
                    if var last = segs.last, last.phase == phase {
                        last.endDistanceNM = q.distanceNM
                        last.endAltitudeFt = q.altitudeFt
                        last.timeSeconds += time
                        last.fuelL += fuel
                        segs[segs.count - 1] = last
                    } else {
                        segs.append(NavLogSegment(legIndex: k, phase: phase, startDistanceNM: p.distanceNM,
                                                  endDistanceNM: q.distanceNM, startAltitudeFt: p.altitudeFt,
                                                  endAltitudeFt: q.altitudeFt, trueAirspeedKt: sol.trueAirspeedKt,
                                                  groundSpeedKt: gs, timeSeconds: time, fuelL: fuel))
                    }
                }
            }
            // Cumulative offsets.
            for i in segs.indices {
                segs[i].startTimeOffsetSeconds = cumTime
                segs[i].startFuelUsedL = cumFuel
                cumTime += segs[i].timeSeconds
                cumFuel += segs[i].fuelL
            }
            let legTime = segs.reduce(0) { $0 + $1.timeSeconds }
            let legFuel = segs.reduce(0) { $0 + $1.fuelL }
            func dist(_ phase: NavLogPhase) -> Double {
                segs.filter { $0.phase == phase }.reduce(0) { $0 + $1.distanceNM }
            }
            let cruise = cruiseSolutions[k]
            var flyable = cruise.isFlyable
            if usedClimb, let c = climbSolutions[k], !c.isFlyable { flyable = false }
            if usedDescent, let d = descentSolutions[k], !d.isFlyable { flyable = false }
            let variation = variations[k]
            legs.append(NavLogLeg(
                index: k, from: leg.from, to: leg.to,
                trueCourse: courses[k], magneticVariation: variation,
                magneticCourse: Geodesy.normalize(courses[k] - variation),
                altitudeFt: targets[k], wind: cruise.wind, trueAirspeedKt: cruiseTAS,
                windCorrectionAngle: cruise.windCorrectionAngle, trueHeading: cruise.trueHeading,
                magneticHeading: cruise.magneticHeading(variation: variation), groundSpeedKt: cruise.groundSpeedKt,
                headwindKt: cruise.headwindKt, crosswindKt: cruise.crosswindKt,
                distanceNM: geo.legLength(k), timeSeconds: legTime, fuelL: legFuel,
                startDistanceNM: geo.starts[k], cumulativeDistanceNM: geo.starts[k] + geo.legLength(k),
                cumulativeTimeSeconds: cumTime, cumulativeFuelL: cumFuel,
                eta: etd.addingTimeInterval(cumTime),
                remainingFuelL: options.fuelAtTakeoffL.map { $0 - cumFuel },
                startAltitudeFt: pts.first?.altitudeFt ?? targets[k], endAltitudeFt: pts.last?.altitudeFt ?? targets[k],
                climbDistanceNM: dist(.climb), cruiseDistanceNM: dist(.cruise), descentDistanceNM: dist(.descent),
                isFlyable: flyable, segments: segs))
        }

        // MARK: Profile and TOC/TOD
        var profilePoints: [NavLogProfilePoint] = []
        for pts in legPoints {
            for p in pts {
                if let last = profilePoints.last, abs(last.distanceNM - p.distanceNM) < 1e-9,
                   abs(last.altitudeFt - p.altitudeFt) < 1e-6 { continue }
                profilePoints.append(p)
            }
        }
        let allSegments = legs.flatMap(\.segments)
        var vertical: [NavLogVerticalPoint] = []
        if allSegments.count >= 2 {
            for i in 1..<allSegments.count {
                let prev = allSegments[i - 1], next = allSegments[i]
                if prev.phase == .climb && next.phase != .climb {
                    let s = prev.endDistanceNM
                    let pos = geo.position(atDistanceNM: s)
                    let k = prev.legIndex
                    vertical.append(NavLogVerticalPoint(
                        kind: .topOfClimb, distanceFromDepartureNM: s, legIndex: k,
                        distanceIntoLegNM: s - geo.starts[k], coordinate: pos.coordinate, altitudeFt: prev.endAltitudeFt,
                        reachesPlannedAltitude: abs(prev.endAltitudeFt - targets[k]) < 1,
                        timeFromDepartureSeconds: prev.startTimeOffsetSeconds + prev.timeSeconds,
                        eta: etd.addingTimeInterval(prev.startTimeOffsetSeconds + prev.timeSeconds),
                        fuelUsedL: prev.startFuelUsedL + prev.fuelL))
                }
                if prev.phase != .descent && next.phase == .descent {
                    let s = next.startDistanceNM
                    let pos = geo.position(atDistanceNM: s)
                    let k = next.legIndex
                    vertical.append(NavLogVerticalPoint(
                        kind: .topOfDescent, distanceFromDepartureNM: s, legIndex: k,
                        distanceIntoLegNM: s - geo.starts[k], coordinate: pos.coordinate, altitudeFt: next.startAltitudeFt,
                        reachesPlannedAltitude: prev.phase == .cruise || abs(next.startAltitudeFt - targets[prev.legIndex]) < 1,
                        timeFromDepartureSeconds: next.startTimeOffsetSeconds,
                        eta: etd.addingTimeInterval(next.startTimeOffsetSeconds),
                        fuelUsedL: next.startFuelUsedL))
                }
            }
        }

        return NavLog(routeID: route.id, routeTitle: route.title, departureTime: etd, legs: legs,
                      verticalPoints: vertical, altitudeProfile: NavLogAltitudeProfile(points: profilePoints),
                      departureElevationFt: depElev, destinationElevationFt: destElev,
                      descentTargetAltitudeFt: descentTarget, fuelAtTakeoffL: options.fuelAtTakeoffL,
                      totalDistanceNM: geo.totalDistanceNM, totalTimeSeconds: cumTime, totalFuelL: cumFuel,
                      arrivalTime: etd.addingTimeInterval(cumTime))
    }

    // MARK: - Helpers

    static func finite(_ v: Double) -> Double { v.isFinite ? v : 0 }

    /// Climb/descent gradient in ft per NM; infinite (instantaneous) when the rate or TAS is not positive.
    static func gradient(rateFpm: Double, solution: NavLogWindSolution) -> Double {
        guard rateFpm.isFinite, rateFpm > 0, solution.trueAirspeedKt > 0 else { return .infinity }
        return rateFpm * 60 / solution.effectiveGroundSpeedKt
    }

    /// min(F(s), b + g·(sEnd − s)) for a piecewise-linear F given by `pts`.
    static func clip(_ pts: [NavLogProfilePoint], belowConeEndingAt sEnd: Double, altitude b: Double,
                     gradient g: Double) -> [NavLogProfilePoint] {
        guard let lastPoint = pts.last else { return [NavLogProfilePoint(distanceNM: sEnd, altitudeFt: b)] }
        if g.isInfinite {
            var out = pts
            if lastPoint.altitudeFt > b { out.append(NavLogProfilePoint(distanceNM: sEnd, altitudeFt: b)) }
            return out
        }
        func cone(_ s: Double) -> Double { b + g * (sEnd - s) }
        var out: [NavLogProfilePoint] = []
        func add(_ s: Double, _ a: Double) {
            if let l = out.last, abs(l.distanceNM - s) < 1e-12, abs(l.altitudeFt - a) < 1e-9 { return }
            out.append(NavLogProfilePoint(distanceNM: s, altitudeFt: a))
        }
        if pts.count == 1 {
            add(lastPoint.distanceNM, min(lastPoint.altitudeFt, cone(lastPoint.distanceNM)))
            return out
        }
        for i in 0..<(pts.count - 1) {
            let p = pts[i], q = pts[i + 1]
            let bp = cone(p.distanceNM), bq = cone(q.distanceNM)
            let dp = p.altitudeFt - bp, dq = q.altitudeFt - bq
            if dp <= 0 && dq <= 0 {
                add(p.distanceNM, p.altitudeFt); add(q.distanceNM, q.altitudeFt)
            } else if dp >= 0 && dq >= 0 {
                add(p.distanceNM, bp); add(q.distanceNM, bq)
            } else {
                let t = dp / (dp - dq)
                let xs = p.distanceNM + t * (q.distanceNM - p.distanceNM)
                let xa = p.altitudeFt + t * (q.altitudeFt - p.altitudeFt)
                if dp < 0 {
                    add(p.distanceNM, p.altitudeFt); add(xs, xa); add(q.distanceNM, bq)
                } else {
                    add(p.distanceNM, bp); add(xs, xa); add(q.distanceNM, q.altitudeFt)
                }
            }
        }
        return out
    }

    /// Removes duplicate points and interior points on a straight line.
    static func simplify(_ pts: [NavLogProfilePoint]) -> [NavLogProfilePoint] {
        var out: [NavLogProfilePoint] = []
        for p in pts {
            if let l = out.last, abs(l.distanceNM - p.distanceNM) < 1e-12, abs(l.altitudeFt - p.altitudeFt) < 1e-9 { continue }
            if out.count >= 2 {
                let a = out[out.count - 2], b = out[out.count - 1]
                let d1 = b.distanceNM - a.distanceNM, d2 = p.distanceNM - b.distanceNM
                if d1 > 1e-9, d2 > 1e-9 {
                    let m1 = (b.altitudeFt - a.altitudeFt) / d1, m2 = (p.altitudeFt - b.altitudeFt) / d2
                    if abs(m1 - m2) < 1e-6 { out[out.count - 1] = p; continue }
                }
            }
            out.append(p)
        }
        return out
    }
}
