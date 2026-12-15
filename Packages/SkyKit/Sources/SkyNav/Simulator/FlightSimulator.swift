import Foundation
import SkyCore

/// Something that produces position fixes as a function of elapsed time: the route simulator
/// and the track replay. Drive it from a timer with `FlightSimulatorClock`.
public protocol FlightSimulatorFixSource: Sendable {
    /// Total length of the run in seconds of simulated time.
    var duration: TimeInterval { get }
    /// Distance covered by the run, NM.
    var totalDistanceNM: Double { get }
    /// The fix after `elapsed` seconds (clamped to the run; the timestamp keeps advancing).
    func fix(at elapsed: TimeInterval) -> PositionFix?
    /// Elapsed time at which `distance` NM have been covered (for "seek").
    func elapsed(atDistanceNM distance: Double) -> TimeInterval
}

/// Deterministic flight along a route: the ground track follows the legs, the ground speed
/// comes from the wind triangle with the injected `WindProvider`, the altitude climbs and
/// descends at the configured rates to each leg's planned altitude and down to the
/// destination (elevation + `arrivalHeightFt`).
///
/// The whole flight is integrated once at `timeStepSeconds` when the simulator is created;
/// `fix(at:)` then interpolates, so the app can call it from any timer and tests are
/// reproducible. With `includeGroundPhases` the run starts stationary at the departure,
/// accelerates down the first leg to the rotation speed, flies, touches down at the
/// destination (elevation, no arrival height) and brakes to a stop a little beyond the
/// destination point — enough to exercise the flight-phase detector and the logbook.
///
/// This is a demonstration/practice aid; it does not model aircraft performance in detail.
/// When the wind is too strong to make good a track, the ground speed is held at
/// `minimumGroundSpeedKt` so the simulation always progresses.
public struct FlightSimulator: FlightSimulatorFixSource {
    public enum Phase: String, Codable, CaseIterable, Sendable {
        case holding, takeoffRoll, climb, cruise, descent, landingRoll, arrived
    }

    /// One integration step.
    public struct Sample: Hashable, Sendable {
        public var elapsed: TimeInterval
        /// Distance along the route (beyond the route length during the landing roll).
        public var distanceNM: Double
        public var coordinate: Coordinate
        public var altitudeFt: Double
        public var groundSpeedKt: Double
        public var trackTrue: Double
        public var verticalSpeedFpm: Double
        public var legIndex: Int
        public var phase: Phase
    }

    public struct Configuration: Sendable {
        public var cruiseTrueAirspeedKt: Double
        public var climbTrueAirspeedKt: Double
        public var descentTrueAirspeedKt: Double
        /// TAS on the last `finalApproachDistanceNM` (ground phases only).
        public var approachTrueAirspeedKt: Double
        public var climbRateFpm: Double
        public var descentRateFpm: Double
        public var windProvider: any WindProvider
        /// Time of the first fix; nil uses the route's planned departure, else "now".
        public var startTime: Date?
        public var timeStepSeconds: Double = 1
        /// Defaults to the first waypoint's elevation (else 0).
        public var departureElevationFt: Double?
        /// Defaults to the last waypoint's elevation (else the departure elevation).
        public var destinationElevationFt: Double?
        /// Start airborne at this altitude (ignored with ground phases); default: departure elevation.
        public var initialAltitudeFt: Double?
        /// Height above the destination at the end of the run (ignored with ground phases).
        public var arrivalHeightFt: Double = 1000
        public var includeGroundPhases: Bool = false
        public var holdBeforeDepartureSeconds: Double = 0
        public var holdAfterArrivalSeconds: Double = 0
        public var rotationSpeedKt: Double = 55
        public var groundAccelerationKtPerSecond: Double = 3
        public var brakingKtPerSecond: Double = 3
        public var finalApproachDistanceNM: Double = 3
        public var minimumGroundSpeedKt: Double = 5

        public init(cruiseTrueAirspeedKt: Double = 100, climbTrueAirspeedKt: Double = 75, descentTrueAirspeedKt: Double = 105,
                    approachTrueAirspeedKt: Double = 65, climbRateFpm: Double = 600, descentRateFpm: Double = 500,
                    windProvider: any WindProvider = ConstantWindProvider(.calm), startTime: Date? = nil,
                    timeStepSeconds: Double = 1, includeGroundPhases: Bool = false) {
            self.cruiseTrueAirspeedKt = cruiseTrueAirspeedKt
            self.climbTrueAirspeedKt = climbTrueAirspeedKt
            self.descentTrueAirspeedKt = descentTrueAirspeedKt
            self.approachTrueAirspeedKt = approachTrueAirspeedKt
            self.climbRateFpm = climbRateFpm
            self.descentRateFpm = descentRateFpm
            self.windProvider = windProvider
            self.startTime = startTime
            self.timeStepSeconds = timeStepSeconds
            self.includeGroundPhases = includeGroundPhases
        }

        /// Speeds and rates from an aircraft profile.
        public init(performance: AircraftPerformance, windProvider: any WindProvider = ConstantWindProvider(.calm),
                    startTime: Date? = nil, includeGroundPhases: Bool = false) {
            self.init(cruiseTrueAirspeedKt: performance.cruiseTASKt, climbTrueAirspeedKt: performance.climbTASKt,
                      descentTrueAirspeedKt: performance.descentTASKt,
                      approachTrueAirspeedKt: max(performance.vsoKIAS * 1.3, performance.vrKIAS),
                      climbRateFpm: performance.climbRateFpm, descentRateFpm: performance.descentRateFpm,
                      windProvider: windProvider, startTime: startTime, includeGroundPhases: includeGroundPhases)
            rotationSpeedKt = performance.vrKIAS
        }
    }

    public let route: Route
    public let configuration: Configuration
    public let startTime: Date
    /// The integrated flight.
    public let samples: [Sample]
    /// Route length, NM.
    public let totalDistanceNM: Double
    let geometry: FlightSimulatorRouteGeometry

    public init(route: Route, configuration: Configuration = .init()) {
        self.route = route
        self.configuration = configuration
        self.startTime = configuration.startTime ?? route.plannedDeparture ?? Date()
        self.geometry = FlightSimulatorRouteGeometry(route.waypoints.map(\.coordinate).filter(\.isValid))
        self.totalDistanceNM = geometry.total
        self.samples = Self.integrate(route: route, geometry: geometry, configuration: configuration, start: startTime)
    }

    public var duration: TimeInterval { samples.last?.elapsed ?? 0 }

    /// Interpolated sample after `elapsed` seconds (clamped to the run).
    public func sample(at elapsed: TimeInterval) -> Sample? {
        guard let first = samples.first, let last = samples.last else { return nil }
        let e = NavMath.finite(elapsed) ?? 0
        if e <= first.elapsed { return first }
        if e >= last.elapsed { return last }
        var lo = 0, hi = samples.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if samples[mid].elapsed <= e { lo = mid } else { hi = mid }
        }
        let a = samples[lo], b = samples[hi]
        let span = b.elapsed - a.elapsed
        let f = span > 0 ? (e - a.elapsed) / span : 0
        let distance = a.distanceNM + (b.distanceNM - a.distanceNM) * f
        let moving = b.distanceNM - a.distanceNM > 1e-12
        return Sample(elapsed: e, distanceNM: distance,
                      coordinate: moving ? geometry.position(at: distance) : a.coordinate,
                      altitudeFt: a.altitudeFt + (b.altitudeFt - a.altitudeFt) * f,
                      groundSpeedKt: a.groundSpeedKt + (b.groundSpeedKt - a.groundSpeedKt) * f,
                      trackTrue: moving ? geometry.course(at: distance) : a.trackTrue,
                      verticalSpeedFpm: b.verticalSpeedFpm, legIndex: geometry.legIndex(at: distance), phase: b.phase)
    }

    /// The simulated fix after `elapsed` seconds. Position and motion stop at the end of the
    /// run but the timestamp keeps advancing (start time + elapsed).
    public func fix(at elapsed: TimeInterval) -> PositionFix? {
        guard let s = sample(at: elapsed) else { return nil }
        let e = max(0, NavMath.finite(elapsed) ?? 0)
        return PositionFix(timestamp: startTime.addingTimeInterval(e), coordinate: s.coordinate, altitudeFt: s.altitudeFt,
                           groundSpeedKt: s.groundSpeedKt, trackTrue: s.trackTrue, verticalSpeedFpm: s.verticalSpeedFpm,
                           horizontalAccuracyM: 5, verticalAccuracyM: 10, source: .simulator)
    }

    /// First time at which `distance` NM along the route have been flown.
    public func elapsed(atDistanceNM distance: Double) -> TimeInterval {
        guard let first = samples.first, let last = samples.last else { return 0 }
        let d = NavMath.finite(distance) ?? 0
        if d <= first.distanceNM { return first.elapsed }
        if d >= last.distanceNM { return samples.first { $0.distanceNM >= last.distanceNM }?.elapsed ?? last.elapsed }
        var lo = 0, hi = samples.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if samples[mid].distanceNM < d { lo = mid } else { hi = mid }
        }
        let a = samples[lo], b = samples[hi]
        let span = b.distanceNM - a.distanceNM
        let f = span > 0 ? (d - a.distanceNM) / span : 0
        return a.elapsed + (b.elapsed - a.elapsed) * f
    }

    /// Distance flown after `elapsed` seconds.
    public func distanceNM(atElapsed elapsed: TimeInterval) -> Double { sample(at: elapsed)?.distanceNM ?? 0 }

    // MARK: Integration

    static func integrate(route: Route, geometry: FlightSimulatorRouteGeometry, configuration c: Configuration,
                          start: Date) -> [Sample] {
        let waypoints = route.waypoints.filter { $0.coordinate.isValid }
        guard let first = waypoints.first else { return [] }
        let step = NavMath.clamp(NavMath.finite(c.timeStepSeconds) ?? 1, 0.1, 60)
        let minimumGS = max(0.5, NavMath.finite(c.minimumGroundSpeedKt) ?? 5)
        let departureElevation = NavMath.finite(c.departureElevationFt) ?? NavMath.finite(first.elevationFt) ?? 0
        let destinationElevation = NavMath.finite(c.destinationElevationFt) ?? NavMath.finite(waypoints.last?.elevationFt)
            ?? departureElevation
        let ground = c.includeGroundPhases
        let holdBefore = max(0, NavMath.finite(c.holdBeforeDepartureSeconds) ?? 0)
        let holdAfter = max(0, NavMath.finite(c.holdAfterArrivalSeconds) ?? 0)
        let climbRate = max(1, NavMath.finite(c.climbRateFpm) ?? 500)
        let descentRate = max(1, NavMath.finite(c.descentRateFpm) ?? 500)
        func speed(_ v: Double) -> Double { max(1, NavMath.finite(v) ?? 100) }

        var samples: [Sample] = []
        var t = 0.0, s = 0.0, gs = 0.0, vs = 0.0
        var altitude = ground ? departureElevation : (NavMath.finite(c.initialAltitudeFt) ?? departureElevation)
        var phase: Phase = .holding
        func record() {
            samples.append(Sample(elapsed: t, distanceNM: s, coordinate: geometry.position(at: s), altitudeFt: altitude,
                                  groundSpeedKt: gs, trackTrue: geometry.course(at: s), verticalSpeedFpm: vs,
                                  legIndex: geometry.legIndex(at: s), phase: phase))
        }

        guard geometry.total > 1e-9 else {
            record()
            if holdBefore + holdAfter > 0 { t = holdBefore + holdAfter; record() }
            return samples
        }

        if ground {
            record()
            if holdBefore > 0 { t += holdBefore; record() }
            phase = .takeoffRoll
            let accel = max(0.1, NavMath.finite(c.groundAccelerationKtPerSecond) ?? 3)
            let vr = max(1, NavMath.finite(c.rotationSpeedKt) ?? 55)
            var guardCount = 0
            while gs < vr, s < geometry.total, guardCount < 100_000 {
                guardCount += 1
                let newGS = min(vr, gs + accel * step)
                s = min(geometry.total, s + (gs + newGS) / 2 * step / 3600)
                gs = newGS
                t += step
                record()
            }
        }

        // Airborne.
        let arrivalAltitude = destinationElevation + (ground ? 0 : max(0, NavMath.finite(c.arrivalHeightFt) ?? 0))
        var lastGS = gs > 0 ? gs : speed(c.cruiseTrueAirspeedKt)
        let maxSteps = Int(72 * 3600 / step)
        var steps = 0
        while s < geometry.total - 1e-9, steps < maxSteps {
            steps += 1
            let position = geometry.position(at: s)
            let course = geometry.course(at: s)
            let leg = geometry.legIndex(at: s)
            let remaining = geometry.total - s
            let desired = route.altitude(forLegStartingAt: min(leg, max(0, route.waypoints.count - 2)))
            let ceiling = arrivalAltitude + remaining / max(minimumGS, lastGS) * 60 * descentRate
            let target = min(desired, ceiling)
            var tas: Double, rate: Double
            if altitude < target - 1 {
                rate = climbRate; tas = speed(c.climbTrueAirspeedKt); phase = .climb
            } else if altitude > target + 1 {
                rate = -descentRate; tas = speed(c.descentTrueAirspeedKt); phase = .descent
            } else {
                rate = 0; tas = speed(c.cruiseTrueAirspeedKt); phase = .cruise
            }
            if ground, remaining <= max(0, c.finalApproachDistanceNM), rate <= 0 { tas = speed(c.approachTrueAirspeedKt) }
            let wind = c.windProvider.wind(at: position, altitudeFt: altitude, time: start.addingTimeInterval(t)) ?? .calm
            let solved = NavMath.windTriangle(trackTrue: course, trueAirspeedKt: tas, wind: wind)?.groundSpeedKt ?? 0
            let newGS = max(minimumGS, solved)
            if samples.isEmpty { gs = newGS; vs = rate; record() }
            var dt = step
            var ds = newGS * dt / 3600
            if s + ds > geometry.total {
                ds = geometry.total - s
                dt = ds / newGS * 3600
            }
            var newAltitude = altitude + rate * dt / 60
            if rate > 0 { newAltitude = min(newAltitude, target) } else if rate < 0 { newAltitude = max(newAltitude, target) }
            if rate == 0 { newAltitude = target }
            vs = dt > 0 ? (newAltitude - altitude) / dt * 60 : 0
            altitude = newAltitude
            s += ds
            t += dt
            gs = newGS
            lastGS = newGS
            record()
        }

        if ground {
            phase = .landingRoll
            altitude = destinationElevation
            vs = 0
            let decel = max(0.1, NavMath.finite(c.brakingKtPerSecond) ?? 3)
            var guardCount = 0
            while gs > 0, guardCount < 100_000 {
                guardCount += 1
                let newGS = max(0, gs - decel * step)
                s += (gs + newGS) / 2 * step / 3600
                gs = newGS
                t += step
                record()
            }
        }
        if holdAfter > 0 {
            phase = .arrived
            gs = 0
            vs = 0
            t += holdAfter
            record()
        }
        return samples
    }
}

/// Route polyline with cumulative distances (internal to the simulator).
struct FlightSimulatorRouteGeometry: Sendable {
    let coordinates: [Coordinate]
    let cumulative: [Double]
    let total: Double
    let finalCourse: Double

    init(_ coordinates: [Coordinate]) {
        self.coordinates = coordinates
        var cum: [Double] = []
        var total = 0.0
        for (i, c) in coordinates.enumerated() {
            if i > 0 { total += Geodesy.distanceNM(coordinates[i - 1], c) }
            cum.append(total)
        }
        self.cumulative = cum
        self.total = total
        var course = 0.0
        if coordinates.count >= 2 {
            for i in stride(from: coordinates.count - 2, through: 0, by: -1)
            where Geodesy.distanceNM(coordinates[i], coordinates[i + 1]) > 1e-9 {
                course = Geodesy.finalBearing(coordinates[i], coordinates[i + 1])
                break
            }
        }
        self.finalCourse = course
    }

    /// Index of the leg containing distance `s` (0 … count − 2).
    func legIndex(at s: Double) -> Int {
        guard coordinates.count >= 2 else { return 0 }
        var lo = 0, hi = coordinates.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cumulative[mid] <= s { lo = mid } else { hi = mid }
        }
        // Skip zero-length legs at the boundary.
        var i = min(lo, coordinates.count - 2)
        while i < coordinates.count - 2, cumulative[i + 1] - cumulative[i] < 1e-12 { i += 1 }
        return i
    }

    func position(at s: Double) -> Coordinate {
        guard let first = coordinates.first else { return Coordinate(0, 0) }
        guard coordinates.count >= 2, let last = coordinates.last else { return first }
        if s <= 0 { return first }
        if s >= total {
            let beyond = s - total
            return beyond > 1e-9 ? Geodesy.destination(from: last, bearing: finalCourse, distanceNM: beyond) : last
        }
        let i = legIndex(at: s)
        let length = cumulative[i + 1] - cumulative[i]
        let f = length > 0 ? (s - cumulative[i]) / length : 0
        return Geodesy.interpolate(coordinates[i], coordinates[i + 1], fraction: NavMath.clamp(f, 0, 1))
    }

    func course(at s: Double) -> Double {
        guard coordinates.count >= 2 else { return 0 }
        if s >= total - 1e-9 { return finalCourse }
        let i = legIndex(at: s)
        let remainingOnLeg = cumulative[i + 1] - max(0, s)
        if remainingOnLeg > 0.01 {
            return Geodesy.initialBearing(position(at: s), coordinates[i + 1])
        }
        return Geodesy.finalBearing(coordinates[i], coordinates[i + 1])
    }
}
