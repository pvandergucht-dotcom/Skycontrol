import Foundation
import SkyCore

/// Replays a recorded track with interpolation between its points.
///
/// Points with invalid coordinates or non-increasing timestamps are dropped. Missing ground
/// speed, track or vertical speed are derived from the neighbouring points.
public struct FlightSimulatorReplay: FlightSimulatorFixSource {
    public let track: RecordedTrack
    /// The usable points, strictly increasing in time.
    public let points: [PositionFix]
    /// When set, replayed fixes are stamped `timestampOrigin + elapsed` (e.g. "now") instead of
    /// the original times.
    public var timestampOrigin: Date?
    private let cumulative: [Double]

    public init(track: RecordedTrack, timestampOrigin: Date? = nil) {
        self.track = track
        self.timestampOrigin = timestampOrigin
        var clean: [PositionFix] = []
        for p in track.points.sorted(by: { $0.timestamp < $1.timestamp }) where p.coordinate.isValid {
            if let last = clean.last, p.timestamp <= last.timestamp { continue }
            clean.append(p)
        }
        self.points = clean
        var cum: [Double] = []
        var total = 0.0
        for (i, p) in clean.enumerated() {
            if i > 0 { total += Geodesy.distanceNM(clean[i - 1].coordinate, p.coordinate) }
            cum.append(total)
        }
        self.cumulative = cum
    }

    public var startTime: Date? { points.first?.timestamp }
    public var duration: TimeInterval {
        guard let a = points.first, let b = points.last else { return 0 }
        return b.timestamp.timeIntervalSince(a.timestamp)
    }
    public var totalDistanceNM: Double { cumulative.last ?? 0 }

    public func fix(at elapsed: TimeInterval) -> PositionFix? {
        guard let first = points.first, let last = points.last else { return nil }
        let e = NavMath.finite(elapsed) ?? 0
        let stamp: Date = timestampOrigin.map { $0.addingTimeInterval(max(0, e)) } ?? first.timestamp.addingTimeInterval(max(0, e))
        func stamped(_ p: PositionFix) -> PositionFix {
            var f = p
            f.timestamp = stamp
            f.source = .replay
            return f
        }
        if points.count == 1 || e <= 0 { return stamped(first) }
        let time = first.timestamp.addingTimeInterval(e)
        if time >= last.timestamp { return stamped(last) }
        var lo = 0, hi = points.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if points[mid].timestamp <= time { lo = mid } else { hi = mid }
        }
        let a = points[lo], b = points[hi]
        let span = b.timestamp.timeIntervalSince(a.timestamp)
        let f = span > 0 ? time.timeIntervalSince(a.timestamp) / span : 0
        let segment = Geodesy.distanceNM(a.coordinate, b.coordinate)
        func lerp(_ x: Double?, _ y: Double?) -> Double? {
            switch (NavMath.finite(x), NavMath.finite(y)) {
            case let (.some(u), .some(v)): return u + (v - u) * f
            case let (.some(u), .none): return u
            case let (.none, .some(v)): return v
            default: return nil
            }
        }
        let altitude = lerp(a.altitudeFt, b.altitudeFt)
        let groundSpeed = lerp(a.groundSpeedKt, b.groundSpeedKt) ?? (span > 0 ? segment / span * 3600 : nil)
        var track: Double?
        if let t0 = NavMath.finite(a.trackTrue), let t1 = NavMath.finite(b.trackTrue) {
            track = NavMath.interpolateAngle(t0, t1, fraction: f)
        } else if segment > 1e-6 {
            track = Geodesy.initialBearing(a.coordinate, b.coordinate)
        } else {
            track = NavMath.finite(a.trackTrue) ?? NavMath.finite(b.trackTrue)
        }
        var verticalSpeed = lerp(a.verticalSpeedFpm, b.verticalSpeedFpm)
        if verticalSpeed == nil, let a0 = NavMath.finite(a.altitudeFt), let a1 = NavMath.finite(b.altitudeFt), span > 0 {
            verticalSpeed = (a1 - a0) / span * 60
        }
        return PositionFix(timestamp: stamp, coordinate: Geodesy.interpolate(a.coordinate, b.coordinate, fraction: f),
                           altitudeFt: altitude, pressureAltitudeFt: lerp(a.pressureAltitudeFt, b.pressureAltitudeFt),
                           groundSpeedKt: groundSpeed, trackTrue: track, verticalSpeedFpm: verticalSpeed,
                           horizontalAccuracyM: a.horizontalAccuracyM, verticalAccuracyM: a.verticalAccuracyM, source: .replay)
    }

    public func elapsed(atDistanceNM distance: Double) -> TimeInterval {
        guard let first = points.first, let lastDistance = cumulative.last else { return 0 }
        let d = NavMath.finite(distance) ?? 0
        if d <= 0 || points.count == 1 { return 0 }
        if d >= lastDistance {
            let index = cumulative.firstIndex { $0 >= lastDistance } ?? (points.count - 1)
            return points[index].timestamp.timeIntervalSince(first.timestamp)
        }
        var lo = 0, hi = cumulative.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cumulative[mid] < d { lo = mid } else { hi = mid }
        }
        let span = cumulative[hi] - cumulative[lo]
        let f = span > 0 ? (d - cumulative[lo]) / span : 0
        let t0 = points[lo].timestamp.timeIntervalSince(first.timestamp)
        let t1 = points[hi].timestamp.timeIntervalSince(first.timestamp)
        return t0 + (t1 - t0) * f
    }
}

/// Simulated time for the simulator and replay: speed-up factor, pause/resume and seek, all
/// relative to explicit wall-clock instants (so it is deterministic and testable).
///
/// ```swift
/// var clock = FlightSimulatorClock(speedFactor: 4)
/// clock.start(at: .now)
/// let fix = simulator.fix(at: clock.elapsed(at: .now))
/// ```
public struct FlightSimulatorClock: Codable, Hashable, Sendable {
    public static let speedFactorRange: ClosedRange<Double> = 0.1...64

    public private(set) var speedFactor: Double
    public private(set) var isRunning = false
    private var anchorWallTime: Date?
    private var anchorElapsed: TimeInterval

    public init(speedFactor: Double = 1, elapsed: TimeInterval = 0) {
        self.speedFactor = Self.clampFactor(speedFactor)
        self.anchorElapsed = max(0, NavMath.finite(elapsed) ?? 0)
    }

    static func clampFactor(_ f: Double) -> Double {
        NavMath.clamp(NavMath.finite(f) ?? 1, speedFactorRange.lowerBound, speedFactorRange.upperBound)
    }

    /// Simulated seconds elapsed at `wallTime`.
    public func elapsed(at wallTime: Date) -> TimeInterval {
        guard isRunning, let anchor = anchorWallTime else { return anchorElapsed }
        return anchorElapsed + max(0, wallTime.timeIntervalSince(anchor)) * speedFactor
    }

    /// Starts (or resumes) the clock.
    public mutating func start(at wallTime: Date) {
        guard !isRunning else { return }
        anchorWallTime = wallTime
        isRunning = true
    }

    public mutating func resume(at wallTime: Date) { start(at: wallTime) }

    public mutating func pause(at wallTime: Date) {
        guard isRunning else { return }
        anchorElapsed = elapsed(at: wallTime)
        anchorWallTime = nil
        isRunning = false
    }

    /// Changes the speed-up factor from `wallTime` on (clamped to `speedFactorRange`).
    public mutating func setSpeedFactor(_ factor: Double, at wallTime: Date) {
        if isRunning {
            anchorElapsed = elapsed(at: wallTime)
            anchorWallTime = wallTime
        }
        speedFactor = Self.clampFactor(factor)
    }

    /// Jumps to `elapsed` simulated seconds (keeps running or paused).
    public mutating func seek(to elapsed: TimeInterval, at wallTime: Date) {
        anchorElapsed = max(0, NavMath.finite(elapsed) ?? 0)
        if isRunning { anchorWallTime = wallTime }
    }

    /// Back to zero, paused.
    public mutating func reset() {
        anchorElapsed = 0
        anchorWallTime = nil
        isRunning = false
    }
}

extension FlightSimulatorClock {
    /// The fix of `source` at `wallTime` (simulated elapsed time from this clock).
    public func fix(from source: some FlightSimulatorFixSource, at wallTime: Date) -> PositionFix? {
        source.fix(at: elapsed(at: wallTime))
    }

    /// Jumps to the moment `distance` NM of `source` have been covered ("seek to distance").
    public mutating func seek(toDistanceNM distance: Double, in source: some FlightSimulatorFixSource, at wallTime: Date) {
        seek(to: source.elapsed(atDistanceNM: distance), at: wallTime)
    }

    /// 0…1 progress through `source` at `wallTime` (1 for an empty run).
    public func progress(of source: some FlightSimulatorFixSource, at wallTime: Date) -> Double {
        guard source.duration > 0 else { return 1 }
        return NavMath.clamp(elapsed(at: wallTime) / source.duration, 0, 1)
    }

    /// True once the simulated time has reached the end of `source`.
    public func isFinished(_ source: some FlightSimulatorFixSource, at wallTime: Date) -> Bool {
        elapsed(at: wallTime) >= source.duration
    }
}
