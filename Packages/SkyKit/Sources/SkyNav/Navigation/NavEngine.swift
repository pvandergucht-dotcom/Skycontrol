import Foundation
import SkyCore

/// The in-flight navigation engine: a value-type state machine fed with GPS fixes.
///
/// Hold one in the app's flight model, call `update(fix:)` for every position and
/// display the returned `NavSnapshot`. Commands (`activate(route:)`, `directTo(_:)`,
/// `skipToNextWaypoint()`, `rejoinRoute(_:)` …) change the mode; the snapshot is
/// recomputed immediately from the last fix.
///
/// Sequencing: the active leg switches to the next one when the aircraft comes within
/// `arrivalRadiusNM` of the leg's end point, or when its along-track distance passes the
/// end of the leg (abeam the waypoint) by more than `abeamHysteresisNM`.
///
/// ```swift
/// var nav = NavEngine(fuel: .init(startFuelL: 120, burnRateLph: 28))
/// nav.activate(route: route)
/// let snapshot = nav.update(fix: fix)
/// ```
public struct NavEngine: Sendable {
    // MARK: Types

    /// What the engine is navigating to.
    public enum Mode: Hashable, Sendable {
        /// No guidance — only GS/track/altitude/fuel.
        case none
        /// Following the active route leg by leg.
        case route
        /// Direct to a waypoint (on or off the route) from where the direct-to was started.
        case directTo(RouteWaypoint)
        /// Rejoining the active route.
        case rejoin(RejoinMethod)

        /// "Route", "Direct to EBGB", "Rejoin (45° intercept)", "Off".
        public var title: String {
            switch self {
            case .none: "Off"
            case .route: "Route"
            case .directTo(let w): "Direct to \(w.label)"
            case .rejoin(let m): "Rejoin (\(m.title))"
            }
        }
    }

    /// How to get back onto the route.
    public enum RejoinMethod: Codable, Hashable, Sendable {
        /// Fly direct to the active leg's end point, then continue along the route.
        case directToNextWaypoint
        /// Turn towards the active leg at a fixed intercept angle (degrees) and capture it.
        case intercept(angleDegrees: Double)

        public static let intercept30 = RejoinMethod.intercept(angleDegrees: 30)
        public static let intercept45 = RejoinMethod.intercept(angleDegrees: 45)

        public var title: String {
            switch self {
            case .directToNextWaypoint: "direct to next waypoint"
            case .intercept(let a): "\(Int(a.rounded()))° intercept"
            }
        }
    }

    /// Something that happened during an update (for audio call-outs and UI toasts).
    public enum Event: Hashable, Sendable {
        /// `passed` was sequenced; guidance now goes to `next`.
        case waypointPassed(RouteWaypoint, next: RouteWaypoint)
        /// The target of an off-route direct-to was reached.
        case directToReached(RouteWaypoint)
        /// An intercept captured the route leg with this index.
        case routeRejoined(legIndex: Int)
        /// The last waypoint of the route was reached.
        case destinationReached(RouteWaypoint)
    }

    /// Tuning of sequencing, smoothing and steering.
    public struct Configuration: Codable, Hashable, Sendable {
        /// Sequence when within this distance of the leg's end point.
        public var arrivalRadiusNM: Double = 0.5
        /// Sequence when the along-track distance exceeds the leg length by this much.
        public var abeamHysteresisNM: Double = 0.05
        /// Ground speed / track smoothing time constant (0 = raw values).
        public var smoothingTimeConstantSeconds: Double = 2
        /// Altitude history used to estimate vertical speed when the fix has none.
        public var verticalSpeedWindowSeconds: Double = 6
        /// ETE/ETA are only computed at or above this ground speed.
        public var minimumGroundSpeedForETEKt: Double = 5
        /// Airborne time (for fuel) accumulates while the smoothed GS is at least this.
        public var airborneGroundSpeedKt: Double = 40
        /// Gaps between fixes longer than this do not count as airborne time.
        public var maximumFixGapSeconds: Double = 120
        /// "Steer to" aims at a point this far ahead on the leg (seconds at current GS) …
        public var steeringLookaheadSeconds: Double = 60
        /// … but at least this distance.
        public var minimumSteeringLookaheadNM: Double = 0.5
        /// Maximum angle between "steer to" and the desired track.
        public var maximumInterceptAngleDegrees: Double = 45
        /// An intercept is complete when the cross-track error is within this distance.
        public var interceptCaptureNM: Double = 0.1

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Configuration()
            arrivalRadiusNM = c.navValue(.arrivalRadiusNM, default: d.arrivalRadiusNM)
            abeamHysteresisNM = c.navValue(.abeamHysteresisNM, default: d.abeamHysteresisNM)
            smoothingTimeConstantSeconds = c.navValue(.smoothingTimeConstantSeconds, default: d.smoothingTimeConstantSeconds)
            verticalSpeedWindowSeconds = c.navValue(.verticalSpeedWindowSeconds, default: d.verticalSpeedWindowSeconds)
            minimumGroundSpeedForETEKt = c.navValue(.minimumGroundSpeedForETEKt, default: d.minimumGroundSpeedForETEKt)
            airborneGroundSpeedKt = c.navValue(.airborneGroundSpeedKt, default: d.airborneGroundSpeedKt)
            maximumFixGapSeconds = c.navValue(.maximumFixGapSeconds, default: d.maximumFixGapSeconds)
            steeringLookaheadSeconds = c.navValue(.steeringLookaheadSeconds, default: d.steeringLookaheadSeconds)
            minimumSteeringLookaheadNM = c.navValue(.minimumSteeringLookaheadNM, default: d.minimumSteeringLookaheadNM)
            maximumInterceptAngleDegrees = c.navValue(.maximumInterceptAngleDegrees, default: d.maximumInterceptAngleDegrees)
            interceptCaptureNM = c.navValue(.interceptCaptureNM, default: d.interceptCaptureNM)
        }
    }

    /// Simple fuel model: remaining = start − burn × airborne time.
    public struct FuelState: Codable, Hashable, Sendable {
        /// Fuel on board at the start (litres).
        public var startFuelL: Double
        /// Average burn rate (litres per hour).
        public var burnRateLph: Double
        /// Final reserve to keep (litres), for "endurance to reserve".
        public var reserveL: Double

        public init(startFuelL: Double, burnRateLph: Double, reserveL: Double = 0) {
            self.startFuelL = startFuelL
            self.burnRateLph = burnRateLph
            self.reserveL = reserveL
        }

        /// Starting with the aircraft's usable fuel and cruise burn rate.
        public init(aircraft: AircraftProfile, startFuelL: Double? = nil, reserveL: Double = 0) {
            self.init(startFuelL: startFuelL ?? aircraft.fuel.usableL, burnRateLph: aircraft.performance.cruiseFuelLph,
                      reserveL: reserveL)
        }
    }

    struct DirectState: Hashable, Sendable {
        var origin: Coordinate?
        var target: RouteWaypoint
        /// Index of the target in the route, when it is a route waypoint.
        var routeIndex: Int?
        var reached = false
    }

    struct LegGeometry {
        var legIndex: Int?
        var from: Coordinate?
        var target: RouteWaypoint
        var targetIndex: Int?
        var interceptAngle: Double?
    }

    // MARK: State

    public var configuration: Configuration {
        didSet {
            filter.timeConstantSeconds = configuration.smoothingTimeConstantSeconds
            filter.verticalSpeedWindowSeconds = configuration.verticalSpeedWindowSeconds
        }
    }
    /// Magnetic model used for all magnetic values.
    public var magneticModel: any MagneticModel
    /// Fuel model; nil hides the fuel values.
    public var fuel: FuelState? { didSet { refreshSnapshot() } }
    /// Accumulated airborne time used by the fuel model. Settable to restore a flight.
    public var airborneSeconds: TimeInterval = 0
    /// When set, overrides the GS-based airborne decision (e.g. from `FlightPhaseDetector`).
    public var isAirborneOverride: Bool?

    public private(set) var route: Route?
    public private(set) var mode: Mode = .none
    /// Index of the active (or last active) route leg: waypoint i → i + 1.
    public private(set) var routeLegIndex: Int = 0
    /// True once the destination has been reached.
    public private(set) var hasArrived = false
    public private(set) var lastFix: PositionFix?
    /// The snapshot of the last update or command.
    public private(set) var snapshot: NavSnapshot?

    private var filter: NavMotionFilter
    private var direct: DirectState?
    private var interceptSide: Double?
    private var cumulativeDistances: [Double] = []

    public init(configuration: Configuration = .init(), magneticModel: any MagneticModel = MagneticVariation.defaultModel,
                fuel: FuelState? = nil) {
        self.configuration = configuration
        self.magneticModel = magneticModel
        self.fuel = fuel
        self.filter = NavMotionFilter(timeConstantSeconds: configuration.smoothingTimeConstantSeconds,
                                      verticalSpeedWindowSeconds: configuration.verticalSpeedWindowSeconds)
    }

    /// The smoothed motion values of the last update.
    public var motion: NavMotionFilter.Output { filter.output }

    // MARK: Update

    /// Feeds a GPS fix: smooths motion, sequences legs and returns the new snapshot.
    /// Invalid positions and fixes older than the previous one are ignored (the
    /// previous snapshot is returned; nil when there is none yet).
    @discardableResult
    public mutating func update(fix: PositionFix) -> NavSnapshot? {
        guard fix.coordinate.isValid else { return snapshot }
        if let last = lastFix, fix.timestamp < last.timestamp { return snapshot }
        let dt = lastFix.map { fix.timestamp.timeIntervalSince($0.timestamp) }
        filter.update(fix)
        if let dt, dt > 0, dt <= configuration.maximumFixGapSeconds {
            let airborne = isAirborneOverride ?? ((filter.output.groundSpeedKt ?? 0) >= configuration.airborneGroundSpeedKt)
            if airborne { airborneSeconds += dt }
        }
        lastFix = fix
        if direct?.origin == nil { direct?.origin = fix.coordinate }
        var events: [Event] = []
        sequence(position: fix.coordinate, events: &events)
        snapshot = makeSnapshot(events: events)
        return snapshot
    }

    /// Clears the motion history (e.g. after switching GPS source). Route and mode are kept.
    public mutating func resetMotion() {
        filter.reset()
        lastFix = nil
        snapshot = nil
    }

    // MARK: Commands

    /// Activates a route. `legIndex` nil picks the starting leg automatically: leg 0 without a
    /// position, on the ground (smoothed GS below `airborneGroundSpeedKt`) or within the arrival
    /// radius of the first waypoint; otherwise (in flight) the leg nearest to the aircraft, the
    /// earliest one on ties — so a round trip activated at its departure aerodrome starts on its
    /// first leg, not on the last one that ends at the same place.
    /// A one-point route becomes a direct-to that point; an empty route switches guidance off.
    public mutating func activate(route: Route, legIndex: Int? = nil) {
        self.route = route
        cumulativeDistances = Self.cumulative(route)
        hasArrived = false
        direct = nil
        interceptSide = nil
        let wps = route.waypoints
        switch wps.count {
        case 0:
            mode = .none
            routeLegIndex = 0
        case 1:
            routeLegIndex = 0
            direct = DirectState(origin: lastFix?.coordinate, target: wps[0], routeIndex: 0)
            mode = .directTo(wps[0])
        default:
            if let legIndex {
                routeLegIndex = min(max(0, legIndex), wps.count - 2)
            } else {
                routeLegIndex = initialLegIndex(in: route)
            }
            mode = .route
        }
        refreshSnapshot()
    }

    /// Replaces the route (edited in flight) and keeps navigating to the same next waypoint
    /// when it still exists (matched by id), else to the nearest leg.
    public mutating func replaceRoute(_ newRoute: Route) {
        let currentTargetID = legGeometry()?.target.id
        let wasDirect = direct
        route = newRoute
        cumulativeDistances = Self.cumulative(newRoute)
        let wps = newRoute.waypoints
        guard wps.count >= 2 else { activate(route: newRoute); return }
        if var d = wasDirect {
            d.routeIndex = wps.firstIndex { $0.id == d.target.id }
            direct = d
            if let r = d.routeIndex, r >= 1 { routeLegIndex = r - 1 }
            routeLegIndex = min(max(0, routeLegIndex), wps.count - 2)
        } else if let id = currentTargetID, let k = wps.firstIndex(where: { $0.id == id }), k >= 1 {
            routeLegIndex = k - 1
        } else {
            routeLegIndex = lastFix == nil ? min(routeLegIndex, wps.count - 2) : initialLegIndex(in: newRoute)
        }
        if mode == .none { mode = .route }
        refreshSnapshot()
    }

    /// Switches guidance off and forgets the route.
    public mutating func deactivate() {
        route = nil
        cumulativeDistances = []
        mode = .none
        direct = nil
        interceptSide = nil
        hasArrived = false
        routeLegIndex = 0
        refreshSnapshot()
    }

    /// Makes route leg `index` (waypoint index → index + 1) the active leg.
    public mutating func activateLeg(_ index: Int) {
        guard let route, route.waypoints.count >= 2 else { return }
        routeLegIndex = min(max(0, index), route.waypoints.count - 2)
        resumeRoute()
    }

    /// Skips the current target: guidance goes to the following route waypoint.
    /// From an off-route direct-to this resumes the route at the previously active leg.
    public mutating func skipToNextWaypoint() {
        guard let route, route.waypoints.count >= 2 else { return }
        let last = route.waypoints.count - 1
        let newTarget: Int
        switch currentTargetRouteIndex() {
        case .some(let t): newTarget = min(t + 1, last)
        case .none: newTarget = routeLegIndex + 1
        }
        routeLegIndex = max(1, newTarget) - 1
        resumeRoute()
    }

    /// Goes back one waypoint: guidance goes to the route waypoint before the current target.
    /// From an off-route direct-to this resumes the route at the previously active leg.
    public mutating func backToPreviousWaypoint() {
        guard let route, route.waypoints.count >= 2 else { return }
        let newTarget: Int
        switch currentTargetRouteIndex() {
        case .some(let t): newTarget = max(1, t - 1)
        case .none: newTarget = routeLegIndex + 1
        }
        routeLegIndex = min(newTarget, route.waypoints.count - 1) - 1
        resumeRoute()
    }

    /// Direct to any waypoint. If it is a waypoint of the active route (same id, or the same
    /// label within 0.01 NM), the route continues after it once it is reached.
    /// Works without an active route too.
    public mutating func directTo(_ waypoint: RouteWaypoint) {
        var routeIndex: Int?
        if let route {
            routeIndex = route.waypoints.firstIndex { $0.id == waypoint.id }
                ?? route.waypoints.firstIndex {
                    $0.label == waypoint.label && Geodesy.distanceNM($0.coordinate, waypoint.coordinate) < 0.01
                }
        }
        direct = DirectState(origin: lastFix?.coordinate, target: waypoint, routeIndex: routeIndex)
        if let r = routeIndex, let route, route.waypoints.count >= 2 {
            routeLegIndex = min(max(0, r - 1), route.waypoints.count - 2)
        }
        mode = .directTo(waypoint)
        hasArrived = false
        interceptSide = nil
        refreshSnapshot()
    }

    /// Direct to the route waypoint at `index`.
    public mutating func directTo(routeWaypointAt index: Int) {
        guard let route, route.waypoints.indices.contains(index) else { return }
        directTo(route.waypoints[index])
    }

    /// Direct to an arbitrary point (map tap, coordinate entry).
    public mutating func directTo(coordinate: Coordinate, name: String = "Direct") {
        directTo(RouteWaypoint(name: name, kind: .coordinate, coordinate: coordinate))
    }

    /// Cancels a direct-to or rejoin and resumes the route at the active leg.
    public mutating func cancelDirectTo() {
        guard mode != .none, mode != .route else { return }
        if let route, route.waypoints.count >= 2 { resumeRoute() } else {
            direct = nil
            mode = .none
            refreshSnapshot()
        }
    }

    /// Rejoins the active route leg, either direct to its end point or by intercepting it.
    /// Intercept angles are clamped to 5…90°.
    public mutating func rejoinRoute(_ method: RejoinMethod) {
        guard let route, route.waypoints.count >= 2 else { return }
        let i = min(max(0, routeLegIndex), route.waypoints.count - 2)
        routeLegIndex = i
        hasArrived = false
        switch method {
        case .directToNextWaypoint:
            direct = DirectState(origin: lastFix?.coordinate, target: route.waypoints[i + 1], routeIndex: i + 1)
            interceptSide = nil
            mode = .rejoin(.directToNextWaypoint)
        case .intercept(let angle):
            direct = nil
            let a = NavMath.clamp(angle.isFinite ? angle : 45, 5, 90)
            if let p = lastFix?.coordinate {
                let xte = Geodesy.crossTrackNM(p, from: route.waypoints[i].coordinate, to: route.waypoints[i + 1].coordinate)
                interceptSide = xte >= 0 ? 1 : -1
            } else {
                interceptSide = nil
            }
            mode = .rejoin(.intercept(angleDegrees: a))
        }
        refreshSnapshot()
    }

    // MARK: Internals

    private mutating func resumeRoute() {
        direct = nil
        interceptSide = nil
        hasArrived = false
        mode = .route
        refreshSnapshot()
    }

    private mutating func refreshSnapshot() {
        guard lastFix != nil else { return }
        snapshot = makeSnapshot(events: [])
    }

    private func currentTargetRouteIndex() -> Int? {
        switch mode {
        case .none: return routeLegIndex + 1
        case .route, .rejoin: return routeLegIndex + 1
        case .directTo: return direct?.routeIndex
        }
    }

    static func cumulative(_ route: Route) -> [Double] {
        var result: [Double] = []
        result.reserveCapacity(route.waypoints.count)
        var total = 0.0
        for (i, w) in route.waypoints.enumerated() {
            if i > 0 { total += Geodesy.distanceNM(route.waypoints[i - 1].coordinate, w.coordinate) }
            result.append(total)
        }
        return result
    }

    /// Starting leg for `activate(route:)` / `replaceRoute(_:)` (see `activate(route:legIndex:)`).
    func initialLegIndex(in route: Route) -> Int {
        let w = route.waypoints
        guard w.count >= 2, let p = lastFix?.coordinate else { return 0 }
        let airborne = isAirborneOverride ?? ((filter.output.groundSpeedKt ?? 0) >= configuration.airborneGroundSpeedKt)
        if !airborne { return 0 }
        if Geodesy.distanceNM(p, w[0].coordinate) <= configuration.arrivalRadiusNM { return 0 }
        return Self.nearestLegIndex(to: p, in: route)
    }

    /// The leg closest to `p`; the earliest one when several are (almost) equally close.
    static func nearestLegIndex(to p: Coordinate, in route: Route) -> Int {
        let w = route.waypoints
        guard w.count >= 2 else { return 0 }
        var best = 0, bestDistance = Double.infinity
        for i in 0..<(w.count - 1) {
            let d = Geodesy.distanceToSegmentNM(p, w[i].coordinate, w[i + 1].coordinate)
            if d.isFinite, d < bestDistance - 1e-6 { best = i; bestDistance = d }
        }
        return best
    }

    /// Distance along the route from waypoint `index` to the destination.
    private func remainingRouteDistance(fromWaypoint index: Int) -> Double {
        guard let last = cumulativeDistances.last, cumulativeDistances.indices.contains(index) else { return 0 }
        return max(0, last - cumulativeDistances[index])
    }

    /// True when the leg `a`→`b` is complete for an aircraft at `p`.
    private func legComplete(_ p: Coordinate, from a: Coordinate, to b: Coordinate) -> Bool {
        let length = Geodesy.distanceNM(a, b)
        if length < 1e-6 { return true }
        if Geodesy.distanceNM(p, b) <= configuration.arrivalRadiusNM { return true }
        return Geodesy.alongTrackNM(p, from: a, to: b) >= length + configuration.abeamHysteresisNM
    }

    private mutating func sequence(position p: Coordinate, events: inout [Event]) {
        var iterations = 0
        let limit = (route?.waypoints.count ?? 0) + 3
        while iterations < limit {
            iterations += 1
            switch mode {
            case .none:
                return
            case .route:
                guard let route, route.waypoints.count >= 2, !hasArrived else { return }
                let w = route.waypoints
                let i = min(max(0, routeLegIndex), w.count - 2)
                guard legComplete(p, from: w[i].coordinate, to: w[i + 1].coordinate) else { return }
                if i + 1 >= w.count - 1 {
                    hasArrived = true
                    events.append(.destinationReached(w[i + 1]))
                    return
                }
                routeLegIndex = i + 1
                events.append(.waypointPassed(w[i + 1], next: w[i + 2]))
            case .directTo, .rejoin(.directToNextWaypoint):
                guard let d = direct, !d.reached else { return }
                guard legComplete(p, from: d.origin ?? p, to: d.target.coordinate) else { return }
                if let r = d.routeIndex, let route, route.waypoints.indices.contains(r) {
                    let w = route.waypoints
                    direct = nil
                    mode = .route
                    if r >= w.count - 1 {
                        routeLegIndex = max(0, w.count - 2)
                        hasArrived = true
                        events.append(.destinationReached(w[r]))
                        return
                    }
                    routeLegIndex = r
                    events.append(.waypointPassed(w[r], next: w[r + 1]))
                } else {
                    direct?.reached = true
                    events.append(.directToReached(d.target))
                    return
                }
            case .rejoin(.intercept):
                guard let route, route.waypoints.count >= 2 else { return }
                let w = route.waypoints
                let i = min(max(0, routeLegIndex), w.count - 2)
                let a = w[i].coordinate, b = w[i + 1].coordinate
                if legComplete(p, from: a, to: b) {
                    mode = .route
                    interceptSide = nil
                    continue
                }
                let xte = Geodesy.crossTrackNM(p, from: a, to: b)
                let crossed = interceptSide.map { xte * $0 < 0 } ?? false
                if interceptSide == nil { interceptSide = xte >= 0 ? 1 : -1 }
                guard abs(xte) <= configuration.interceptCaptureNM || crossed else { return }
                mode = .route
                interceptSide = nil
                events.append(.routeRejoined(legIndex: i))
            }
        }
    }

    func legGeometry() -> LegGeometry? {
        switch mode {
        case .none:
            return nil
        case .route:
            guard let route, !route.waypoints.isEmpty else { return nil }
            let w = route.waypoints
            if w.count == 1 { return LegGeometry(legIndex: nil, from: nil, target: w[0], targetIndex: 0) }
            let i = min(max(0, routeLegIndex), w.count - 2)
            return LegGeometry(legIndex: i, from: w[i].coordinate, target: w[i + 1], targetIndex: i + 1)
        case .directTo, .rejoin(.directToNextWaypoint):
            guard let d = direct else { return nil }
            return LegGeometry(legIndex: nil, from: d.origin, target: d.target, targetIndex: d.routeIndex)
        case .rejoin(.intercept(let angle)):
            guard let route, route.waypoints.count >= 2 else { return nil }
            let w = route.waypoints
            let i = min(max(0, routeLegIndex), w.count - 2)
            return LegGeometry(legIndex: i, from: w[i].coordinate, target: w[i + 1], targetIndex: i + 1, interceptAngle: angle)
        }
    }

    private func makeSnapshot(events: [Event]) -> NavSnapshot? {
        guard let fix = lastFix else { return nil }
        let p = fix.coordinate
        let variation = magneticModel.variation(at: p, date: fix.timestamp)
        func magnetic(_ value: Double?) -> Double? { value.map { Geodesy.normalize($0 - variation) } }
        let m = filter.output
        let gs = m.groundSpeedKt
        let etaSpeed: Double? = gs.flatMap { $0 >= max(0.1, configuration.minimumGroundSpeedForETEKt) ? $0 : nil }

        var s = NavSnapshot(timestamp: fix.timestamp, position: p, altitudeFt: NavMath.finite(fix.altitudeFt),
                            groundSpeedKt: gs, trackTrue: m.trackTrue, verticalSpeedFpm: m.verticalSpeedFpm,
                            magneticVariation: variation, mode: mode)
        s.trackMagnetic = magnetic(m.trackTrue)
        s.isArrived = hasArrived
        s.events = events
        s.airborneSeconds = airborneSeconds

        if let fuel, fuel.startFuelL.isFinite, fuel.burnRateLph.isFinite {
            let remaining = max(0, fuel.startFuelL - max(0, fuel.burnRateLph) * airborneSeconds / 3600)
            s.fuelRemainingL = remaining
            if fuel.burnRateLph > 0 {
                s.enduranceSeconds = remaining / fuel.burnRateLph * 3600
                s.enduranceToReserveSeconds = max(0, remaining - max(0, fuel.reserveL)) / fuel.burnRateLph * 3600
            }
        }

        guard let geo = legGeometry() else { return s }
        let target = geo.target.coordinate
        let distance = Geodesy.distanceNM(p, target)
        s.activeLegIndex = geo.legIndex
        s.activeLegStart = geo.from
        s.nextWaypoint = geo.target
        s.nextWaypointIndex = geo.targetIndex
        s.distanceToNextNM = distance
        let bearing: Double? = distance > 1e-6 ? Geodesy.initialBearing(p, target) : nil
        s.bearingToNextTrue = bearing
        s.bearingToNextMagnetic = magnetic(bearing)

        var desiredTrack: Double?
        if let from = geo.from {
            let length = Geodesy.distanceNM(from, target)
            if length > 1e-6 {
                let xte = Geodesy.crossTrackNM(p, from: from, to: target)
                let along = Geodesy.alongTrackNM(p, from: from, to: target)
                let fraction = NavMath.clamp(along / length, 0, 1)
                let dtk = fraction < 0.999
                    ? Geodesy.initialBearing(Geodesy.interpolate(from, target, fraction: fraction), target)
                    : Geodesy.finalBearing(from, target)
                desiredTrack = dtk
                s.crossTrackErrorNM = xte
                s.alongTrackDistanceNM = along
                s.legDistanceNM = length
                s.legProgress = fraction

                if let angle = geo.interceptAngle {
                    let side: Double = xte >= 0 ? 1 : -1
                    s.steerToTrue = abs(xte) > 1e-6 ? Geodesy.normalize(dtk - side * angle) : dtk
                    let advance = abs(xte) / max(1e-6, tan(Geodesy.rad(angle)))
                    let interceptAlong = NavMath.clamp(along + advance, 0, length)
                    s.interceptPoint = Geodesy.interpolate(from, target, fraction: interceptAlong / length)
                } else {
                    let lookahead = max(configuration.minimumSteeringLookaheadNM,
                                        (gs ?? 0) * configuration.steeringLookaheadSeconds / 3600)
                    if along >= length || distance <= lookahead {
                        s.steerToTrue = bearing ?? dtk
                    } else {
                        let angle = min(configuration.maximumInterceptAngleDegrees, Geodesy.deg(atan2(abs(xte), lookahead)))
                        s.steerToTrue = Geodesy.normalize(dtk - (xte >= 0 ? 1 : -1) * angle)
                    }
                }
            }
        }
        if desiredTrack == nil {
            desiredTrack = bearing
            s.steerToTrue = bearing
        }
        s.desiredTrackTrue = desiredTrack
        s.desiredTrackMagnetic = magnetic(desiredTrack)
        s.steerToMagnetic = magnetic(s.steerToTrue)
        if let dtk = desiredTrack, let trk = m.trackTrue {
            s.trackAngleErrorDegrees = Geodesy.angleDifference(dtk, trk)
        }

        // Destination.
        if let index = geo.targetIndex, let route, route.waypoints.indices.contains(index) {
            s.destination = route.waypoints.last
            s.distanceToDestinationNM = distance + remainingRouteDistance(fromWaypoint: index)
        } else {
            s.destination = geo.target
            s.distanceToDestinationNM = distance
        }
        if let destination = s.destination {
            let direct = Geodesy.distanceNM(p, destination.coordinate)
            let bearingToDestination: Double? = direct > 1e-6 ? Geodesy.initialBearing(p, destination.coordinate) : nil
            s.directDistanceToDestinationNM = direct
            s.bearingToDestinationTrue = bearingToDestination
            s.bearingToDestinationMagnetic = magnetic(bearingToDestination)
        }

        if let v = etaSpeed {
            let ete = distance / v * 3600
            s.eteToNextSeconds = ete
            s.etaAtNext = fix.timestamp.addingTimeInterval(ete)
            if let dd = s.distanceToDestinationNM {
                let eteDest = dd / v * 3600
                s.eteToDestinationSeconds = eteDest
                s.etaAtDestination = fix.timestamp.addingTimeInterval(eteDest)
                if let fuel, let remaining = s.fuelRemainingL {
                    s.fuelAtDestinationL = remaining - max(0, fuel.burnRateLph) * eteDest / 3600
                }
            }
        }
        return s
    }
}
