import Foundation
import SkyCore

/// Smooths ground speed and track and estimates vertical speed from a stream of
/// GPS fixes. Value type; the navigation engine owns one.
///
/// * Ground speed: exponential moving average with time constant `timeConstantSeconds`.
/// * Track: the velocity VECTOR (east/north components) is averaged, so 359° and 001°
///   average to 000°, not 180°. Samples are weighted by speed, so the noisy track of
///   a nearly stationary aircraft has little influence.
/// * Missing ground speed / track are derived from consecutive positions.
/// * Vertical speed: the reported value (EMA-smoothed) when the fix has one, otherwise a
///   least-squares slope over the altitude history of the last `verticalSpeedWindowSeconds`.
public struct NavMotionFilter: Hashable, Sendable {
    /// Smoothed motion values. nil means unknown.
    public struct Output: Hashable, Sendable {
        public var groundSpeedKt: Double?
        public var trackTrue: Double?
        public var verticalSpeedFpm: Double?
        public init(groundSpeedKt: Double? = nil, trackTrue: Double? = nil, verticalSpeedFpm: Double? = nil) {
            self.groundSpeedKt = groundSpeedKt
            self.trackTrue = trackTrue
            self.verticalSpeedFpm = verticalSpeedFpm
        }
    }

    struct AltitudeSample: Hashable, Sendable {
        var time: Date
        var altitudeFt: Double
    }

    /// EMA time constant in seconds; 0 disables smoothing.
    public var timeConstantSeconds: Double
    /// Altitude history used for the vertical-speed regression.
    public var verticalSpeedWindowSeconds: Double
    /// A gap between fixes longer than this resets the filter.
    public var maximumGapSeconds: Double

    public private(set) var output = Output()
    public private(set) var lastFix: PositionFix?

    private var speed: Double?
    private var velocityEast: Double?
    private var velocityNorth: Double?
    private var reportedVerticalSpeed: Double?
    private var altitudeHistory: [AltitudeSample] = []

    public init(timeConstantSeconds: Double = 2, verticalSpeedWindowSeconds: Double = 6, maximumGapSeconds: Double = 30) {
        self.timeConstantSeconds = timeConstantSeconds
        self.verticalSpeedWindowSeconds = verticalSpeedWindowSeconds
        self.maximumGapSeconds = maximumGapSeconds
    }

    /// Forgets all history.
    public mutating func reset() {
        self = NavMotionFilter(timeConstantSeconds: timeConstantSeconds, verticalSpeedWindowSeconds: verticalSpeedWindowSeconds,
                               maximumGapSeconds: maximumGapSeconds)
    }

    /// Feeds one fix. Fixes not newer than the previous one are ignored.
    @discardableResult
    public mutating func update(_ fix: PositionFix) -> Output {
        var dt: Double?
        if let prev = lastFix {
            let d = fix.timestamp.timeIntervalSince(prev.timestamp)
            if !(d > 0) { return output }
            dt = d
        }
        let continuous = dt.map { $0 <= maximumGapSeconds } ?? false
        if !continuous {
            // First fix or a long gap: start over.
            speed = nil; velocityEast = nil; velocityNorth = nil; reportedVerticalSpeed = nil
            altitudeHistory.removeAll()
        }

        // Raw values, derived from positions when the receiver does not report them.
        var rawSpeed = NavMath.finite(fix.groundSpeedKt).map { max(0, $0) }
        var rawTrack = NavMath.finite(fix.trackTrue).map(Geodesy.normalize)
        if continuous, let prev = lastFix, let dt, rawSpeed == nil || rawTrack == nil {
            let distance = Geodesy.distanceNM(prev.coordinate, fix.coordinate)
            if rawSpeed == nil { rawSpeed = distance / dt * 3600 }
            if rawTrack == nil, distance > 0.003 { rawTrack = Geodesy.initialBearing(prev.coordinate, fix.coordinate) }
        }

        let alpha: Double
        if continuous, let dt, timeConstantSeconds > 0 {
            alpha = 1 - exp(-dt / timeConstantSeconds)
        } else {
            alpha = 1
        }

        if let s = rawSpeed {
            if let current = speed { speed = current + alpha * (s - current) } else { speed = s }
        }

        if let trk = rawTrack {
            let weight = max(rawSpeed ?? speed ?? 1, 0.5)
            let e = weight * sin(Geodesy.rad(trk)), n = weight * cos(Geodesy.rad(trk))
            if let ve = velocityEast, let vn = velocityNorth {
                velocityEast = ve + alpha * (e - ve)
                velocityNorth = vn + alpha * (n - vn)
            } else {
                velocityEast = e
                velocityNorth = n
            }
        }

        var track: Double?
        if let ve = velocityEast, let vn = velocityNorth, ve * ve + vn * vn > 1e-12 {
            track = Geodesy.normalize(Geodesy.deg(atan2(ve, vn)))
        }

        // Vertical speed.
        if let alt = NavMath.finite(fix.altitudeFt) {
            altitudeHistory.append(AltitudeSample(time: fix.timestamp, altitudeFt: alt))
            let cutoff = fix.timestamp.addingTimeInterval(-max(0, verticalSpeedWindowSeconds))
            while altitudeHistory.count > 2, let first = altitudeHistory.first, first.time < cutoff {
                altitudeHistory.removeFirst()
            }
            if altitudeHistory.count > 120 { altitudeHistory.removeFirst(altitudeHistory.count - 120) }
        }
        var verticalSpeed: Double?
        if let reported = NavMath.finite(fix.verticalSpeedFpm) {
            if let current = reportedVerticalSpeed {
                reportedVerticalSpeed = current + alpha * (reported - current)
            } else {
                reportedVerticalSpeed = reported
            }
            verticalSpeed = reportedVerticalSpeed
        } else {
            reportedVerticalSpeed = nil
            verticalSpeed = Self.regressionSlopeFpm(altitudeHistory)
        }

        lastFix = fix
        output = Output(groundSpeedKt: speed, trackTrue: track, verticalSpeedFpm: verticalSpeed)
        return output
    }

    /// Least-squares slope of altitude over time, ft/min. Needs ≥ 2 samples spanning ≥ 0.5 s.
    static func regressionSlopeFpm(_ samples: [AltitudeSample]) -> Double? {
        guard samples.count >= 2, let first = samples.first, let last = samples.last,
              last.time.timeIntervalSince(first.time) >= 0.5 else { return nil }
        let ts = samples.map { $0.time.timeIntervalSince(first.time) }
        let n = Double(samples.count)
        let meanT = ts.reduce(0, +) / n
        let meanA = samples.reduce(0) { $0 + $1.altitudeFt } / n
        var num = 0.0, den = 0.0
        for (t, s) in zip(ts, samples) {
            num += (t - meanT) * (s.altitudeFt - meanA)
            den += (t - meanT) * (t - meanT)
        }
        guard den > 1e-12 else { return nil }
        return num / den * 60
    }
}
