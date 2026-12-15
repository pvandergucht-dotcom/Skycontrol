import Foundation
import SkyCore

/// An extended runway centre-line on the approach side of one runway end.
public struct RunwayCenterline: Identifiable, Hashable, Sendable {
    /// A tick mark across the line every `tickIntervalNM`.
    public struct Tick: Hashable, Sendable {
        /// Distance from the threshold, NM.
        public var distanceNM: Double
        public var center: Coordinate
        public var left: Coordinate
        public var right: Coordinate
        /// Every 5th tick (5 NM) is drawn longer.
        public var isMajor: Bool
    }

    public var airportID: String
    /// "EBAW".
    public var airportIdent: String
    /// "11/29".
    public var runwayDesignator: String
    /// Landing runway end, e.g. "29".
    public var runwayEndIdent: String
    /// Landing threshold (start of the line).
    public var threshold: Coordinate
    /// Landing direction (the runway end's true heading).
    public var landingCourseTrue: Double
    /// Direction in which the line extends from the threshold (landing course + 180°).
    public var outboundCourseTrue: Double
    /// Far end of the line.
    public var end: Coordinate
    public var lengthNM: Double
    public var ticks: [Tick]
    /// True when the heading or the threshold had to be derived (see `approximationNote`).
    public var isApproximate: Bool
    public var approximationNote: String?

    public var id: String { "\(airportID)-\(runwayEndIdent)" }
    /// The line as a polyline (threshold → end).
    public var points: [Coordinate] { [threshold, end] }
}

/// Builds extended runway centre-lines (default 5 NM, ticks every NM) for aerodromes.
///
/// Heading, in order of preference: the end's `trueHeading`; the bearing between both
/// thresholds; the opposite end's `trueHeading` + 180°; the designator (e.g. "07" → 070°
/// magnetic) converted to true with the magnetic model — APPROXIMATE: designators are rounded
/// to 10° and may be several years old, so the line can be off by up to about ±5–6°.
///
/// Threshold, in order of preference: the end's `threshold`; the opposite threshold moved back
/// by the runway length; the aerodrome reference point moved back by half the runway length;
/// the reference point itself — APPROXIMATE: the reference point is not necessarily on the
/// centre-line and displaced thresholds are ignored. Approximate lines are flagged so the map
/// can draw them differently.
public struct RunwayCenterlineBuilder: Sendable {
    public var lengthNM: Double
    public var tickIntervalNM: Double
    /// Half length of a normal tick (major ticks are twice as long).
    public var tickHalfWidthNM: Double
    public var magneticModel: any MagneticModel

    public init(lengthNM: Double = 5, tickIntervalNM: Double = 1, tickHalfWidthNM: Double = 0.12,
                magneticModel: any MagneticModel = MagneticVariation.defaultModel) {
        self.lengthNM = lengthNM
        self.tickIntervalNM = tickIntervalNM
        self.tickHalfWidthNM = tickHalfWidthNM
        self.magneticModel = magneticModel
    }

    /// Centre-lines of every runway end of `airport` whose heading can be determined.
    public func centerlines(for airport: Airport, date: Date = Date()) -> [RunwayCenterline] {
        guard airport.coordinate.isValid else { return [] }
        var result: [RunwayCenterline] = []
        for runway in airport.runways {
            let ends = Self.ends(of: runway)
            for (index, end) in ends.enumerated() {
                let opposite = ends.count == 2 ? ends[1 - index] : nil
                if let line = centerline(airport: airport, runway: runway, end: end, opposite: opposite, date: date) {
                    result.append(line)
                }
            }
        }
        return result
    }

    /// Centre-lines for all aerodromes within `radiusNM` of `center` (all of them when `center` is nil).
    public func centerlines(for airports: [Airport], near center: Coordinate? = nil, radiusNM: Double = 30,
                            date: Date = Date()) -> [RunwayCenterline] {
        airports.filter { a in
            guard let center else { return true }
            return Geodesy.distanceNM(center, a.coordinate) <= radiusNM
        }.flatMap { centerlines(for: $0, date: date) }
    }

    /// The runway's ends, or ends derived from its designator ("07L/25R") when none are stored.
    static func ends(of runway: Runway) -> [RunwayEnd] {
        if !runway.ends.isEmpty { return runway.ends }
        let parts = runway.designator.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.filter { !$0.isEmpty }.prefix(2).map { RunwayEnd(ident: $0) }
    }

    func centerline(airport: Airport, runway: Runway, end: RunwayEnd, opposite: RunwayEnd?, date: Date) -> RunwayCenterline? {
        var notes: [String] = []
        let thresholdKnown = end.threshold.map(\.isValid) ?? false
        let oppositeThreshold = opposite?.threshold.flatMap { $0.isValid ? $0 : nil }

        // Heading.
        let heading: Double
        if let h = NavMath.finite(end.trueHeading) {
            heading = Geodesy.normalize(h)
        } else if thresholdKnown, let a = end.threshold, let b = oppositeThreshold, Geodesy.distanceNM(a, b) > 0.01 {
            heading = Geodesy.initialBearing(a, b)
        } else if let h = NavMath.finite(opposite?.trueHeading) {
            heading = Geodesy.normalize(h + 180)
        } else if let m = end.nominalMagneticHeading {
            heading = MagneticVariation.trueDirection(fromMagnetic: m, at: airport.coordinate, date: date, model: magneticModel)
            notes.append("heading from runway designator")
        } else {
            return nil
        }

        // Threshold.
        let runwayLengthNM = NavMath.finite(runway.lengthM).map { max(0, $0) / UnitConversion.metersPerNM }
        let threshold: Coordinate
        if thresholdKnown, let t = end.threshold {
            threshold = t
        } else if let o = oppositeThreshold, let l = runwayLengthNM, l > 0 {
            threshold = Geodesy.destination(from: o, bearing: heading + 180, distanceNM: l)
            notes.append("threshold from opposite threshold and runway length")
        } else if let l = runwayLengthNM, l > 0 {
            threshold = Geodesy.destination(from: airport.coordinate, bearing: heading + 180, distanceNM: l / 2)
            notes.append("threshold from aerodrome reference point and runway length")
        } else {
            threshold = airport.coordinate
            notes.append("threshold at aerodrome reference point")
        }

        let length = max(0, NavMath.finite(lengthNM) ?? 5)
        let outbound = Geodesy.normalize(heading + 180)
        let interval = NavMath.finite(tickIntervalNM).flatMap { $0 > 0 ? $0 : nil }
        var ticks: [RunwayCenterline.Tick] = []
        if let interval, length > 0 {
            let count = min(100, Int((length / interval + 1e-9).rounded(.down)))
            if count >= 1 {
                for k in 1...count {
                    let d = Double(k) * interval
                    let c = Geodesy.destination(from: threshold, bearing: outbound, distanceNM: d)
                    let major = abs((d / 5).rounded() - d / 5) < 1e-9
                    let half = max(0, tickHalfWidthNM) * (major ? 2 : 1)
                    ticks.append(RunwayCenterline.Tick(distanceNM: d, center: c,
                                                       left: Geodesy.destination(from: c, bearing: outbound - 90, distanceNM: half),
                                                       right: Geodesy.destination(from: c, bearing: outbound + 90, distanceNM: half),
                                                       isMajor: major))
                }
            }
        }
        return RunwayCenterline(airportID: airport.id, airportIdent: airport.displayIdent, runwayDesignator: runway.designator,
                                runwayEndIdent: end.ident, threshold: threshold, landingCourseTrue: heading,
                                outboundCourseTrue: outbound,
                                end: Geodesy.destination(from: threshold, bearing: outbound, distanceNM: length),
                                lengthNM: length, ticks: ticks, isApproximate: !notes.isEmpty,
                                approximationNote: notes.isEmpty ? nil : "Approximate: " + notes.joined(separator: "; "))
    }
}
