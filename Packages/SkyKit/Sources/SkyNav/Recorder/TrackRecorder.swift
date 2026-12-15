import Foundation
import SkyCore

/// Summary statistics of a track.
public struct TrackRecorderStatistics: Hashable, Sendable {
    public var pointCount: Int
    public var distanceNM: Double
    public var durationSeconds: TimeInterval
    public var maximumAltitudeFt: Double?
    public var maximumGroundSpeedKt: Double?
    /// Distance ÷ total duration.
    public var averageGroundSpeedKt: Double?
    /// Time spent moving faster than 5 kt (segment speed).
    public var movingSeconds: TimeInterval
    /// Distance moved ÷ moving time.
    public var averageMovingGroundSpeedKt: Double?

    /// Statistics of a list of fixes (sorted by time). Ground speeds missing from the fixes
    /// are taken from the segment speeds for the maximum.
    public init(points: [PositionFix]) {
        pointCount = points.count
        var distance = 0.0, moving = 0.0, movingDistance = 0.0
        var maxGS = points.compactMap { NavMath.finite($0.groundSpeedKt) }.max()
        let useSegmentSpeeds = maxGS == nil
        for (a, b) in zip(points, points.dropFirst()) {
            let d = Geodesy.distanceNM(a.coordinate, b.coordinate)
            let dt = b.timestamp.timeIntervalSince(a.timestamp)
            distance += d
            guard dt > 0 else { continue }
            let speed = d / dt * 3600
            if speed > 5 {
                moving += dt
                movingDistance += d
            }
            if useSegmentSpeeds { maxGS = max(maxGS ?? 0, speed) }
        }
        distanceNM = distance
        if let first = points.first, let last = points.last {
            durationSeconds = max(0, last.timestamp.timeIntervalSince(first.timestamp))
        } else {
            durationSeconds = 0
        }
        maximumAltitudeFt = points.compactMap { NavMath.finite($0.altitudeFt) }.max()
        maximumGroundSpeedKt = maxGS
        averageGroundSpeedKt = durationSeconds > 0 ? distance / durationSeconds * 3600 : nil
        movingSeconds = moving
        averageMovingGroundSpeedKt = moving > 0 ? movingDistance / moving * 3600 : nil
    }

    public init(track: RecordedTrack) { self.init(points: track.points) }
}

/// Records a decimated breadcrumb track.
///
/// A fix is recorded when, relative to the last recorded point (time must increase):
/// * it moved more than `minimumDistanceM` (30 m) AND at least `minimumIntervalSeconds` (1 s)
///   passed, or
/// * the track changed by more than `trackChangeDegrees` (5°, only above 5 kt), or
/// * the altitude changed by more than `altitudeChangeFt` (50 ft), or
/// * `maximumIntervalSeconds` (10 s) elapsed.
///
/// When more than `maximumPoints` are stored every other interior point is dropped (the first
/// and last points are kept), halving the density of the older part of the track.
public struct TrackRecorder: Sendable {
    public struct Configuration: Codable, Hashable, Sendable {
        public var minimumDistanceM: Double = 30
        public var minimumIntervalSeconds: Double = 1
        public var trackChangeDegrees: Double = 5
        /// Track changes are only considered above this ground speed.
        public var trackChangeMinimumSpeedKt: Double = 5
        public var altitudeChangeFt: Double = 50
        public var maximumIntervalSeconds: Double = 10
        public var maximumPoints: Int = 20_000

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Configuration()
            minimumDistanceM = c.navValue(.minimumDistanceM, default: d.minimumDistanceM)
            minimumIntervalSeconds = c.navValue(.minimumIntervalSeconds, default: d.minimumIntervalSeconds)
            trackChangeDegrees = c.navValue(.trackChangeDegrees, default: d.trackChangeDegrees)
            trackChangeMinimumSpeedKt = c.navValue(.trackChangeMinimumSpeedKt, default: d.trackChangeMinimumSpeedKt)
            altitudeChangeFt = c.navValue(.altitudeChangeFt, default: d.altitudeChangeFt)
            maximumIntervalSeconds = c.navValue(.maximumIntervalSeconds, default: d.maximumIntervalSeconds)
            maximumPoints = c.navValue(.maximumPoints, default: d.maximumPoints)
        }
    }

    public var configuration: Configuration
    public var id: UUID
    public var name: String
    public var aircraftID: UUID?
    public var routeID: UUID?
    public private(set) var points: [PositionFix] = []
    /// The latest fix received (recorded or not).
    public private(set) var latestFix: PositionFix?
    /// How many times the track was thinned out to respect `maximumPoints`.
    public private(set) var downsampleCount = 0

    public init(id: UUID = UUID(), name: String = "", aircraftID: UUID? = nil, routeID: UUID? = nil,
                configuration: Configuration = .init()) {
        self.id = id
        self.name = name
        self.aircraftID = aircraftID
        self.routeID = routeID
        self.configuration = configuration
    }

    /// Offers a fix; returns true when it was recorded.
    @discardableResult
    public mutating func record(_ fix: PositionFix) -> Bool {
        guard fix.coordinate.isValid else { return false }
        if let latest = latestFix, fix.timestamp <= latest.timestamp { return false }
        latestFix = fix
        guard let last = points.last else {
            points.append(fix)
            return true
        }
        guard shouldRecord(fix, after: last) else { return false }
        points.append(fix)
        let cap = max(16, configuration.maximumPoints)
        if points.count > cap { downsample() }
        return true
    }

    func shouldRecord(_ fix: PositionFix, after last: PositionFix) -> Bool {
        let c = configuration
        let dt = fix.timestamp.timeIntervalSince(last.timestamp)
        guard dt > 0 else { return false }
        if dt >= c.maximumIntervalSeconds { return true }
        let movedM = Geodesy.distanceNM(last.coordinate, fix.coordinate) * UnitConversion.metersPerNM
        if movedM > c.minimumDistanceM && dt >= c.minimumIntervalSeconds { return true }
        if let a0 = NavMath.finite(last.altitudeFt), let a1 = NavMath.finite(fix.altitudeFt), abs(a1 - a0) > c.altitudeChangeFt {
            return true
        }
        let speed = NavMath.finite(fix.groundSpeedKt) ?? (movedM / UnitConversion.metersPerNM / dt * 3600)
        if speed >= c.trackChangeMinimumSpeedKt, let t0 = NavMath.finite(last.trackTrue), let t1 = NavMath.finite(fix.trackTrue),
           abs(Geodesy.angleDifference(t0, t1)) > c.trackChangeDegrees {
            return true
        }
        return false
    }

    private mutating func downsample() {
        guard points.count > 2, let last = points.last else { return }
        var thinned: [PositionFix] = []
        thinned.reserveCapacity(points.count / 2 + 2)
        for (i, p) in points.enumerated() where i % 2 == 0 && i < points.count - 1 { thinned.append(p) }
        thinned.append(last)
        points = thinned
        downsampleCount += 1
    }

    /// The recorded track; `includingLatest` appends the latest received fix when it was not
    /// recorded, so the track ends exactly where the aircraft is.
    public func track(includingLatest: Bool = true) -> RecordedTrack {
        var pts = points
        if includingLatest, let latest = latestFix, let last = pts.last, latest.timestamp > last.timestamp { pts.append(latest) }
        return RecordedTrack(id: id, name: name, points: pts, aircraftID: aircraftID, routeID: routeID)
    }

    public var statistics: TrackRecorderStatistics { TrackRecorderStatistics(points: track().points) }

    /// Clears the points (keeps id, name and configuration).
    public mutating func reset() {
        points = []
        latestFix = nil
        downsampleCount = 0
    }
}
