import Foundation
import SkyCore

/// Reads GeoJSON (RFC 7946). Positions are `[longitude, latitude, altitude-in-metres]`.
///
/// * `Point` / `MultiPoint` → `UserWaypoint`s.
/// * `LineString` → `Route` — or `RecordedTrack` when the feature has `"role": "track"` or a
///   `coordTimes`/`times` array (the togeojson convention). `MultiLineString` → one route per line.
/// * `Polygon` / `MultiPolygon` with airspace properties (`name`, `class`, `type`, `lower`, `upper`;
///   limits as OpenAir-like strings, numbers in feet AMSL, or openAIP-style objects) → `Airspace`.
/// * `GeometryCollection` is expanded; bare geometries and single features are accepted.
public struct GeoJSONParser: Sendable {
    public var importDate: Date
    /// Stored in `Airspace.source` unless a feature says otherwise.
    public var source: String
    /// Distance under which a point feature names a route vertex.
    public var vertexMatchToleranceNM: Double

    public init(importDate: Date = Date(), source: String = "GeoJSON import", vertexMatchToleranceNM: Double = 0.02) {
        self.importDate = importDate
        self.source = source
        self.vertexMatchToleranceNM = vertexMatchToleranceNM
    }

    public func parse(_ text: String, resolver: InterchangeResolver? = nil) -> InterchangeImportResult {
        parse(data: Data(text.utf8), resolver: resolver)
    }

    public func parse(data: Data, resolver: InterchangeResolver? = nil) -> InterchangeImportResult {
        var result = InterchangeImportResult(fileType: .geoJSON)
        let json: FormatJSON
        do {
            json = try FormatJSON.parse(data)
        } catch {
            result.issues.append(.error("Invalid JSON — the file could not be read"))
            return result
        }
        guard let type = json["type"]?.text else {
            result.issues.append(.error("Not GeoJSON: no \"type\" member"))
            return result
        }
        var features: [FormatJSON] = []
        switch type {
        case "FeatureCollection":
            features = json["features"]?.array ?? []
            result.documentName = json["name"]?.text ?? json["properties"]?["name"]?.text
            if json["features"]?.array == nil { result.issues.append(.error("FeatureCollection without a \"features\" array")) }
        case "Feature":
            features = [json]
        case "Point", "MultiPoint", "LineString", "MultiLineString", "Polygon", "MultiPolygon", "GeometryCollection":
            features = [.object(["type": .string("Feature"), "geometry": json, "properties": .object([:])])]
        default:
            result.issues.append(.error("Not GeoJSON: unknown type '\(type)'"))
            return result
        }

        var state = State()
        for (i, f) in features.enumerated() {
            let props = f["properties"]?.object ?? [:]
            guard let geometry = f["geometry"], !geometry.isNull else {
                result.issues.append(.error("Feature \(i + 1)\(Self.label(props)) has no geometry — skipped"))
                continue
            }
            handle(geometry: geometry, properties: props, featureIndex: i + 1, state: &state, issues: &result.issues)
        }

        for line in state.lines {
            result.routes.append(route(line, points: state.points, resolver: resolver))
        }
        result.tracks = state.tracks
        result.airspaces = state.airspaces
        for p in state.points where p.properties["role"]?.text != "route-waypoint" {
            result.waypoints.append(waypoint(p))
        }
        if result.isEmpty && !result.hasErrors {
            result.issues.append(.warning("The GeoJSON file contains no supported features"))
        }
        return result
    }

    // MARK: - Geometry dispatch

    struct PointFeature {
        var coordinate: Coordinate
        var altitudeM: Double?
        var properties: [String: FormatJSON]
        var nameSuffix: String
    }

    struct LineFeature {
        var coordinates: [Coordinate]
        var properties: [String: FormatJSON]
        var nameSuffix: String
    }

    struct State {
        var points: [PointFeature] = []
        var lines: [LineFeature] = []
        var tracks: [RecordedTrack] = []
        var airspaces: [Airspace] = []
        var airspaceIndex = 0
    }

    static func label(_ props: [String: FormatJSON]) -> String {
        FormatJSON.object(props).first("name", "title")?.text.map { " '\($0)'" } ?? ""
    }

    /// `[lon, lat, alt?]` → coordinate and altitude.
    static func position(_ v: FormatJSON) -> (Coordinate, Double?)? {
        guard let a = v.array, a.count >= 2, let lon = a[0].double, let lat = a[1].double else { return nil }
        let c = Coordinate(latitude: lat, longitude: lon)
        guard c.isValid else { return nil }
        return (c, a.count >= 3 ? a[2].double : nil)
    }

    private func positions(_ v: FormatJSON?, invalid: inout Int) -> [(Coordinate, Double?)] {
        var out: [(Coordinate, Double?)] = []
        for p in v?.array ?? [] {
            if let pos = Self.position(p) { out.append(pos) } else { invalid += 1 }
        }
        return out
    }

    private func handle(geometry: FormatJSON, properties: [String: FormatJSON], featureIndex: Int,
                        state: inout State, issues: inout [InterchangeIssue]) {
        let type = geometry["type"]?.text ?? ""
        let what = "Feature \(featureIndex)\(Self.label(properties))"
        var invalid = 0
        defer {
            if invalid > 0 { issues.append(.error("\(what): \(invalid) invalid position(s) skipped")) }
        }
        switch type {
        case "Point":
            guard let coords = geometry["coordinates"], let pos = Self.position(coords) else {
                invalid += 1
                return
            }
            state.points.append(PointFeature(coordinate: pos.0, altitudeM: pos.1, properties: properties, nameSuffix: ""))
        case "MultiPoint":
            let list = positions(geometry["coordinates"], invalid: &invalid)
            for (i, pos) in list.enumerated() {
                state.points.append(PointFeature(coordinate: pos.0, altitudeM: pos.1, properties: properties,
                                                 nameSuffix: list.count > 1 ? " \(i + 1)" : ""))
            }
        case "LineString":
            let list = positions(geometry["coordinates"], invalid: &invalid)
            addLine(list, properties: properties, suffix: "", what: what, state: &state, issues: &issues)
        case "MultiLineString":
            let lines = geometry["coordinates"]?.array ?? []
            if isTrack(properties) {
                var all: [(Coordinate, Double?)] = []
                for l in lines { all += positions(l, invalid: &invalid) }
                addLine(all, properties: properties, suffix: "", what: what, state: &state, issues: &issues)
            } else {
                for (i, l) in lines.enumerated() {
                    addLine(positions(l, invalid: &invalid), properties: properties,
                            suffix: lines.count > 1 ? " \(i + 1)" : "", what: what, state: &state, issues: &issues)
                }
            }
        case "Polygon", "MultiPolygon":
            let polygons: [FormatJSON] = type == "Polygon" ? [geometry["coordinates"] ?? .null] : (geometry["coordinates"]?.array ?? [])
            guard AirspacePropertyMapper.isAirspaceLike(properties) else {
                issues.append(.warning("\(what): polygon without airspace attributes (class/type/limits) — not imported"))
                return
            }
            var rings: [[Coordinate]] = []
            var holes = 0
            for polygon in polygons {
                let ringList = polygon.array ?? []
                guard let outer = ringList.first else { continue }
                holes += max(0, ringList.count - 1)
                let ring = closedRing(positions(outer, invalid: &invalid).map(\.0))
                if distinctVertexCount(ring) >= 3 { rings.append(ring) } else {
                    issues.append(.error("\(what): a polygon ring has fewer than 3 valid points — skipped"))
                }
            }
            if holes > 0 { issues.append(.warning("\(what): \(holes) polygon hole(s) ignored (not supported)")) }
            guard !rings.isEmpty else {
                issues.append(.error("\(what): no usable polygon — skipped"))
                return
            }
            state.airspaceIndex += 1
            state.airspaces.append(AirspacePropertyMapper.airspace(properties: properties, polygons: rings,
                                                                   index: state.airspaceIndex, idPrefix: "geojson",
                                                                   source: source, line: nil, issues: &issues))
        case "GeometryCollection":
            for g in geometry["geometries"]?.array ?? [] {
                handle(geometry: g, properties: properties, featureIndex: featureIndex, state: &state, issues: &issues)
            }
        default:
            issues.append(.error("\(what): unsupported geometry type '\(type)' — skipped"))
        }
    }

    private func isTrack(_ p: [String: FormatJSON]) -> Bool {
        let obj = FormatJSON.object(p)
        return obj.first("role")?.text == "track" || obj.first("coordTimes", "times")?.array != nil
    }

    private func addLine(_ list: [(Coordinate, Double?)], properties: [String: FormatJSON], suffix: String, what: String,
                         state: inout State, issues: inout [InterchangeIssue]) {
        if isTrack(properties) {
            if let t = track(list, properties: properties, what: what, issues: &issues) { state.tracks.append(t) }
            return
        }
        guard list.count >= 2 else {
            issues.append(.error("\(what): line with fewer than 2 valid points — skipped"))
            return
        }
        state.lines.append(LineFeature(coordinates: list.map(\.0), properties: properties, nameSuffix: suffix))
    }

    // MARK: - Conversions

    private func waypoint(_ p: PointFeature) -> UserWaypoint {
        let obj = FormatJSON.object(p.properties)
        let name = (obj.first("name", "title", "ident", "identifier", "label")?.text).map { $0 + p.nameSuffix }
            ?? FormatText.coordinateLabel(p.coordinate)
        let elevationFt = obj.first("elevationFt", "elevation_ft", "elev_ft", "elevation")?.double
            ?? obj.first("elevation_m", "ele", "elevationM")?.double.map(UnitConversion.metersToFeet)
            ?? p.altitudeM.map(UnitConversion.metersToFeet)
        let id = p.nameSuffix.isEmpty ? (obj.first("id")?.text.flatMap(UUID.init(uuidString:)) ?? UUID()) : UUID()
        return UserWaypoint(id: id, name: name, coordinate: p.coordinate, elevationFt: elevationFt,
                            notes: obj.first("notes", "description", "desc", "comment")?.text,
                            createdAt: FormatText.parseISODate(obj.first("createdAt", "time")?.text) ?? importDate)
    }

    private func route(_ line: LineFeature, points: [PointFeature], resolver: InterchangeResolver?) -> Route {
        let obj = FormatJSON.object(line.properties)
        let meta = obj.first("waypoints")?.array
        let useMeta = meta?.count == line.coordinates.count
        var waypoints: [RouteWaypoint] = []
        for (i, c) in line.coordinates.enumerated() {
            var name: String?, identifier: String?, kind: RouteWaypoint.Kind?, legAlt: Double?, elev: Double?
            if useMeta, let m = meta?[i] {
                name = m["name"]?.text
                identifier = m["identifier"]?.text
                kind = m["kind"]?.text.flatMap(RouteWaypoint.Kind.init(rawValue:))
                legAlt = m["legAltitudeFt"]?.double
                elev = m["elevationFt"]?.double
            } else if let match = points.map({ ($0, Geodesy.distanceNM($0.coordinate, c)) })
                        .filter({ $0.1 <= vertexMatchToleranceNM }).min(by: { $0.1 < $1.1 })?.0 {
                let p = FormatJSON.object(match.properties)
                name = p.first("name", "title")?.text
                identifier = p.first("identifier", "ident")?.text
                kind = p.first("kind")?.text.flatMap(RouteWaypoint.Kind.init(rawValue:))
                legAlt = p.first("legAltitudeFt")?.double
            }
            if let resolver, let key = identifier ?? name,
               var resolved = resolver(InterchangeLookup(identifier: key.uppercased(), coordinate: c,
                                                         previousCoordinate: waypoints.last?.coordinate,
                                                         typeHint: kind?.rawValue)) {
                resolved.legAltitudeFt = resolved.legAltitudeFt ?? legAlt
                waypoints.append(resolved)
                continue
            }
            if let n = name ?? identifier {
                waypoints.append(RouteWaypoint(name: n, identifier: identifier, kind: kind ?? .userWaypoint, coordinate: c,
                                               legAltitudeFt: legAlt, elevationFt: elev))
            } else {
                waypoints.append(RouteWaypoint(name: FormatText.coordinateLabel(c), kind: kind ?? .coordinate, coordinate: c,
                                               legAltitudeFt: legAlt, elevationFt: elev))
            }
        }
        var route = Route(name: (obj.first("name", "title")?.text ?? "") + line.nameSuffix, waypoints: waypoints,
                          notes: obj.first("notes", "description")?.text)
        if let cruise = obj.first("cruiseAltitudeFt")?.double { route.cruiseAltitudeFt = cruise }
        if let id = obj.first("id")?.text.flatMap(UUID.init(uuidString:)), line.nameSuffix.isEmpty { route.id = id }
        return route
    }

    private func track(_ list: [(Coordinate, Double?)], properties: [String: FormatJSON], what: String,
                       issues: inout [InterchangeIssue]) -> RecordedTrack? {
        let obj = FormatJSON.object(properties)
        guard !list.isEmpty else {
            issues.append(.error("\(what): track without valid points — skipped"))
            return nil
        }
        let times = obj.first("coordTimes", "times")?.array?.map { FormatText.parseISODate($0.text) } ?? []
        if !times.isEmpty, times.count != list.count {
            issues.append(.warning("\(what): \(times.count) timestamps for \(list.count) positions"))
        }
        let speeds = obj.first("groundSpeedsKt")
        let tracksTrue = obj.first("tracksTrue")
        var missingTime = 0
        var fixes: [PositionFix] = []
        for (i, pos) in list.enumerated() {
            let t = i < times.count ? times[i] : nil
            if t == nil { missingTime += 1 }
            fixes.append(PositionFix(timestamp: t ?? fixes.last?.timestamp ?? importDate, coordinate: pos.0,
                                     altitudeFt: pos.1.map(UnitConversion.metersToFeet),
                                     groundSpeedKt: speeds?[i]?.double, trackTrue: tracksTrue?[i]?.double,
                                     source: .replay))
        }
        if missingTime > 0 { issues.append(.warning("\(what): \(missingTime) position(s) without time")) }
        GPXParser.deriveKinematics(&fixes)
        let id = obj.first("id")?.text.flatMap(UUID.init(uuidString:)) ?? UUID()
        return RecordedTrack(id: id, name: obj.first("name", "title")?.text ?? "", points: fixes)
    }
}
