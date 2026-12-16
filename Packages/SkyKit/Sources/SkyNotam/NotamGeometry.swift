import Foundation
import SkyCore

/// A horizontal area affected by a NOTAM: the Q-line circle or a circle/polygon
/// described in item E.
public struct NotamArea: Codable, Hashable, Sendable {
    /// Circle (centre and radius in NM) or closed polygon.
    public enum Shape: Codable, Hashable, Sendable {
        case circle(center: Coordinate, radiusNM: Double)
        /// Closed ring (first == last).
        case polygon([Coordinate])
    }

    /// Where the geometry was read from.
    public enum Origin: String, Codable, Sendable {
        /// Q-line centre and radius (minute precision, radius rounded up to whole NM).
        case qLine
        /// Coordinates in item E (more precise).
        case text
    }

    public var shape: Shape
    public var origin: Origin

    public init(shape: Shape, origin: Origin) {
        self.shape = shape
        self.origin = origin
    }

    /// The area as a closed ring, first point repeated at the end (circles
    /// tessellated with `segments` points; open polygons are closed).
    public func ring(segments: Int = 72) -> [Coordinate] {
        switch shape {
        case .circle(let c, let r): return Geodesy.circle(center: c, radiusNM: max(0.05, r), segments: segments)
        case .polygon(let p):
            if p.count >= 3, let f = p.first, let l = p.last, f != l { return p + [f] }
            return p
        }
    }

    /// Circle centre or polygon centroid.
    public var center: Coordinate {
        switch shape {
        case .circle(let c, _): return c
        case .polygon(let p): return PolygonMath.centroid(ring: p) ?? p.first ?? Coordinate(0, 0)
        }
    }

    /// Bounding box of the area (for map culling and spatial queries).
    public var boundingBox: BoundingBox {
        switch shape {
        case .circle(let c, let r): return BoundingBox(center: c, radiusNM: r)
        case .polygon(let p): return BoundingBox(containing: p) ?? BoundingBox(center: center, radiusNM: 0)
        }
    }

    /// Horizontal containment.
    public func contains(_ point: Coordinate) -> Bool {
        switch shape {
        case .circle(let c, let r): return Geodesy.distanceNM(c, point) <= r
        case .polygon(let p): return PolygonMath.contains(point, ring: p)
        }
    }

    /// Distance from `point` to the area in NM (0 inside).
    public func distanceNM(from point: Coordinate) -> Double {
        switch shape {
        case .circle(let c, let r): return max(0, Geodesy.distanceNM(c, point) - r)
        case .polygon(let p): return PolygonMath.contains(point, ring: p) ? 0 : PolygonMath.distanceToBoundaryNM(point, ring: p)
        }
    }

    /// Shortest distance between the segment `a`–`b` and the area (0 when it touches or crosses it).
    public func distanceNM(toSegmentFrom a: Coordinate, to b: Coordinate) -> Double {
        switch shape {
        case .circle(let c, let r):
            return max(0, Geodesy.distanceToSegmentNM(c, a, b) - r)
        case .polygon(let p):
            guard p.count >= 3 else { return p.map { Geodesy.distanceToSegmentNM($0, a, b) }.min() ?? .infinity }
            if PolygonMath.contains(a, ring: p) || PolygonMath.contains(b, ring: p) { return 0 }
            if !PolygonMath.boundaryCrossings(ring: p, from: a, to: b).isEmpty { return 0 }
            var best = min(PolygonMath.distanceToBoundaryNM(a, ring: p), PolygonMath.distanceToBoundaryNM(b, ring: p))
            for v in p { best = min(best, Geodesy.distanceToSegmentNM(v, a, b)) }
            return best
        }
    }

    /// Shortest distance between a polyline and the area.
    public func distanceNM(toPath path: [Coordinate]) -> Double {
        guard let first = path.first else { return .infinity }
        guard path.count >= 2 else { return distanceNM(from: first) }
        var best = Double.infinity
        for (a, b) in zip(path, path.dropFirst()) {
            best = min(best, distanceNM(toSegmentFrom: a, to: b))
            if best == 0 { break }
        }
        return best
    }

    /// "Circle 2.0 NM around 50°59'00"N 005°08'00"E" / "Polygon (5 points)".
    public var displayText: String {
        switch shape {
        case .circle(let c, let r):
            return String(format: "Circle %.1f NM around ", r) + CoordinateFormat.format(c)
        case .polygon(let p):
            return "Polygon (\(max(0, p.count - 1)) points)"
        }
    }
}

/// Extracts coordinates, polygons and circles from NOTAM item E text.
///
/// Recognised: compact DM/DMS coordinates with the hemisphere after the digits
/// (`5054N00429E`, `505432N0043012E`, `505432.5N 0043012.0E`) or before them
/// (`N505432 E0043012`); polygons as 3+ coordinates separated by `-`, `,`,
/// spaces, `TO` or `THEN` (closed automatically); arcs written as
/// "… THEN CLOCKWISE ALONG ARC … CENTRED ON <c> TO <p> …"; circles such as
/// `PSN 505432N0043012E RADIUS 2NM`, `RADIUS 1KM`, `CIRCLE RADIUS 0.5NM CENTRED ON …`,
/// `WI 2NM RADIUS OF …` and `WI 500M OF …`.
public enum NotamGeometryParser {
    /// A coordinate found in the text with its character range.
    struct Match { var coordinate: Coordinate; var start: Int; var end: Int }

    /// Every coordinate written in `text`, in order.
    public static func coordinates(in text: String) -> [Coordinate] { matches(in: text).map(\.coordinate) }

    /// Circles and polygons described in `text`.
    public static func areas(in text: String) -> [NotamArea] {
        let u = Array(text.uppercased())
        let ms = matches(in: u)
        guard !ms.isEmpty else { return [] }
        // gaps[k] = text before match k; gaps[ms.count] = text after the last match.
        var gaps: [String] = []
        var cursor = 0
        for m in ms {
            gaps.append(String(u[cursor..<max(cursor, m.start)]))
            cursor = m.end
        }
        gaps.append(String(u[min(cursor, u.count)..<u.count]))

        var areas: [NotamArea] = []
        var k = 0
        while k < ms.count {
            var ring: [Coordinate] = [ms[k].coordinate]
            var j = k
            while j + 1 < ms.count {
                let gap = gaps[j + 1]
                if isContinuation(gap) {
                    ring.append(ms[j + 1].coordinate)
                    j += 1
                } else if let clockwise = arcDirection(gap), j + 2 < ms.count, isContinuation(gaps[j + 2]) {
                    let centre = ms[j + 1].coordinate, end = ms[j + 2].coordinate
                    let start = ring.last ?? ms[j].coordinate
                    let r = Geodesy.distanceNM(centre, start)
                    if r > 0.01 {
                        let arc = Geodesy.arc(center: centre, radiusNM: r, startBearing: Geodesy.initialBearing(centre, start),
                                              endBearing: Geodesy.initialBearing(centre, end), clockwise: clockwise)
                        ring.append(contentsOf: arc.dropFirst().dropLast())
                    }
                    ring.append(end)
                    j += 2
                } else {
                    break
                }
            }
            if let poly = closedPolygon(ring) {
                areas.append(NotamArea(shape: .polygon(poly), origin: .text))
            } else if j == k, let r = circleRadius(before: gaps[k], after: gaps[k + 1]), r > 0 {
                areas.append(NotamArea(shape: .circle(center: ms[k].coordinate, radiusNM: r), origin: .text))
            }
            k = j + 1
        }
        return areas
    }

    // MARK: - Coordinates

    static func matches(in text: String) -> [Match] { matches(in: Array(text.uppercased())) }

    static func matches(in u: [Character]) -> [Match] {
        var out: [Match] = []
        var i = 0
        while i < u.count {
            if let m = suffixHemisphere(u, i) ?? prefixHemisphere(u, i) {
                out.append(m)
                i = m.end
            } else {
                i += 1
            }
        }
        return out
    }

    /// Reads digits with an optional decimal part; returns (text, integer digit count, end).
    private static func number(_ u: [Character], _ i: Int) -> (String, Int, Int)? {
        var j = i
        while j < u.count, u[j].isNotamDigit { j += 1 }
        let intCount = j - i
        guard intCount > 0 else { return nil }
        if j + 1 < u.count, u[j] == ".", u[j + 1].isNotamDigit {
            j += 1
            while j < u.count, u[j].isNotamDigit { j += 1 }
        }
        return (String(u[i..<j]), intCount, j)
    }

    private static func skipSpace(_ u: [Character], _ i: Int) -> Int { i < u.count && u[i] == " " ? i + 1 : i }

    private static func boundaryBefore(_ u: [Character], _ i: Int) -> Bool {
        i == 0 || !(u[i - 1].isNotamAlphanumeric || u[i - 1] == ".")
    }

    private static func boundaryAfter(_ u: [Character], _ j: Int) -> Bool {
        j >= u.count || !u[j].isNotamAlphanumeric
    }

    /// `505432N0043012E`, `5054N 00429E`.
    private static func suffixHemisphere(_ u: [Character], _ i: Int) -> Match? {
        guard u[i].isNotamDigit, boundaryBefore(u, i), let (lat, latInt, e1) = number(u, i), [4, 6].contains(latInt) else { return nil }
        var j = skipSpace(u, e1)
        guard j < u.count, u[j] == "N" || u[j] == "S" else { return nil }
        let ns = u[j]
        j = skipSpace(u, j + 1)
        guard j < u.count, let (lon, lonInt, e2) = number(u, j), [5, 7].contains(lonInt) else { return nil }
        j = skipSpace(u, e2)
        guard j < u.count, u[j] == "E" || u[j] == "W", boundaryAfter(u, j + 1) else { return nil }
        guard let c = CoordinateFormat.parse("\(lat)\(ns)\(lon)\(u[j])") else { return nil }
        return Match(coordinate: c, start: i, end: j + 1)
    }

    /// `N505432 E0043012`.
    private static func prefixHemisphere(_ u: [Character], _ i: Int) -> Match? {
        guard u[i] == "N" || u[i] == "S", boundaryBefore(u, i) else { return nil }
        var j = skipSpace(u, i + 1)
        guard j < u.count, let (lat, latInt, e1) = number(u, j), [4, 6].contains(latInt) else { return nil }
        j = skipSpace(u, e1)
        guard j < u.count, u[j] == "E" || u[j] == "W" else { return nil }
        let ew = u[j]
        j = skipSpace(u, j + 1)
        guard j < u.count, let (lon, lonInt, e2) = number(u, j), [5, 7].contains(lonInt), boundaryAfter(u, e2) else { return nil }
        guard let c = CoordinateFormat.parse("\(lat)\(u[i])\(lon)\(ew)") else { return nil }
        return Match(coordinate: c, start: i, end: e2)
    }

    // MARK: - Shapes

    static func words(_ gap: String) -> [String] {
        gap.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "," || $0 == ";" || $0 == "/" || $0 == "(" || $0 == ")" || $0 == ":" })
            .map(String.init)
    }

    /// A gap that only separates two vertices of the same polygon.
    static func isContinuation(_ gap: String) -> Bool {
        if gap.contains(".") { return false }
        return words(gap).allSatisfy { ["TO", "THEN", "AND"].contains($0) }
    }

    /// Clockwise flag when the gap introduces an arc whose centre is the next coordinate.
    static func arcDirection(_ gap: String) -> Bool? {
        let s = gap.replacingOccurrences(of: "-", with: "")
        guard s.contains("ARC") else { return nil }
        let w = words(gap)
        guard let last = w.last, ["ON", "CENTRE", "CENTER", "CENTRED", "CENTERED", "OF", "AT"].contains(last) else { return nil }
        if s.contains("ANTICLOCKWISE") || s.contains("COUNTERCLOCKWISE") || s.contains("COUNTER CLOCKWISE") || s.contains("ANTI CLOCKWISE") {
            return false
        }
        return true
    }

    static func closedPolygon(_ points: [Coordinate]) -> [Coordinate]? {
        var ring: [Coordinate] = []
        for p in points where ring.last.map({ Geodesy.distanceNM($0, p) > 1e-6 }) ?? true { ring.append(p) }
        var distinct: [Coordinate] = []
        for p in ring where !distinct.contains(where: { Geodesy.distanceNM($0, p) < 1e-6 }) { distinct.append(p) }
        guard distinct.count >= 3 else { return nil }
        if let f = ring.first, let l = ring.last, Geodesy.distanceNM(f, l) > 1e-6 { ring.append(f) }
        return ring
    }

    /// Radius (NM) of a circle around a single coordinate, read from the text around it.
    static func circleRadius(before: String, after: String) -> Double? {
        // Only the current sentence counts: "PSN <c1> RADIUS 2NM. PSN <c2>" must not give <c2> a radius.
        let after = sentenceHead(after), before = sentenceTail(before)
        // After: "PSN <c> RADIUS 2NM", "<c> (RADIUS 1KM)", "<c> 2NM RADIUS".
        let a = Array(NotamTextDecoder.tokenize(after).filter(\.isWord).map(\.text).prefix(5))
        if a.contains(where: { $0 == "RADIUS" || $0 == "RAD" }), let r = firstDistance(a) { return r }
        // Before: "… RADIUS 0.5NM CENTRED ON <c>", "WI 2NM RADIUS OF <c>", "WI 500M OF <c>".
        let b = Array(NotamTextDecoder.tokenize(before).filter(\.isWord).map(\.text).suffix(10))
        guard let last = b.last, ["ON", "OF", "AROUND", "CENTRE", "CENTER", "CENTRED", "CENTERED", "AT", "PSN"].contains(last) else { return nil }
        let keywords: Set<String> = ["RADIUS", "RAD", "WI", "WITHIN", "CIRCLE"]
        guard b.contains(where: keywords.contains) else { return nil }
        return lastDistance(b)
    }

    /// Text up to the first sentence break (". " or ".\n" or end).
    static func sentenceHead(_ text: String) -> String {
        let u = Array(text)
        for k in 0..<u.count where u[k] == "." && (k + 1 == u.count || u[k + 1].isWhitespace) {
            return String(u[0..<k])
        }
        return text
    }

    /// Text after the last sentence break or colon.
    static func sentenceTail(_ text: String) -> String {
        let u = Array(text)
        var k = u.count - 1
        while k >= 0 {
            if u[k] == ":" || (u[k] == "." && (k + 1 == u.count || u[k + 1].isWhitespace)) { return String(u[(k + 1)...]) }
            k -= 1
        }
        return text
    }

    /// Words after a number that make it a height, not a horizontal distance ("500M AMSL").
    static let heightQualifiers: Set<String> = ["AMSL", "AGL", "MSL", "SFC", "GND", "QNH", "ALT", "HGT", "ELEV", "HIGH"]

    /// Distance tokens: "2NM", "0.5NM", "1KM", "500M", or "2" followed by "NM".
    /// Heights such as "500M AMSL" are skipped.
    static func distances(_ words: [String]) -> [Double] {
        var out: [Double] = []
        var k = 0
        while k < words.count {
            let w = words[k]
            if let (num, unit) = NotamTextDecoder.splitNumberUnit(w), let v = NotamTextUtil.double(num), let nm = toNM(v, unit) {
                if !heightQualifiers.contains(words[notamSafe: k + 1] ?? "") { out.append(nm) }
            } else if let v = NotamTextUtil.double(w), k + 1 < words.count, let nm = toNM(v, words[k + 1]) {
                if !heightQualifiers.contains(words[notamSafe: k + 2] ?? "") { out.append(nm) }
                k += 1
            }
            k += 1
        }
        return out
    }

    static func firstDistance(_ words: [String]) -> Double? { distances(words).first }
    static func lastDistance(_ words: [String]) -> Double? { distances(words).last }

    static func toNM(_ v: Double, _ unit: String) -> Double? {
        switch unit {
        case "NM": return v
        case "KM": return UnitConversion.kmToNM(v)
        case "M": return v / UnitConversion.metersPerNM
        default: return nil
        }
    }
}

/// Parses NOTAM vertical limits (items F and G).
public enum NotamVerticalLimitParser {
    /// "GND", "SFC", "1500FT AMSL", "2000FT AGL", "FL095", "FL 65", "UNL", "500M AMSL",
    /// "3000 FT MSL", "ALT 2500FT", "1500" (feet AMSL assumed). Returns nil when not recognised.
    public static func parse(_ text: String) -> VerticalLimit? {
        var s = NotamTextUtil.collapseSpaces(text.uppercased())
        while let last = s.last, last == ")" || last == "." { s.removeLast() }
        let compact = s.filter { !$0.isWhitespace }
        guard !compact.isEmpty else { return nil }
        if ["UNL", "UNLTD", "UNLIMITED"].contains(compact) { return .unlimited }
        if ["GND", "SFC", "SURFACE", "GROUND", "GL"].contains(compact) || compact.hasPrefix("GND") || compact.hasPrefix("SFC") {
            return .ground
        }
        if compact.hasPrefix("FL") {
            let digits = compact.dropFirst(2).prefix { $0.isNotamDigit }
            guard !digits.isEmpty, digits.count <= 3, let v = Double(String(digits)) else { return nil }
            return .flightLevel(v)
        }
        var body = Substring(compact)
        for p in ["ALT", "HGT"] where body.hasPrefix(p) { body = body.dropFirst(p.count) }
        let numText = body.prefix { $0.isNotamDigit || $0 == "." || $0 == "," }
        // "2,500FT" is 2500 ft (thousands separator), not 2.5 ft.
        guard !numText.isEmpty, let value = NotamTextUtil.altitudeNumber(String(numText)) else { return nil }
        var rest = String(body.dropFirst(numText.count))
        var feet = value
        if rest.hasPrefix("FT") {
            rest.removeFirst(2)
        } else if rest.hasPrefix("M"), !rest.hasPrefix("MSL") {
            rest.removeFirst(1)
            feet = UnitConversion.metersToFeet(value)
        }
        rest = rest.filter(\.isNotamAlphanumeric)
        if ["AGL", "AGND", "GND", "SFC"].contains(where: { rest.hasPrefix($0) }) {
            return feet == 0 ? .ground : .feetAGL(feet.rounded())
        }
        guard rest.isEmpty || ["AMSL", "MSL", "ALT", "QNH"].contains(where: { rest.hasPrefix($0) }) else { return nil }
        return .feetMSL(feet.rounded())
    }
}

extension Notam {
    /// Lower limit: item F, else the Q-line lower flight level.
    public var lowerLimit: VerticalLimit? {
        lowerLimitText.flatMap(NotamVerticalLimitParser.parse) ?? qLine?.lowerFL.map(NotamQLine.limit(forFL:))
    }

    /// Upper limit: item G, else the Q-line upper flight level (999 → UNL).
    public var upperLimit: VerticalLimit? {
        upperLimitText.flatMap(NotamVerticalLimitParser.parse) ?? qLine?.upperFL.map(NotamQLine.limit(forFL:))
    }

    /// Vertical extent, or nil when neither F/G nor Q-line limits are known.
    public var verticalBand: VerticalBand? {
        let lo = lowerLimit, hi = upperLimit
        guard lo != nil || hi != nil else { return nil }
        return VerticalBand(lower: lo ?? .ground, upper: hi ?? .unlimited)
    }

    /// "GND – FL095", or "" when unknown.
    public var verticalLimitsText: String {
        guard let b = verticalBand else { return "" }
        return "\(b.lower) – \(b.upper)"
    }

    /// Areas described in item E.
    public var textAreas: [NotamArea] { NotamGeometryParser.areas(in: text) }

    /// The Q-line circle, nil when the Q-line has no centre or a FIR-wide radius (999).
    public var qLineArea: NotamArea? {
        guard let q = qLine, let c = q.center, !q.isFIRWide else { return nil }
        return NotamArea(shape: .circle(center: c, radiusNM: q.radiusNM ?? 1), origin: .qLine)
    }

    /// Best geometry: item E areas when present, else the Q-line circle.
    public var areas: [NotamArea] {
        let t = textAreas
        if !t.isEmpty { return t }
        return qLineArea.map { [$0] } ?? []
    }

    /// Best single position for a map pin: a coordinate in item E (obstacles),
    /// else the geometry centre, else the Q-line centre.
    public var position: Coordinate? {
        if let a = textAreas.first { return a.center }
        if let c = NotamGeometryParser.coordinates(in: text).first { return c }
        return qLine?.center
    }
}
