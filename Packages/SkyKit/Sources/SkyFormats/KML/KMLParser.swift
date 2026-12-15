import Foundation
import SkyCore

/// Reads KML 2.2 placemarks.
///
/// * `Point` → `UserWaypoint` (altitude, if any, is taken as metres AMSL).
/// * `LineString` → `Route`; vertices that coincide with a point placemark take its name
///   (and, for SkyControl files, its identifier, kind and leg altitude).
/// * `gx:Track` → `RecordedTrack` with timestamps.
/// * `Polygon` with airspace attributes in `ExtendedData` (class / type / lower / upper) → `Airspace`.
/// * `MultiGeometry` is expanded. KMZ (zipped KML) is not supported — unzip first.
public struct KMLParser: Sendable {
    /// Creation date of imported waypoints.
    public var importDate: Date
    /// Distance under which a point placemark names a route vertex.
    public var vertexMatchToleranceNM: Double

    public init(importDate: Date = Date(), vertexMatchToleranceNM: Double = 0.02) {
        self.importDate = importDate
        self.vertexMatchToleranceNM = vertexMatchToleranceNM
    }

    public func parse(_ text: String, resolver: InterchangeResolver? = nil) -> InterchangeImportResult {
        parse(data: Data(text.utf8), resolver: resolver)
    }

    public func parse(data: Data, resolver: InterchangeResolver? = nil) -> InterchangeImportResult {
        var result = InterchangeImportResult(fileType: .kml)
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            result.issues.append(.error("This is a KMZ (zipped KML) file — unzip it and import the doc.kml inside"))
            return result
        }
        let doc = FormatXMLReader.parse(data)
        if let message = doc.errorMessage {
            result.issues.append(.error(message + " — data after this point is lost", line: doc.errorLine))
        }
        guard let root = doc.root else {
            if doc.errorMessage == nil { result.issues.append(.error("Empty file")) }
            return result
        }
        guard root.key == "kml" || root.key == "document" || root.key == "folder" || root.key == "placemark" else {
            result.issues.append(.error("Not a KML file (root element <\(root.name)>)", line: root.line))
            return result
        }
        result.documentName = (root.key == "kml" ? root.child("Document") : root)?.childText("name")

        let placemarks = root.key == "placemark" ? [root] : root.descendants("Placemark")
        var points: [PointPlacemark] = []
        var lines: [LinePlacemark] = []
        var trackLinesWithoutTime: [(PlacemarkInfo, [Coordinate], [Double?])] = []
        var airspaceIndex = 0

        for pm in placemarks {
            let info = PlacemarkInfo(pm)
            var polygons: [FormatXMLElement] = []
            for geometry in Self.geometries(of: pm) {
                switch geometry.key {
                case "point":
                    guard let tuple = Self.coordinateTuples(geometry.childText("coordinates")).first else {
                        result.issues.append(.error("Point placemark '\(info.name ?? "?")' without valid coordinates — skipped",
                                                    line: geometry.line))
                        continue
                    }
                    points.append(PointPlacemark(info: info, coordinate: tuple.0, altitudeM: tuple.1, line: pm.line))
                case "linestring":
                    let tuples = Self.coordinateTuples(geometry.childText("coordinates"))
                    if info.data["role"] == "track" {
                        trackLinesWithoutTime.append((info, tuples.map(\.0), tuples.map(\.1)))
                    } else if tuples.count < 2 {
                        result.issues.append(.error("Line '\(info.name ?? "?")' has fewer than 2 valid points — skipped",
                                                    line: geometry.line))
                    } else {
                        lines.append(LinePlacemark(info: info, coordinates: tuples.map(\.0), line: pm.line))
                    }
                case "track":
                    if let t = track(geometry, info: info, issues: &result.issues) { result.tracks.append(t) }
                case "polygon":
                    polygons.append(geometry)
                case "linearring":
                    result.issues.append(.warning("Bare LinearRing in '\(info.name ?? "?")' ignored", line: geometry.line))
                default:
                    result.issues.append(.info("Unsupported geometry <\(geometry.name)> ignored", line: geometry.line))
                }
            }
            if !polygons.isEmpty {
                airspaceIndex += 1
                if let a = airspace(polygons, info: info, index: airspaceIndex, line: pm.line, issues: &result.issues) {
                    result.airspaces.append(a)
                }
            }
        }

        // Tracks exported as plain lines: only used when no timed version exists.
        if result.tracks.isEmpty {
            for (info, coords, alts) in trackLinesWithoutTime where !coords.isEmpty {
                let fixes = zip(coords, alts).map { c, a in
                    PositionFix(timestamp: importDate, coordinate: c, altitudeFt: a.map(UnitConversion.metersToFeet), source: .replay)
                }
                result.tracks.append(RecordedTrack(name: info.name ?? "", points: fixes))
                result.issues.append(.warning("Track '\(info.name ?? "")' has no timestamps — import date used"))
            }
        } else if !trackLinesWithoutTime.isEmpty {
            result.issues.append(.info("Untimed track lines skipped in favour of their timed gx:Track copies"))
        }

        for line in lines {
            result.routes.append(route(line, points: points, resolver: resolver))
        }
        for p in points where p.info.data["role"] != "route-waypoint" {
            let elevationFt = FormatText.double(p.info.data["elevationFt"]) ?? p.altitudeM.flatMap { $0 != 0 ? UnitConversion.metersToFeet($0) : nil }
            let id = p.info.data["id"].flatMap(UUID.init(uuidString:)) ?? UUID()
            result.waypoints.append(UserWaypoint(id: id, name: p.info.name ?? FormatText.coordinateLabel(p.coordinate),
                                                 coordinate: p.coordinate, elevationFt: elevationFt,
                                                 notes: p.info.description, createdAt: importDate))
        }
        if result.isEmpty && !result.hasErrors {
            result.issues.append(.warning("The KML file contains no supported placemarks"))
        }
        return result
    }

    // MARK: - Placemark helpers

    struct PlacemarkInfo {
        var name: String?
        var description: String?
        var data: [String: String]

        init(_ pm: FormatXMLElement) {
            name = pm.childText("name")
            description = pm.childText("description").map(KMLParser.stripHTML).flatMap(FormatText.nonEmpty)
            var d: [String: String] = [:]
            if let ext = pm.child("ExtendedData") {
                for item in ext.descendants("Data") {
                    if let k = item.attribute("name"), let v = item.childText("value") ?? FormatText.nonEmpty(item.text) { d[k] = v }
                }
                for item in ext.descendants("SimpleData") {
                    if let k = item.attribute("name"), let v = FormatText.nonEmpty(item.text) { d[k] = v }
                }
            }
            data = d
        }
    }

    struct PointPlacemark {
        var info: PlacemarkInfo
        var coordinate: Coordinate
        var altitudeM: Double?
        var line: Int
    }

    struct LinePlacemark {
        var info: PlacemarkInfo
        var coordinates: [Coordinate]
        var line: Int
    }

    /// Geometries of a placemark, with `MultiGeometry` expanded.
    static func geometries(of pm: FormatXMLElement) -> [FormatXMLElement] {
        var out: [FormatXMLElement] = []
        func visit(_ e: FormatXMLElement) {
            for c in e.children {
                switch c.key {
                case "multigeometry", "multitrack": visit(c)
                case "point", "linestring", "polygon", "linearring", "track", "model": out.append(c)
                default: continue
                }
            }
        }
        visit(pm)
        return out
    }

    /// Parses `lon,lat[,alt] lon,lat[,alt] …`, tolerating spaces after commas and newlines.
    static func coordinateTuples(_ text: String?) -> [(Coordinate, Double?)] {
        guard let text else { return [] }
        // Remove whitespace adjacent to commas so "4.4, 51.2" stays one tuple.
        var normalized = ""
        var pendingSpace = false
        for ch in text {
            if ch.isWhitespace {
                pendingSpace = true
            } else {
                if ch == "," || normalized.last == "," {
                    pendingSpace = false
                } else if pendingSpace, !normalized.isEmpty {
                    normalized.append(" ")
                }
                pendingSpace = false
                normalized.append(ch)
            }
        }
        var out: [(Coordinate, Double?)] = []
        for tuple in normalized.split(separator: " ") {
            let parts = tuple.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, let lon = Double(parts[0]), let lat = Double(parts[1]) else { continue }
            let c = Coordinate(latitude: lat, longitude: lon)
            guard c.isValid else { continue }
            out.append((c, parts.count >= 3 ? Double(parts[2]) : nil))
        }
        return out
    }

    static func stripHTML(_ s: String) -> String {
        var out = ""
        var inTag = false
        for ch in s {
            if ch == "<" { inTag = true; continue }
            if ch == ">" && inTag { inTag = false; out.append(" "); continue }
            if !inTag { out.append(ch) }
        }
        let decoded = out.replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
        return decoded.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.split(separator: " ").joined(separator: " ") }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Conversions

    private func route(_ line: LinePlacemark, points: [PointPlacemark], resolver: InterchangeResolver?) -> Route {
        var waypoints: [RouteWaypoint] = []
        for c in line.coordinates {
            let match = points
                .map { ($0, Geodesy.distanceNM($0.coordinate, c)) }
                .filter { $0.1 <= vertexMatchToleranceNM }
                .min { $0.1 < $1.1 }?.0
            if let m = match, let name = m.info.name {
                let d = m.info.data
                if let resolver, let resolved = resolver(InterchangeLookup(identifier: (d["identifier"] ?? name).uppercased(),
                                                                          coordinate: c,
                                                                          previousCoordinate: waypoints.last?.coordinate,
                                                                          typeHint: d["kind"])) {
                    var r = resolved
                    r.legAltitudeFt = r.legAltitudeFt ?? FormatText.double(d["legAltitudeFt"])
                    waypoints.append(r)
                    continue
                }
                let kind = d["kind"].flatMap(RouteWaypoint.Kind.init(rawValue:)) ?? .userWaypoint
                waypoints.append(RouteWaypoint(name: d["name"] ?? name,
                                               identifier: d["identifier"], kind: kind, coordinate: c,
                                               legAltitudeFt: FormatText.double(d["legAltitudeFt"]),
                                               elevationFt: FormatText.double(d["elevationFt"])))
            } else {
                waypoints.append(RouteWaypoint(name: FormatText.coordinateLabel(c), kind: .coordinate, coordinate: c))
            }
        }
        var route = Route(name: line.info.name ?? "", waypoints: waypoints, notes: line.info.description)
        if let cruise = FormatText.double(line.info.data["cruiseAltitudeFt"]) { route.cruiseAltitudeFt = cruise }
        if line.info.data["role"] == "route" { route.notes = nil } // SkyControl writes the distance there
        return route
    }

    private func track(_ e: FormatXMLElement, info: PlacemarkInfo, issues: inout [InterchangeIssue]) -> RecordedTrack? {
        let whens = e.children("when").map { FormatText.parseISODate($0.trimmedText) }
        let coords = e.children("coord").map { c -> (Coordinate, Double?)? in
            let parts = c.trimmedText.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
            guard parts.count >= 2 else { return nil }
            let coordinate = Coordinate(latitude: parts[1], longitude: parts[0])
            return coordinate.isValid ? (coordinate, parts.count >= 3 ? parts[2] : nil) : nil
        }
        let name = info.name.map { $0.hasSuffix(" (timed)") ? String($0.dropLast(8)) : $0 } ?? ""
        if whens.count != coords.count {
            issues.append(.warning("Track '\(name)': \(whens.count) timestamps for \(coords.count) positions — extra entries ignored",
                                   line: e.line))
        }
        var fixes: [PositionFix] = []
        var skipped = 0
        for i in 0..<min(whens.count, coords.count) {
            guard let pos = coords[i] else { skipped += 1; continue }
            let time = whens[i] ?? fixes.last?.timestamp ?? importDate
            fixes.append(PositionFix(timestamp: time, coordinate: pos.0, altitudeFt: pos.1.map(UnitConversion.metersToFeet),
                                     source: .replay))
        }
        if skipped > 0 { issues.append(.error("Track '\(name)': \(skipped) invalid position(s) skipped", line: e.line)) }
        guard !fixes.isEmpty else {
            issues.append(.error("Track '\(name)' has no valid points — skipped", line: e.line))
            return nil
        }
        GPXParser.deriveKinematics(&fixes)
        let id = info.data["id"].flatMap(UUID.init(uuidString:)) ?? UUID()
        return RecordedTrack(id: id, name: name, points: fixes)
    }

    private func airspace(_ polygonElements: [FormatXMLElement], info: PlacemarkInfo, index: Int, line: Int,
                          issues: inout [InterchangeIssue]) -> Airspace? {
        var props: [String: FormatJSON] = [:]
        for (k, v) in info.data { props[k] = .string(v) }
        if props["name"] == nil, let n = info.name { props["name"] = .string(n) }
        let label = info.data["name"] ?? info.name ?? "?"
        guard AirspacePropertyMapper.isAirspaceLike(props) else {
            issues.append(.warning("Polygon '\(label)' has no airspace attributes (class/type/limits) — not imported", line: line))
            return nil
        }
        var rings: [[Coordinate]] = []
        for polygon in polygonElements {
            let outer = polygon.child("outerBoundaryIs")?.firstDescendant("coordinates")?.text
                ?? polygon.firstDescendant("coordinates")?.text
            let ring = closedRing(Self.coordinateTuples(outer).map(\.0))
            guard distinctVertexCount(ring) >= 3 else {
                issues.append(.error("A polygon of '\(label)' has fewer than 3 valid points — skipped", line: polygon.line))
                continue
            }
            if polygon.child("innerBoundaryIs") != nil {
                issues.append(.warning("Polygon '\(label)': holes are not supported and were ignored", line: polygon.line))
            }
            rings.append(ring)
        }
        guard !rings.isEmpty else {
            issues.append(.error("Airspace '\(label)' has no usable polygon — skipped", line: line))
            return nil
        }
        return AirspacePropertyMapper.airspace(properties: props, polygons: rings, index: index, idPrefix: "kml",
                                               source: "KML import", line: line, issues: &issues)
    }
}
