import Foundation
import SkyCore

/// The lateral extent of one flight information region, identified by its
/// ICAO location indicator (`EBBU`, `EHAA`, `LFFF`, `LFEE`, `EDGG`, `EDWW`, `EGTT`).
public struct FPLFIRBoundary: Codable, Hashable, Sendable, Identifiable {
    public var id: String { identifier }
    /// Four-letter ICAO identifier used in `EET/`.
    public var identifier: String
    public var name: String?
    /// Closed rings.
    public var polygons: [[Coordinate]]

    public init(identifier: String, name: String? = nil, polygons: [[Coordinate]]) {
        self.identifier = FPLText.code(identifier)
        self.name = name
        self.polygons = polygons
    }

    /// A boundary from an airspace record. Fails when no ICAO identifier can be
    /// derived (see `icaoIdentifier(for:)`) or the airspace has no geometry.
    public init?(airspace: Airspace) {
        guard let id = Self.icaoIdentifier(for: airspace), airspace.polygons.contains(where: { $0.count >= 3 }) else { return nil }
        self.init(identifier: id, name: airspace.name, polygons: airspace.polygons.filter { $0.count >= 3 })
    }

    /// FIR boundaries for every `.fir` airspace with a derivable identifier.
    /// UIRs are ignored (VFR flights stay below them).
    public static func boundaries(from airspaces: [Airspace]) -> [FPLFIRBoundary] {
        airspaces.filter { $0.type == .fir }.compactMap(FPLFIRBoundary.init(airspace:))
    }

    /// Names of FIRs around Belgium, for data that carries a name but no ICAO
    /// code. A convenience only — data that includes the code is preferred.
    public static let knownFIRNames: [String: String] = [
        "BRUSSELS": "EBBU", "BRUXELLES": "EBBU", "BRUSSEL": "EBBU",
        "AMSTERDAM": "EHAA", "PARIS": "LFFF", "REIMS": "LFEE", "BREST": "LFRR",
        "LANGEN": "EDGG", "BREMEN": "EDWW", "MUNCHEN": "EDMM", "MUENCHEN": "EDMM", "LONDON": "EGTT",
    ]

    private static let nonIdentifierWords: Set<String> = ["FIR", "UIR", "AREA", "ZONE", "PART", "WEST", "EAST", "NORD", "SUD"]

    /// Derives the ICAO identifier: the airspace id when it is four letters,
    /// else a four-letter word of the id or name (`"EHAA AMSTERDAM FIR"`), else a
    /// known FIR name (`"LANGEN FIR"` → `EDGG`).
    public static func icaoIdentifier(for airspace: Airspace) -> String? {
        let id = FPLText.ascii(airspace.id).trimmingCharacters(in: .whitespaces)
        if FPLText.isLocationIndicator(id) { return id }
        let words = FPLText.tokens(String(FPLText.ascii(airspace.id + " " + airspace.name).map { FPLText.isAlphanumeric($0) ? $0 : " " }))
        if let w = words.first(where: { FPLText.isLocationIndicator($0) && !nonIdentifierWords.contains($0) }) { return w }
        for w in words { if let known = knownFIRNames[w] { return known } }
        return nil
    }

    public func contains(_ point: Coordinate) -> Bool {
        polygons.contains { PolygonMath.contains(point, ring: $0) }
    }
}

/// A planned FIR boundary crossing: the FIR entered and the elapsed time from
/// take-off, as filed in item 18 `EET/`.
public struct FPLFIRCrossing: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(firIdentifier)@\(FPLText.roundedInt(elapsedSeconds))" }
    /// The FIR entered.
    public var firIdentifier: String
    /// The last known FIR before the crossing (nil when the route started
    /// outside every known FIR). Stretches outside all known FIRs — gaps in the
    /// data or unmapped regions — do not end the previous FIR, so slivers between
    /// imprecise adjacent polygons cannot create spurious re-entries.
    public var previousFIRIdentifier: String?
    /// Seconds after take-off.
    public var elapsedSeconds: TimeInterval
    public var coordinate: Coordinate
    public var distanceFromDepartureNM: Double
    /// Index of the route leg on which the boundary is crossed.
    public var legIndex: Int

    public init(firIdentifier: String, previousFIRIdentifier: String? = nil, elapsedSeconds: TimeInterval,
                coordinate: Coordinate, distanceFromDepartureNM: Double, legIndex: Int) {
        self.firIdentifier = firIdentifier
        self.previousFIRIdentifier = previousFIRIdentifier
        self.elapsedSeconds = elapsedSeconds
        self.coordinate = coordinate
        self.distanceFromDepartureNM = distanceFromDepartureNM
        self.legIndex = legIndex
    }

    /// Elapsed time rounded to the nearest minute.
    public var elapsed: FPLDuration { FPLDuration(seconds: elapsedSeconds) }

    public var estimate: FPLEstimatedElapsedTime {
        FPLEstimatedElapsedTime(location: firIdentifier, elapsed: elapsed)
    }

    /// `EHAA0035`.
    public var text: String { estimate.text }
}

/// Computes FIR boundary crossings along a route for item 18 `EET/`.
///
/// Times are interpolated linearly between waypoint times (constant ground
/// speed per leg). The geometry is planar per leg (see `PolygonMath`), which is
/// well within a minute of time for VFR legs. Vertical limits are ignored.
public struct FPLFIRBoundaryCalculator: Sendable {
    public var boundaries: [FPLFIRBoundary]
    /// FIR excursions shorter than this (e.g. clipping a corner) are ignored. 0 keeps all.
    public var minimumDwellSeconds: TimeInterval

    public init(boundaries: [FPLFIRBoundary], minimumDwellSeconds: TimeInterval = 0) {
        self.boundaries = boundaries
        self.minimumDwellSeconds = minimumDwellSeconds
    }

    /// Uses every `.fir` airspace with a derivable identifier.
    public init(airspaces: [Airspace], minimumDwellSeconds: TimeInterval = 0) {
        self.init(boundaries: FPLFIRBoundary.boundaries(from: airspaces), minimumDwellSeconds: minimumDwellSeconds)
    }

    /// The FIR containing `point`. When FIRs overlap, `preferring` wins if it
    /// contains the point, otherwise the first boundary in the list.
    public func fir(at point: Coordinate, preferring: String? = nil) -> String? {
        let candidates = boundaries.filter { $0.contains(point) }
        if let p = preferring, candidates.contains(where: { $0.identifier == p }) { return p }
        return candidates.first?.identifier
    }

    /// FIR crossings using the elapsed time at each waypoint (seconds from
    /// take-off; one value per route waypoint, the first normally 0). Returns
    /// an empty list when the counts differ or the route has no legs.
    public func crossings(route: Route, elapsedSecondsAtWaypoints: [TimeInterval]) -> [FPLFIRCrossing] {
        let wps = route.waypoints
        guard wps.count >= 2, elapsedSecondsAtWaypoints.count == wps.count, !boundaries.isEmpty else { return [] }
        // Sanitise times: finite and non-decreasing.
        var times: [Double] = []
        for t in elapsedSecondsAtWaypoints {
            let v = t.isFinite ? max(0, t) : (times.last ?? 0)
            times.append(max(v, times.last ?? 0))
        }
        struct Interval { var fir: String?; var start: Double; var distance: Double; var coordinate: Coordinate; var leg: Int }
        let start = wps[0].coordinate
        var intervals = [Interval(fir: fir(at: start), start: times[0], distance: 0, coordinate: start, leg: 0)]
        var current = intervals[0].fir
        var cumulative = 0.0
        for k in 0..<(wps.count - 1) {
            let a = wps[k].coordinate, b = wps[k + 1].coordinate
            let length = Geodesy.distanceNM(a, b)
            defer { cumulative += length.isFinite ? length : 0 }
            guard length.isFinite, length > 1e-9 else { continue }
            var fractions: [Double] = [0, 1]
            for boundary in boundaries {
                for ring in boundary.polygons { fractions += PolygonMath.boundaryCrossings(ring: ring, from: a, to: b) }
            }
            let cuts = Array(Set(fractions.map { max(0, min(1, $0)) })).sorted()
            for (f0, f1) in zip(cuts, cuts.dropFirst()) where f1 - f0 > 1e-9 {
                let mid = Geodesy.interpolate(a, b, fraction: (f0 + f1) / 2)
                guard let here = fir(at: mid, preferring: current), here != current else { continue }
                let t = times[k] + f0 * (times[k + 1] - times[k])
                let entry = Interval(fir: here, start: t, distance: cumulative + f0 * length,
                                     coordinate: Geodesy.interpolate(a, b, fraction: f0), leg: k)
                if let last = intervals.last, abs(last.start - t) < 1e-6, last.distance >= entry.distance - 1e-9 {
                    intervals[intervals.count - 1].fir = here
                } else {
                    intervals.append(entry)
                }
                current = here
            }
        }
        // Drop short excursions, then merge consecutive intervals in the same FIR.
        if minimumDwellSeconds > 0, intervals.count > 1 {
            let end = times.last ?? 0
            var kept: [Interval] = [intervals[0]]
            for (i, iv) in intervals.enumerated().dropFirst() {
                let next = i + 1 < intervals.count ? intervals[i + 1].start : end
                if next - iv.start >= minimumDwellSeconds { kept.append(iv) }
            }
            intervals = kept
        }
        var merged: [Interval] = []
        for iv in intervals {
            if let last = merged.last, last.fir == iv.fir { continue }
            merged.append(iv)
        }
        guard merged.count > 1 else { return [] }
        var out: [FPLFIRCrossing] = []
        for i in 1..<merged.count {
            guard let id = merged[i].fir else { continue }
            out.append(FPLFIRCrossing(firIdentifier: id, previousFIRIdentifier: merged[i - 1].fir,
                                      elapsedSeconds: merged[i].start - times[0], coordinate: merged[i].coordinate,
                                      distanceFromDepartureNM: merged[i].distance, legIndex: merged[i].leg))
        }
        return out
    }

    /// FIR crossings when only the total EET is known: time is distributed in
    /// proportion to distance (constant ground speed).
    public func crossings(route: Route, totalEETSeconds: TimeInterval) -> [FPLFIRCrossing] {
        guard totalEETSeconds.isFinite, totalEETSeconds > 0 else { return [] }
        return crossings(route: route, elapsedSecondsAtWaypoints: Self.proportionalTimes(route: route, totalSeconds: totalEETSeconds))
    }

    /// FIR crossings at a constant ground speed. Returns an empty list for a
    /// zero or negative speed.
    public func crossings(route: Route, groundSpeedKt: Double) -> [FPLFIRCrossing] {
        guard groundSpeedKt.isFinite, groundSpeedKt > 0 else { return [] }
        let total = route.totalDistanceNM / groundSpeedKt * 3600
        return crossings(route: route, totalEETSeconds: total)
    }

    /// `EHAA0035 LFFF0050` for item 18 `EET/`.
    public static func item18Text(for crossings: [FPLFIRCrossing]) -> String {
        crossings.map(\.text).joined(separator: " ")
    }

    /// Elapsed time at each waypoint when `totalSeconds` is spread over the
    /// route in proportion to distance.
    static func proportionalTimes(route: Route, totalSeconds: Double) -> [Double] {
        let legs = route.legs
        let total = legs.reduce(0) { $0 + ($1.distanceNM.isFinite ? $1.distanceNM : 0) }
        guard !route.waypoints.isEmpty else { return [] }
        var out = [0.0]
        var run = 0.0
        for leg in legs {
            run += leg.distanceNM.isFinite ? leg.distanceNM : 0
            out.append(total > 0 ? totalSeconds * run / total : 0)
        }
        return out
    }
}
