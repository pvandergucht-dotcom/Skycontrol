import Foundation
import SkyCore

// Internal helpers shared by the SkyNav engines. Nothing here is public, so
// none of these names can clash with other SkyKit modules in the app.

/// Navigation maths not provided by SkyCore.
enum NavMath {
    /// Feet in one international nautical mile (1852 m / 0.3048 m ≈ 6076.12 ft).
    static let feetPerNM = UnitConversion.metersPerNM / UnitConversion.metersPerFoot

    /// A finite value or nil.
    static func finite(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }

    static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(upper, max(lower, value))
    }

    /// Weighted circular mean of angles in degrees (handles the 359°/001° wrap).
    /// Returns nil when the resultant vector vanishes.
    static func circularMean(_ samples: [(angle: Double, weight: Double)]) -> Double? {
        var x = 0.0, y = 0.0
        for s in samples where s.angle.isFinite && s.weight.isFinite && s.weight > 0 {
            x += s.weight * sin(Geodesy.rad(s.angle))
            y += s.weight * cos(Geodesy.rad(s.angle))
        }
        guard x * x + y * y > 1e-18 else { return nil }
        return Geodesy.normalize(Geodesy.deg(atan2(x, y)))
    }

    /// Interpolates between two directions the short way round.
    static func interpolateAngle(_ a: Double, _ b: Double, fraction: Double) -> Double {
        Geodesy.normalize(a + Geodesy.angleDifference(a, b) * fraction)
    }

    /// Solution of the wind triangle for a desired ground track.
    struct WindSolution: Hashable, Sendable {
        var headingTrue: Double
        /// May be ≤ 0 when the headwind exceeds the along-track air speed.
        var groundSpeedKt: Double
        var windCorrectionAngle: Double
    }

    /// Heading and ground speed that make good `trackTrue` at `trueAirspeedKt` in `wind`.
    /// Returns nil when the crosswind component exceeds the TAS (the track cannot be held).
    static func windTriangle(trackTrue: Double, trueAirspeedKt tas: Double, wind: Wind) -> WindSolution? {
        guard tas.isFinite, tas > 0, trackTrue.isFinite else { return nil }
        let relative = Geodesy.rad(wind.directionTrue - trackTrue)
        let crosswind = wind.speedKt * sin(relative)      // from the right positive
        let headwind = wind.speedKt * cos(relative)
        guard abs(crosswind) <= tas else { return nil }
        let wca = asin(crosswind / tas)
        let gs = tas * cos(wca) - headwind
        return WindSolution(headingTrue: Geodesy.normalize(trackTrue + Geodesy.deg(wca)),
                            groundSpeedKt: gs, windCorrectionAngle: Geodesy.deg(wca))
    }

    /// Ground speed achievable along `trackTrue` (0 when the track cannot be made good).
    static func groundSpeed(trackTrue: Double, trueAirspeedKt: Double, wind: Wind) -> Double {
        guard let s = windTriangle(trackTrue: trackTrue, trueAirspeedKt: trueAirspeedKt, wind: wind) else { return 0 }
        return max(0, s.groundSpeedKt)
    }

    /// Clock position (1…12) of `bearingTrue` relative to `trackTrue` (12 = straight ahead).
    static func clockPosition(bearingTrue: Double, trackTrue: Double) -> Int {
        let relative = Geodesy.normalize(bearingTrue - trackTrue)
        let hour = Int((relative / 30).rounded()) % 12
        return hour == 0 ? 12 : hour
    }

    // MARK: Planar helpers (local projection, NM)

    /// Distance from `x` to the segment `a`–`b` and the parameter of the closest point.
    static func pointToSegment(_ x: PlanePoint, _ a: PlanePoint, _ b: PlanePoint) -> (distance: Double, t: Double) {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        let t = len2 > 1e-18 ? clamp(((x.x - a.x) * dx + (x.y - a.y) * dy) / len2, 0, 1) : 0
        let px = a.x + t * dx - x.x, py = a.y + t * dy - x.y
        return ((px * px + py * py).squareRoot(), t)
    }

    /// Parameter on `p`→`q` where it crosses the segment `s0`–`s1`, if it does.
    static func segmentIntersection(_ p: PlanePoint, _ q: PlanePoint, _ s0: PlanePoint, _ s1: PlanePoint) -> Double? {
        let r = PlanePoint(x: q.x - p.x, y: q.y - p.y)
        let s = PlanePoint(x: s1.x - s0.x, y: s1.y - s0.y)
        let denom = r.x * s.y - r.y * s.x
        guard abs(denom) > 1e-15 else { return nil }
        let qp = PlanePoint(x: s0.x - p.x, y: s0.y - p.y)
        let t = (qp.x * s.y - qp.y * s.x) / denom
        let u = (qp.x * r.y - qp.y * r.x) / denom
        return (0...1).contains(t) && (0...1).contains(u) ? t : nil
    }

    /// Closest approach between the path `a`→`b` and the boundary of `ring`:
    /// the distance in NM and the fraction (0…1) along the path where it occurs.
    static func closestApproach(from a: Coordinate, to b: Coordinate, ring: [Coordinate]) -> (distanceNM: Double, fraction: Double)? {
        guard ring.count >= 2 else { return nil }
        let proj = LocalProjection(origin: a)
        let p = proj.project(a), q = proj.project(b)
        let pts = ring.map(proj.project)
        var best: (distanceNM: Double, fraction: Double)?
        func consider(_ d: Double, _ f: Double) {
            if let b = best, !(d < b.distanceNM - 1e-12 || (abs(d - b.distanceNM) <= 1e-12 && f < b.fraction)) { return }
            best = (d, f)
        }
        for i in 0..<pts.count {
            let s0 = pts[i], s1 = pts[(i + 1) % pts.count]
            if let t = segmentIntersection(p, q, s0, s1) { consider(0, t); continue }
            consider(pointToSegment(p, s0, s1).distance, 0)
            consider(pointToSegment(q, s0, s1).distance, 1)
            let e0 = pointToSegment(s0, p, q), e1 = pointToSegment(s1, p, q)
            consider(e0.distance, e0.t)
            consider(e1.distance, e1.t)
        }
        return best
    }
}

/// Text formatting in canonical units (NM, ft, kt). The app can build its own
/// strings from the numeric fields when the pilot prefers other units.
enum NavText {
    static let formatter = UnitFormatter()

    static let utcCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        if let utc = TimeZone(identifier: "UTC") { c.timeZone = utc }
        return c
    }()

    static func fixed(_ value: Double, _ decimals: Int) -> String {
        guard value.isFinite else { return "–" }
        let d = max(0, min(6, decimals))
        let scale = pow(10.0, Double(d))
        let rounded = (value * scale).rounded() / scale
        return String(format: "%.\(d)f", rounded == 0 ? 0 : rounded)
    }

    /// "3.2 NM" (one decimal below 10 NM).
    static func nm(_ value: Double) -> String { "\(fixed(value, value < 10 ? 1 : 0)) NM" }

    /// "1500 ft".
    static func ft(_ value: Double) -> String { "\(fixed(value, 0)) ft" }

    /// "045°".
    static func heading(_ value: Double) -> String { formatter.heading(value) }

    /// "12:34" (minutes:seconds) below one hour, "1h05" above.
    static func ete(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "–" }
        let total = Int(max(0, seconds).rounded())
        if total >= 3600 {
            return String(format: "%dh%02d", total / 3600, (total % 3600) / 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// "14:35Z".
    static func eta(_ date: Date) -> String {
        let c = utcCalendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02dZ", c.hour ?? 0, c.minute ?? 0)
    }

    /// Display name of an obstacle type.
    static func obstacleName(_ type: ObstacleType) -> String {
        switch type {
        case .windTurbine: "Wind turbine"
        case .mast: "Mast"
        case .antenna: "Antenna"
        case .chimney: "Chimney"
        case .building: "Building"
        case .tower: "Tower"
        case .crane: "Crane"
        case .powerline: "Power line"
        case .other: "Obstacle"
        }
    }
}

/// Short phrases for spoken (text-to-speech) alerts, in English.
enum NavSpeech {
    static let acronyms: Set<String> = ["CTR", "TMA", "CTA", "ATZ", "MATZ", "RMZ", "TMZ", "TRA", "TSA", "CBA", "LFA",
                                        "FIR", "UIR", "FIS", "MIL", "AWY", "CTA", "TIZ", "TIA", "MCTR"]

    /// NATO phonetic name of an airspace class ("Delta"); nil for unclassified airspace.
    static func phonetic(_ c: AirspaceClass) -> String? {
        switch c {
        case .a: "Alpha"
        case .b: "Bravo"
        case .c: "Charlie"
        case .d: "Delta"
        case .e: "Echo"
        case .f: "Foxtrot"
        case .g: "Golf"
        case .unclassified: nil
        }
    }

    /// " class Delta" or "".
    static func classPhrase(_ c: AirspaceClass) -> String {
        phonetic(c).map { " class \($0)" } ?? ""
    }

    /// "in 2 minutes", "in 1 minute", "in 40 seconds", "now".
    static func timePhrase(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 5 else { return "now" }
        if seconds < 55 {
            let s = max(10, Int((seconds / 10).rounded()) * 10)
            return "in \(s) seconds"
        }
        let m = max(1, Int((seconds / 60).rounded()))
        return m == 1 ? "in 1 minute" : "in \(m) minutes"
    }

    /// "0.4 miles", "1 mile", "3 miles" (nautical miles, as pilots say).
    static func distancePhrase(_ nm: Double) -> String {
        guard nm.isFinite else { return "" }
        if nm < 0.95 { return "\(NavText.fixed(max(0.1, nm), 1)) miles" }
        let n = Int(nm.rounded())
        return n == 1 ? "1 mile" : "\(n) miles"
    }

    /// "150 feet" (rounded to 10 ft below 1000 ft, to 100 ft above).
    static func feetPhrase(_ ft: Double) -> String {
        let a = abs(ft)
        let r = a < 1000 ? (a / 10).rounded() * 10 : (a / 100).rounded() * 100
        return "\(Int(r)) feet"
    }

    /// Makes all-caps names speakable: "ANTWERPEN CTR" → "Antwerpen CTR".
    /// Acronyms, short words and identifiers containing digits are kept.
    static func spokenName(_ name: String) -> String {
        name.split(separator: " ", omittingEmptySubsequences: true).map { word -> String in
            let w = String(word)
            let letters = w.filter(\.isLetter)
            guard letters.count >= 4, !w.contains(where: \.isNumber), !acronyms.contains(w),
                  letters.allSatisfy(\.isUppercase) else { return w }
            return w.prefix(1) + w.dropFirst().lowercased()
        }.joined(separator: " ")
    }
}

extension KeyedDecodingContainer {
    /// Lenient decoding for persisted settings: a missing or malformed value falls back to `default`.
    func navValue<T: Decodable>(_ key: Key, default value: T) -> T {
        if let decoded = try? decodeIfPresent(T.self, forKey: key) { return decoded }
        return value
    }
}
