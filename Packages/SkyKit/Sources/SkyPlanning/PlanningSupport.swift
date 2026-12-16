import Foundation
import SkyCore

// Internal helpers shared by the SkyPlanning files: route geometry with
// cumulative distances, deterministic UTC/number formatting and small maths.

/// Precomputed geometry of a route: legs, cumulative distances and helpers to
/// map between "distance from departure" and positions.
struct PlanningRouteGeometry: Sendable {
    let waypoints: [RouteWaypoint]
    let legs: [RouteLeg]
    /// Distance from departure at the start of each leg.
    let starts: [Double]
    let totalDistanceNM: Double

    init(route: Route) {
        waypoints = route.waypoints
        legs = route.legs
        var s = 0.0
        var st: [Double] = []
        st.reserveCapacity(legs.count)
        for leg in legs {
            st.append(s)
            s += max(0, leg.distanceNM.isFinite ? leg.distanceNM : 0)
        }
        starts = st
        totalDistanceNM = s
    }

    /// Distance from departure of each waypoint (count == waypoints.count when legs exist).
    var waypointDistances: [Double] {
        guard !legs.isEmpty else { return waypoints.isEmpty ? [] : [0] }
        return starts + [totalDistanceNM]
    }

    func legLength(_ k: Int) -> Double {
        guard legs.indices.contains(k) else { return 0 }
        return max(0, legs[k].distanceNM)
    }

    /// Index of the leg containing distance `s` (the later leg at a boundary).
    func legIndex(atDistanceNM s: Double) -> Int {
        guard !legs.isEmpty else { return 0 }
        var idx = 0
        for k in legs.indices where starts[k] <= s + 1e-12 { idx = k }
        return idx
    }

    /// Position at distance `s` from the departure (clamped to the route).
    func position(atDistanceNM s: Double) -> (coordinate: Coordinate, legIndex: Int) {
        guard !legs.isEmpty else {
            return (waypoints.first?.coordinate ?? Coordinate(0, 0), 0)
        }
        let clamped = max(0, min(totalDistanceNM, s.isFinite ? s : 0))
        let k = legIndex(atDistanceNM: clamped)
        let leg = legs[k]
        let length = legLength(k)
        let f = length > 1e-12 ? max(0, min(1, (clamped - starts[k]) / length)) : 0
        return (Geodesy.interpolate(leg.from.coordinate, leg.to.coordinate, fraction: f), k)
    }

    /// Closest approach of `point` to the route.
    func project(_ point: Coordinate) -> RouteProjection? {
        guard !legs.isEmpty else {
            guard let w = waypoints.first else { return nil }
            return RouteProjection(alongNM: 0, crossTrackNM: 0, distanceNM: Geodesy.distanceNM(point, w.coordinate), legIndex: 0)
        }
        var best: RouteProjection?
        for (k, leg) in legs.enumerated() {
            let length = legLength(k)
            let d = Geodesy.distanceToSegmentNM(point, leg.from.coordinate, leg.to.coordinate)
            guard d.isFinite else { continue }
            if let b = best, b.distanceNM <= d { continue }
            var along = 0.0
            var cross = 0.0
            if length > 1e-9 {
                along = max(0, min(length, Geodesy.alongTrackNM(point, from: leg.from.coordinate, to: leg.to.coordinate)))
                cross = Geodesy.crossTrackNM(point, from: leg.from.coordinate, to: leg.to.coordinate)
            }
            best = RouteProjection(alongNM: starts[k] + along, crossTrackNM: cross, distanceNM: d, legIndex: k)
        }
        return best
    }

    var boundingBox: BoundingBox? { BoundingBox(containing: waypoints.map(\.coordinate)) }
}

/// Result of projecting a point onto a route.
struct RouteProjection: Sendable {
    /// Distance from departure of the closest point on the route.
    var alongNM: Double
    /// Signed cross-track distance (positive = right of course).
    var crossTrackNM: Double
    /// Unsigned shortest distance to the route.
    var distanceNM: Double
    var legIndex: Int
}

/// Deterministic formatting helpers (POSIX, UTC) for exporters and messages.
enum PlanningFormat {
    static let utcCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        if let utc = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) { c.timeZone = utc }
        return c
    }()

    static func pad2(_ n: Int) -> String { n < 10 && n >= 0 ? "0\(n)" : "\(n)" }

    /// "09:07" — UTC clock time rounded to the nearest minute.
    static func utcTime(_ date: Date) -> String {
        guard date.timeIntervalSinceReferenceDate.isFinite else { return "--:--" }
        let c = utcCalendar.dateComponents([.hour, .minute], from: date.addingTimeInterval(30))
        return "\(pad2(c.hour ?? 0)):\(pad2(c.minute ?? 0))"
    }

    /// "2026-06-15 09:07Z".
    static func utcDateTime(_ date: Date) -> String {
        guard date.timeIntervalSinceReferenceDate.isFinite else { return "—" }
        let c = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute], from: date.addingTimeInterval(30))
        return "\(c.year ?? 0)-\(pad2(c.month ?? 0))-\(pad2(c.day ?? 0)) \(pad2(c.hour ?? 0)):\(pad2(c.minute ?? 0))Z"
    }

    /// "2026-06-15".
    static func utcDate(_ date: Date) -> String {
        guard date.timeIntervalSinceReferenceDate.isFinite else { return "—" }
        let c = utcCalendar.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(pad2(c.month ?? 0))-\(pad2(c.day ?? 0))"
    }

    static func fixed(_ v: Double, _ decimals: Int) -> String {
        guard v.isFinite else { return v.isNaN ? "—" : (v > 0 ? "∞" : "-∞") }
        let s = String(format: "%.\(max(0, min(6, decimals)))f", v)
        // Avoid "-0" / "-0.0".
        if s.hasPrefix("-"), Double(s) == 0 { return String(s.dropFirst()) }
        return s
    }

    /// Whole-number rendering safe for any Double.
    static func int(_ v: Double) -> String { fixed(v.rounded(), 0) }

    /// "1:05" (h:mm) from seconds; "—" for non-finite input.
    static func hmm(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "—" }
        let total = Int(min(1e7, max(0, (seconds / 60).rounded())))
        return "\(total / 60):\(pad2(total % 60))"
    }

    /// Minutes as "25 min".
    static func minutes(_ minutes: Double) -> String { "\(int(minutes)) min" }

    /// Three-digit direction "045°" (360 for north).
    static func direction(_ degrees: Double) -> String {
        guard degrees.isFinite else { return "—" }
        var d = Int(Geodesy.normalize(degrees).rounded())
        if d == 0 { d = 360 }
        if d < 10 { return "00\(d)°" }
        if d < 100 { return "0\(d)°" }
        return "\(d)°"
    }

    /// Signed angle "+4°" / "-12°".
    static func signedDegrees(_ v: Double) -> String {
        guard v.isFinite else { return "—" }
        let r = PlanningMath.safeInt(v.rounded())
        return r > 0 ? "+\(r)°" : (r == 0 ? "0°" : "\(r)°")
    }

    /// Altitude label: "2500 ft" or "FL055" above the transition altitude.
    static func altitude(_ ft: Double, transitionAltitudeFt: Double = 4500) -> String {
        guard ft.isFinite else { return ft > 0 ? "UNL" : "—" }
        if ft > transitionAltitudeFt + 0.5 {
            return flightLevel(PlanningMath.safeInt((ft / 100).rounded()))
        }
        return "\(int(ft)) ft"
    }

    /// "FL055" (three digits, more for absurd values).
    static func flightLevel(_ fl: Int) -> String {
        "FL" + (fl >= 0 && fl < 10 ? "00\(fl)" : (fl >= 0 && fl < 100 ? "0\(fl)" : "\(fl)"))
    }
}

enum PlanningMath {
    /// Rounds `value` up to the next multiple of `step` (tolerant of tiny float noise).
    static func roundUp(_ value: Double, to step: Double) -> Double {
        guard step > 0, value.isFinite else { return value }
        return (((value - 1e-6) / step).rounded(.up)) * step
    }

    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { max(lo, min(hi, v)) }

    /// Merges overlapping/touching closed ranges (input need not be sorted).
    static func merge(_ ranges: [ClosedRange<Double>], gap: Double = 1e-6) -> [ClosedRange<Double>] {
        let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
        var out: [ClosedRange<Double>] = []
        for r in sorted {
            if let last = out.last, r.lowerBound <= last.upperBound + gap {
                out[out.count - 1] = last.lowerBound...max(last.upperBound, r.upperBound)
            } else {
                out.append(r)
            }
        }
        return out
    }

    static func finiteOr(_ v: Double, _ fallback: Double) -> Double { v.isFinite ? v : fallback }

    /// `Int(v)` that never traps: NaN → 0, values beyond ±1e15 are clamped.
    static func safeInt(_ v: Double) -> Int {
        guard v.isFinite else { return v.isNaN ? 0 : (v > 0 ? 1_000_000_000_000_000 : -1_000_000_000_000_000) }
        return Int(max(-1e15, min(1e15, v)))
    }
}

/// Sun events for the solar day nearest a given time.
enum PlanningSun {
    /// `SunCalculator.sunTimes` works on UTC calendar days. Far from the Greenwich
    /// meridian the UTC day can hold the "wrong" solar day (e.g. 22:00Z is the next
    /// local morning at 150°E), so pick the day whose solar noon is within 12 h of `time`.
    /// For Belgium this is always the UTC day of `time`.
    static func sunTimes(near time: Date, at coordinate: Coordinate) -> SunCalculator.SunTimes {
        let sameDay = SunCalculator.sunTimes(on: time, at: coordinate)
        let offset = time.timeIntervalSince(sameDay.solarNoon)
        guard offset.isFinite else { return sameDay }
        if offset > 12 * 3600 { return SunCalculator.sunTimes(on: time.addingTimeInterval(86_400), at: coordinate) }
        if offset < -12 * 3600 { return SunCalculator.sunTimes(on: time.addingTimeInterval(-86_400), at: coordinate) }
        return sameDay
    }
}
