import Foundation
import SkyCore

/// An area NOTAM drawn on the map, with its activity at the selected time
/// (drives the colour: active / possibly active / inactive / not yet active).
public struct NotamMapOverlay: Identifiable, Hashable, Sendable {
    public var id: String { notam.id }
    public var notam: Notam
    /// The tessellated area as a SkyCore airspace (type `.notam`).
    public var airspace: Airspace
    /// Activity at the time the overlay was built for.
    public var activity: NotamActivity

    public init(notam: Notam, airspace: Airspace, activity: NotamActivity) {
        self.notam = notam
        self.airspace = airspace
        self.activity = activity
    }

    /// Short map caption: "PJE / paragliding · GND – FL095".
    public var caption: String {
        let label = notam.decodedQCode?.shortSubject ?? notam.title
        return notam.verticalLimitsText.isEmpty ? label : "\(label) · \(notam.verticalLimitsText)"
    }
}

/// Converts area NOTAMs into SkyCore `Airspace` values (type `.notam`) for the map
/// and the airspace alerts, and obstacle NOTAMs into SkyCore `Obstacle` values.
public enum NotamAirspaceConverter {
    /// Airspaces for every area NOTAM in `notams` that is still current (replaced,
    /// cancelled and duplicate NOTAMs removed). When `start`/`end` are given, only
    /// NOTAMs that may be in force during that window are converted.
    public static func airspaces(from notams: [Notam], start: Date? = nil, end: Date? = nil,
                                 circleSegments: Int = 72) -> [Airspace] {
        NotamBriefing.currentNotams(notams).compactMap { n in
            if let s = start, let e = end, !n.overlaps(start: s, end: e) { return nil }
            return n.airspace(circleSegments: circleSegments)
        }
    }

    /// Map overlays for the current area NOTAMs with their activity at `date`.
    /// Expired NOTAMs are left out unless `includeExpired` is true.
    public static func mapOverlays(from notams: [Notam], at date: Date, includeExpired: Bool = false,
                                   circleSegments: Int = 72) -> [NotamMapOverlay] {
        NotamBriefing.currentNotams(notams).compactMap { n in
            let activity = n.activity(at: date)
            if activity == .expired && !includeExpired { return nil }
            guard let a = n.airspace(circleSegments: circleSegments) else { return nil }
            return NotamMapOverlay(notam: n, airspace: a, activity: activity)
        }
    }

    /// Obstacles announced by NOTAM (cranes, masts, …) that are still current.
    /// - Parameter elevationProvider: terrain used to turn heights above ground into
    ///   elevations (see `Notam.obstacles(elevationProvider:)`).
    public static func obstacles(from notams: [Notam], start: Date? = nil, end: Date? = nil,
                                 elevationProvider: (any ElevationProvider)? = nil) -> [Obstacle] {
        NotamBriefing.currentNotams(notams).flatMap { n -> [Obstacle] in
            if let s = start, let e = end, !n.overlaps(start: s, end: e) { return [] }
            return n.obstacles(elevationProvider: elevationProvider)
        }
    }

    /// VHF frequencies (118.000–136.990 MHz) written in a text, e.g. "CTC SCHAFFEN RADIO 122.105".
    public static func frequencies(in text: String) -> [Frequency] {
        var out: [Frequency] = []
        for t in NotamTextDecoder.tokenize(text.uppercased()) where t.isWord {
            let s = t.text.hasSuffix("MHZ") ? String(t.text.dropLast(3)) : t.text
            guard s.contains("."), let v = NotamTextUtil.double(s), (118.0...136.99).contains(v),
                  let decimals = s.split(separator: ".").last, (1...3).contains(decimals.count) else { continue }
            if !out.contains(where: { abs($0.mhz - v) < 0.0005 }) { out.append(Frequency(mhz: v, type: .other)) }
        }
        return out
    }
}

extension NotamAirspaceConverter {
    /// Q-code conditions saying the restriction no longer applies (deactivated,
    /// cancelled, completely withdrawn, completed, operation cancelled, resumed
    /// normal operation). Such NOTAMs are briefed but never drawn as active areas.
    public static let releasingConditionCodes: Set<String> = ["CD", "CN", "AW", "CC", "HQ", "AK"]

    /// Q-code subjects that are lines or points, not volumes (ATS/RNAV routes,
    /// reporting/significant points, minimum altitudes and usable levels). Their
    /// Q-line circle is only an area of influence, so it is not turned into an airspace;
    /// a polygon or circle written in item E still is.
    public static let nonAreaSubjectCodes: Set<String> = ["AR", "AN", "AP", "AX", "AA", "AL"]
}

extension Notam {
    /// An area NOTAM: airspace or navigation-warning subject with usable geometry
    /// that establishes (rather than releases) a restriction. See
    /// `NotamAirspaceConverter.releasingConditionCodes` and `.nonAreaSubjectCodes`.
    public var isAreaNotam: Bool {
        guard kind != .cancel, category == .airspaceWarnings else { return false }
        if let c = qLine?.conditionCode, NotamAirspaceConverter.releasingConditionCodes.contains(c) { return false }
        if !textAreas.isEmpty { return true }
        guard qLineArea != nil else { return false }
        if let s = qLine?.subjectCode, NotamAirspaceConverter.nonAreaSubjectCodes.contains(s) { return false }
        return true
    }

    /// The NOTAM as a temporary airspace (`type == .notam`, id = `Notam.id`), or nil
    /// when it is not an area NOTAM. Circles are tessellated into polygons; the
    /// activation carries the validity and the item D schedule.
    public func airspace(circleSegments: Int = 72) -> Airspace? {
        guard isAreaNotam else { return nil }
        let polygons = areas.map { $0.ring(segments: circleSegments) }.filter { $0.count >= 4 }
        guard !polygons.isEmpty else { return nil }
        let label = decodedQCode?.shortSubject ?? title
        let band = verticalBand ?? VerticalBand(lower: .ground, upper: .unlimited)
        var remarks = readableText
        if verticalBand == nil { remarks += "\nVertical limits not published — assumed GND–UNL." }
        return Airspace(id: id, name: "\(label) \(identifierText)", type: .notam, airspaceClass: .unclassified,
                        lower: band.lower, upper: band.upper, polygons: polygons,
                        frequencies: NotamAirspaceConverter.frequencies(in: text),
                        activation: AirspaceActivation(kind: .notam, schedule: fullValidityText),
                        country: NotamTextUtil.countryCode(forLocation: qLine?.fir ?? locations.first),
                        remarks: remarks, source: "NOTAM \(id)")
    }

    /// Obstacles described by an obstacle NOTAM (best effort), without terrain data.
    /// Same as `obstacles(elevationProvider: nil)`.
    public var obstacles: [Obstacle] { obstacles(elevationProvider: nil) }

    /// Obstacles described by an obstacle NOTAM (best effort): one per coordinate in
    /// item E, else at the Q-line centre.
    ///
    /// Heights are read from phrases such as "HGT 150FT AGL", "ELEV 330FT AMSL",
    /// "45M AGL". When several obstacles share one NOTAM, every obstacle gets the
    /// **highest** height and elevation written in the text (conservative — the text
    /// does not reliably say which value belongs to which position).
    ///
    /// When only the height above ground is given, the top (AMSL) is the terrain
    /// elevation from `elevationProvider` plus the height; without terrain data it is
    /// the Q-line upper limit when that is at least the height and at most 3000 ft
    /// above it (by the EUROCONTROL OPADD convention the obstacle top rounded up to
    /// the next 100 ft — unverified, check the text), else the height itself (ground
    /// assumed at sea level, which under-states the top: check the text). When
    /// only the elevation is given, the height is derived from the terrain if known,
    /// else reported as 0.
    public func obstacles(elevationProvider: (any ElevationProvider)?) -> [Obstacle] {
        guard kind != .cancel, category == .obstacles else { return [] }
        var points = NotamGeometryParser.coordinates(in: text)
        if points.isEmpty, let c = qLine?.center { points = [c] }
        guard !points.isEmpty else { return [] }
        let words = NotamTextDecoder.tokenize(text.uppercased()).filter(\.isWord).map(\.text)
        let (heightAGL, elevation) = Self.obstacleHeights(words)
        guard heightAGL != nil || elevation != nil else { return [] }
        let qLineTop: Double? = qLine?.upperFL.flatMap { (1..<999).contains($0) ? Double($0 * 100) : nil }
        let type = Self.obstacleType(words)
        let lighted = Self.isLighted(words)
        return points.enumerated().map { k, p in
            let ground = elevationProvider?.elevationFt(at: p)
            var top = elevation
            var height = heightAGL
            if top == nil, let h = height {
                if let g = ground {
                    top = g + h
                } else if let q = qLineTop, q >= h, q - h <= Self.maxQLineTerrainAllowanceFt {
                    top = q
                } else {
                    top = h
                }
            }
            if height == nil, let e = top, let g = ground { height = max(0, e - g) }
            return Obstacle(id: points.count == 1 ? id : "\(id)#\(k + 1)", type: type, coordinate: p,
                            elevationFt: top ?? 0, heightAGLFt: height ?? 0, lighted: lighted,
                            name: "\(title) (\(identifierText))", source: "NOTAM \(id)")
        }
    }

    /// A Q-line upper limit more than this above the obstacle height is taken as a
    /// generic value rather than the obstacle top, and ignored.
    static let maxQLineTerrainAllowanceFt = 3000.0

    /// Highest height above ground and highest elevation (both ft) written in the words.
    static func obstacleHeights(_ w: [String]) -> (agl: Double?, amsl: Double?) {
        var agl: Double?, amsl: Double?
        var k = 0
        while k < w.count {
            var valueFt: Double?
            var consumed = 1
            if let (num, unit) = NotamTextDecoder.splitNumberUnit(w[k]), let v = NotamTextUtil.altitudeNumber(num), unit == "FT" || unit == "M" {
                valueFt = unit == "M" ? UnitConversion.metersToFeet(v) : v
            } else if let v = NotamTextUtil.altitudeNumber(w[k]), k + 1 < w.count, w[k + 1] == "FT" || w[k + 1] == "M" {
                valueFt = w[k + 1] == "M" ? UnitConversion.metersToFeet(v) : v
                consumed = 2
            }
            if let v = valueFt?.rounded() {
                let next = w[notamSafe: k + consumed] ?? ""
                let prev = w[notamSafe: k - 1] ?? ""
                // An explicit reference after the value wins over the word before it.
                if next == "AMSL" || next == "MSL" {
                    amsl = max(amsl ?? v, v)
                } else if next == "AGL" || prev == "HGT" || prev == "HEIGHT" {
                    agl = max(agl ?? v, v)
                } else if prev == "ELEV" || prev == "ELEVATION" {
                    amsl = max(amsl ?? v, v)
                }
            }
            k += consumed
        }
        return (agl, amsl)
    }

    static func obstacleType(_ w: [String]) -> ObstacleType {
        let s = Set(w)
        if s.contains("CRANE") || s.contains("CRANES") { return .crane }
        if s.contains("TURBINE") || s.contains("TURBINES") || s.contains("WINDMILL") { return .windTurbine }
        if s.contains("MAST") || s.contains("MASTS") { return .mast }
        if s.contains("ANTENNA") || s.contains("ANTENNAS") { return .antenna }
        if s.contains("CHIMNEY") { return .chimney }
        if s.contains("BUILDING") || s.contains("BLDG") { return .building }
        if s.contains("TOWER") { return .tower }
        if s.contains("POWERLINE") || s.contains("CABLE") || s.contains("CABLES") { return .powerline }
        return .other
    }

    static func isLighted(_ w: [String]) -> Bool {
        for (k, t) in w.enumerated() where ["LGTD", "LIGHTED", "LIT"].contains(t) {
            let prev = w[notamSafe: k - 1] ?? ""
            if prev != "NOT" && prev != "UN" { return true }
        }
        return false
    }
}
