import Foundation
import SkyCore

/// Settings of the obstacle and terrain alerts. Codable; decoding is lenient.
public struct ObstacleAlertConfiguration: Codable, Hashable, Sendable {
    /// Length of the look-ahead corridor in minutes at the current ground speed.
    public var lookAheadMinutes: Double = 2
    /// An obstacle at or above the predicted altitude within this time → warning (else caution).
    public var warningLookAheadMinutes: Double = 1
    /// Half width of the corridor along the track, NM.
    public var corridorHalfWidthNM: Double = 0.5
    /// Obstacles this close are considered whatever the track (circling, slow flight), NM.
    public var proximityRadiusNM: Double = 0.3
    /// Alert when an obstacle top is within this many feet below the predicted altitude (or above it).
    public var verticalClearanceFt: Double = 300
    /// No obstacle/terrain alerts below this ground speed (taxiing, parked).
    public var minimumGroundSpeedKt: Double = 30
    /// When false (default) a climb is not credited: the predicted altitude is never above the
    /// current one. Descents are always extrapolated. Conservative by design.
    public var creditClimb: Bool = false
    /// Terrain alerts from the elevation provider.
    public var terrainEnabled: Bool = true
    /// Terrain clearance below this → caution.
    public var terrainCautionClearanceFt: Double = 300
    /// Terrain clearance below this → warning.
    public var terrainWarningClearanceFt: Double = 100
    /// Spacing of the terrain samples along the predicted path, NM.
    public var terrainSampleSpacingNM: Double = 0.25
    /// Terrain alerts are inhibited within this distance of the `terrainInhibitNear` points
    /// (departure / destination aerodromes) to avoid nuisance alerts in the circuit.
    public var terrainInhibitRadiusNM: Double = 2

    public init() {}

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ObstacleAlertConfiguration()
        lookAheadMinutes = c.navValue(.lookAheadMinutes, default: d.lookAheadMinutes)
        warningLookAheadMinutes = c.navValue(.warningLookAheadMinutes, default: d.warningLookAheadMinutes)
        corridorHalfWidthNM = c.navValue(.corridorHalfWidthNM, default: d.corridorHalfWidthNM)
        proximityRadiusNM = c.navValue(.proximityRadiusNM, default: d.proximityRadiusNM)
        verticalClearanceFt = c.navValue(.verticalClearanceFt, default: d.verticalClearanceFt)
        minimumGroundSpeedKt = c.navValue(.minimumGroundSpeedKt, default: d.minimumGroundSpeedKt)
        creditClimb = c.navValue(.creditClimb, default: d.creditClimb)
        terrainEnabled = c.navValue(.terrainEnabled, default: d.terrainEnabled)
        terrainCautionClearanceFt = c.navValue(.terrainCautionClearanceFt, default: d.terrainCautionClearanceFt)
        terrainWarningClearanceFt = c.navValue(.terrainWarningClearanceFt, default: d.terrainWarningClearanceFt)
        terrainSampleSpacingNM = c.navValue(.terrainSampleSpacingNM, default: d.terrainSampleSpacingNM)
        terrainInhibitRadiusNM = c.navValue(.terrainInhibitRadiusNM, default: d.terrainInhibitRadiusNM)
    }
}

/// An obstacle or terrain alert.
public struct ObstacleAlert: Identifiable, Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case obstacle(Obstacle)
        case terrain
    }

    /// "obstacle-<id>" or "terrain".
    public var id: String
    public var source: Source
    public var level: NavAlertLevel
    /// Obstacle position, or the first terrain sample in conflict.
    public var coordinate: Coordinate
    public var distanceNM: Double
    public var bearingTrue: Double
    public var bearingMagnetic: Double
    /// 1…12 relative to the track (12 = ahead); nil without a track.
    public var clockPosition: Int?
    /// Time until abeam the obstacle / reaching the terrain sample (0 = here and now).
    public var timeToReachSeconds: TimeInterval
    /// Obstacle top or terrain elevation, ft AMSL.
    public var topElevationFt: Double
    /// Altitude used for the comparison, ft AMSL.
    public var predictedAltitudeFt: Double
    /// predicted altitude − top (negative: the top is above you).
    public var clearanceFt: Double
    public var isAcknowledged: Bool
    public var text: String
    public var speechText: String

    public init(id: String, source: Source, level: NavAlertLevel, coordinate: Coordinate, distanceNM: Double, bearingTrue: Double,
                bearingMagnetic: Double, clockPosition: Int?, timeToReachSeconds: TimeInterval, topElevationFt: Double,
                predictedAltitudeFt: Double, clearanceFt: Double, isAcknowledged: Bool = false, text: String = "",
                speechText: String = "") {
        self.id = id
        self.source = source
        self.level = level
        self.coordinate = coordinate
        self.distanceNM = distanceNM
        self.bearingTrue = bearingTrue
        self.bearingMagnetic = bearingMagnetic
        self.clockPosition = clockPosition
        self.timeToReachSeconds = timeToReachSeconds
        self.topElevationFt = topElevationFt
        self.predictedAltitudeFt = predictedAltitudeFt
        self.clearanceFt = clearanceFt
        self.isAcknowledged = isAcknowledged
        self.text = text
        self.speechText = speechText
    }

    public var isTerrain: Bool { source == .terrain }

    /// Most severe first, then soonest, then nearest.
    public static func priorityOrder(_ a: ObstacleAlert, _ b: ObstacleAlert) -> Bool {
        if a.level != b.level { return a.level > b.level }
        if a.timeToReachSeconds != b.timeToReachSeconds { return a.timeToReachSeconds < b.timeToReachSeconds }
        if a.distanceNM != b.distanceNM { return a.distanceNM < b.distanceNM }
        return a.id < b.id
    }
}

extension ObstacleAlert: NavDebounceableAlert {
    var debounceKey: String { id }
}

/// Obstacle and terrain proximity along the predicted path.
///
/// Obstacles: those inside a corridor of ±`corridorHalfWidthNM` along the track for
/// `lookAheadMinutes` (plus any within `proximityRadiusNM`) whose top is within
/// `verticalClearanceFt` of the predicted altitude, or above it. Warning when the top is at or
/// above the predicted altitude within `warningLookAheadMinutes`, caution otherwise.
///
/// Terrain (optional, needs an `ElevationProvider`): samples along the path every
/// `terrainSampleSpacingNM`; clearance below `terrainWarningClearanceFt` → warning, below
/// `terrainCautionClearanceFt` → caution. This is a situational-awareness aid, NOT a
/// certified TAWS: data resolution, GPS altitude error and the straight-line prediction all
/// limit it.
public struct ObstacleAlertEngine: Sendable {
    public var configuration: ObstacleAlertConfiguration
    public var elevationProvider: (any ElevationProvider)?
    public var magneticModel: any MagneticModel

    public init(configuration: ObstacleAlertConfiguration = .init(), elevationProvider: (any ElevationProvider)? = nil,
                magneticModel: any MagneticModel = MagneticVariation.defaultModel) {
        self.configuration = configuration
        self.elevationProvider = elevationProvider
        self.magneticModel = magneticModel
    }

    /// Evaluates obstacles and terrain. `terrainInhibitNear`: points (aerodromes) near which
    /// terrain alerts are suppressed.
    public func evaluate(_ state: NavAircraftState, obstacles: [Obstacle], terrainInhibitNear: [Coordinate] = []) -> [ObstacleAlert] {
        guard state.position.isValid, let altitude = state.altitudeFt,
              let gs = state.groundSpeedKt, gs >= configuration.minimumGroundSpeedKt, gs > 0 else { return [] }
        var alerts = obstacleAlerts(state, altitude: altitude, gs: gs, obstacles: obstacles)
        if let terrain = terrainAlert(state, altitude: altitude, gs: gs, inhibitNear: terrainInhibitNear) {
            alerts.append(terrain)
        }
        return alerts.sorted(by: ObstacleAlert.priorityOrder)
    }

    private func predictedAltitude(_ altitude: Double, vs: Double, seconds t: Double) -> Double {
        let p = altitude + vs * t / 60
        return configuration.creditClimb ? p : min(altitude, p)
    }

    private func obstacleAlerts(_ state: NavAircraftState, altitude: Double, gs: Double, obstacles: [Obstacle]) -> [ObstacleAlert] {
        let p0 = state.position
        let vs = state.verticalSpeedFpm ?? 0
        let corridor = max(0, configuration.corridorHalfWidthNM)
        let proximity = max(0, configuration.proximityRadiusNM)
        let length = state.trackTrue == nil ? 0 : gs * max(0, configuration.lookAheadMinutes) / 60
        let end = state.trackTrue.map { Geodesy.destination(from: p0, bearing: $0, distanceNM: length) }
        var box = BoundingBox(center: p0, radiusNM: max(proximity, corridor) + 0.05)
        if let end { box = box.extended(with: end).expanded(byNM: corridor) }
        let variation = magneticModel.variation(at: p0, date: state.timestamp)
        var result: [ObstacleAlert] = []
        for o in obstacles where o.coordinate.isValid && o.elevationFt.isFinite && box.contains(o.coordinate) {
            let distance = Geodesy.distanceNM(p0, o.coordinate)
            var time: Double?
            if let end, length > 1e-6 {
                let along = Geodesy.alongTrackNM(o.coordinate, from: p0, to: end)
                let cross = Geodesy.crossTrackNM(o.coordinate, from: p0, to: end)
                if along >= 0, along <= length, abs(cross) <= corridor { time = along / gs * 3600 }
            }
            if time == nil, distance <= proximity { time = 0 }
            guard let t = time else { continue }
            let predicted = predictedAltitude(altitude, vs: vs, seconds: t)
            let clearance = predicted - o.elevationFt
            guard clearance <= configuration.verticalClearanceFt else { continue }
            let level: NavAlertLevel = clearance <= 0 && t <= configuration.warningLookAheadMinutes * 60 + 1e-6 ? .warning : .caution
            let bearing = distance > 1e-6 ? Geodesy.initialBearing(p0, o.coordinate) : (state.trackTrue ?? 0)
            let clock = state.trackTrue.map { NavMath.clockPosition(bearingTrue: bearing, trackTrue: $0) }
            var alert = ObstacleAlert(id: "obstacle-\(o.id)", source: .obstacle(o), level: level, coordinate: o.coordinate,
                                      distanceNM: distance, bearingTrue: bearing,
                                      bearingMagnetic: Geodesy.normalize(bearing - variation), clockPosition: clock,
                                      timeToReachSeconds: t, topElevationFt: o.elevationFt, predictedAltitudeFt: predicted,
                                      clearanceFt: clearance)
            let name = o.name.map { "\(NavText.obstacleName(o.type)) \($0)" } ?? NavText.obstacleName(o.type)
            let clockText = clock.map { " at \($0) o'clock" } ?? ""
            let relation = clearance > 0 ? "\(NavText.ft(clearance)) below you" : "\(NavText.ft(-clearance)) above you"
            alert.text = "\(name) · \(NavText.nm(distance))\(clockText) · top \(NavText.ft(o.elevationFt)) · \(relation)"
            let clockSpeech = clock.map { ", \($0) o'clock" } ?? ""
            // "ahead" for obstacles in the corridor, "close" for those only within the proximity radius.
            let lead = t > 0 ? "Obstacle ahead" : "Obstacle close"
            alert.speechText = clearance > 0
                ? "Obstacle\(clockSpeech), \(NavSpeech.distancePhrase(distance)), \(NavSpeech.feetPhrase(clearance)) below"
                : "\(lead)\(clockSpeech), \(NavSpeech.distancePhrase(distance)), above your altitude"
            result.append(alert)
        }
        return result
    }

    private func terrainAlert(_ state: NavAircraftState, altitude: Double, gs: Double, inhibitNear: [Coordinate]) -> ObstacleAlert? {
        guard configuration.terrainEnabled, let provider = elevationProvider else { return nil }
        let p0 = state.position
        if inhibitNear.contains(where: { Geodesy.distanceNM($0, p0) <= configuration.terrainInhibitRadiusNM }) { return nil }
        let vs = state.verticalSpeedFpm ?? 0
        let length = state.trackTrue == nil ? 0 : gs * max(0, configuration.lookAheadMinutes) / 60
        let spacing = max(0.05, configuration.terrainSampleSpacingNM)
        let count = length > 0 ? min(2000, Int((length / spacing).rounded(.up))) : 0
        var worst: (level: NavAlertLevel, point: Coordinate, distance: Double, t: Double, elevation: Double, predicted: Double)?
        for k in 0...count {
            let s = count > 0 ? length * Double(k) / Double(count) : 0
            let point = k == 0 ? p0 : Geodesy.destination(from: p0, bearing: state.trackTrue ?? 0, distanceNM: s)
            guard let elevation = NavMath.finite(provider.elevationFt(at: point)) else { continue }
            let t = s / gs * 3600
            let predicted = predictedAltitude(altitude, vs: vs, seconds: t)
            let clearance = predicted - elevation
            let level: NavAlertLevel?
            if clearance < configuration.terrainWarningClearanceFt { level = .warning }
            else if clearance < configuration.terrainCautionClearanceFt { level = .caution }
            else { level = nil }
            guard let level else { continue }
            if worst == nil || level > (worst?.level ?? .advisory) {
                worst = (level, point, s, t, elevation, predicted)
            }
        }
        guard let w = worst else { return nil }
        let variation = magneticModel.variation(at: p0, date: state.timestamp)
        let bearing = w.distance > 1e-6 ? Geodesy.initialBearing(p0, w.point) : (state.trackTrue ?? 0)
        let clearance = w.predicted - w.elevation
        var alert = ObstacleAlert(id: "terrain", source: .terrain, level: w.level, coordinate: w.point, distanceNM: w.distance,
                                  bearingTrue: bearing, bearingMagnetic: Geodesy.normalize(bearing - variation),
                                  clockPosition: state.trackTrue.map { NavMath.clockPosition(bearingTrue: bearing, trackTrue: $0) },
                                  timeToReachSeconds: w.t, topElevationFt: w.elevation, predictedAltitudeFt: w.predicted,
                                  clearanceFt: clearance)
        let below = w.distance < 0.01
        let location = below ? "below" : "ahead \(NavText.nm(w.distance))"
        alert.text = "Terrain \(location) · elevation \(NavText.ft(w.elevation)) · clearance \(NavText.ft(clearance))"
        if clearance > 0 {
            alert.speechText = "Terrain \(below ? "below" : "ahead"), \(NavSpeech.feetPhrase(clearance)) clearance"
        } else {
            alert.speechText = below ? "Terrain at your altitude" : "Terrain ahead, above your altitude"
        }
        return alert
    }
}

/// Stateful wrapper around `ObstacleAlertEngine` with the same hysteresis, acknowledgement
/// and "new alert" semantics as `AirspaceAlertMonitor`.
public struct ObstacleAlertMonitor: Sendable {
    /// Result of one monitor update.
    public struct Update: Hashable, Sendable {
        /// Alerts to display, most important first.
        public var alerts: [ObstacleAlert]
        /// Alerts to announce now (new or escalated, not acknowledged).
        public var newAlerts: [ObstacleAlert]
        /// Ids of alerts that disappeared in this update.
        public var clearedAlertIDs: [String]
        public init(alerts: [ObstacleAlert] = [], newAlerts: [ObstacleAlert] = [], clearedAlertIDs: [String] = []) {
            self.alerts = alerts
            self.newAlerts = newAlerts
            self.clearedAlertIDs = clearedAlertIDs
        }

        /// The most severe level shown, nil when there is no alert.
        public var highestLevel: NavAlertLevel? { alerts.map(\.level).max() }
    }

    public var engine: ObstacleAlertEngine
    private var debouncer: NavAlertDebouncer<ObstacleAlert>
    /// Alerts of the last update, most important first.
    public private(set) var alerts: [ObstacleAlert] = []

    public init(engine: ObstacleAlertEngine = .init(), clearDelaySeconds: TimeInterval = 8,
                downgradeDelaySeconds: TimeInterval = 5, raiseDelaySeconds: TimeInterval = 1) {
        self.engine = engine
        self.debouncer = NavAlertDebouncer(clearDelay: clearDelaySeconds, downgradeDelay: downgradeDelaySeconds,
                                           raiseDelay: raiseDelaySeconds)
    }

    /// Evaluates obstacles and terrain for `state` (time taken from `state.timestamp`).
    @discardableResult
    public mutating func update(_ state: NavAircraftState, obstacles: [Obstacle], terrainInhibitNear: [Coordinate] = []) -> Update {
        let detected = engine.evaluate(state, obstacles: obstacles, terrainInhibitNear: terrainInhibitNear)
        let result = debouncer.update(detected: detected, now: state.timestamp)
        alerts = result.visible.sorted(by: ObstacleAlert.priorityOrder)
        return Update(alerts: alerts, newAlerts: result.new.sorted(by: ObstacleAlert.priorityOrder), clearedAlertIDs: result.cleared)
    }

    /// Silences an alert until it escalates or clears.
    public mutating func acknowledge(alertID: String) {
        debouncer.acknowledge(alertID)
        alerts = debouncer.visibleAlerts().sorted(by: ObstacleAlert.priorityOrder)
    }

    /// Silences every current alert.
    public mutating func acknowledgeAll() {
        debouncer.acknowledgeAll()
        alerts = debouncer.visibleAlerts().sorted(by: ObstacleAlert.priorityOrder)
    }

    /// Forgets all alert state.
    public mutating func reset() {
        debouncer.removeAll()
        alerts = []
    }
}
