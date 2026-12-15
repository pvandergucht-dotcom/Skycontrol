import Foundation
import SkyCore

/// Writes GeoJSON (RFC 7946) FeatureCollections. Positions are `[longitude, latitude]`
/// (plus altitude in metres for tracks); exterior polygon rings are counter-clockwise.
///
/// Each feature carries a `role` property (`route`, `route-waypoint`, `track`, `waypoint`, `airspace`)
/// so SkyControl can re-import its own files losslessly; other tools simply show the geometry.
public struct GeoJSONWriter: Sendable {
    /// Indented output (coordinate arrays stay on one line).
    public var pretty: Bool
    /// Decimals of longitude/latitude (7 ≈ 1 cm).
    public var coordinateDecimals: Int

    public init(pretty: Bool = true, coordinateDecimals: Int = 7) {
        self.pretty = pretty
        self.coordinateDecimals = coordinateDecimals
    }

    /// A FeatureCollection with any combination of content.
    public func featureCollection(name: String? = nil, waypoints: [UserWaypoint] = [], routes: [Route] = [],
                                  tracks: [RecordedTrack] = [], airspaces: [Airspace] = []) -> String {
        var features: [FormatJSONOut] = []
        for r in routes { features += routeFeatures(r) }
        for t in tracks { if let f = trackFeature(t) { features.append(f) } }
        for a in airspaces { if let f = airspaceFeature(a) { features.append(f) } }
        for w in waypoints { features.append(waypointFeature(w)) }
        var root: [(String, FormatJSONOut)] = [("type", .string("FeatureCollection"))]
        if let name { root.append(("name", .string(name))) }
        root.append(("features", .array(features)))
        return FormatJSONOut.object(root).render(pretty: pretty) + (pretty ? "\n" : "")
    }

    public func route(_ route: Route) -> String { featureCollection(name: route.title, routes: [route]) }
    public func track(_ track: RecordedTrack) -> String { featureCollection(name: track.name.isEmpty ? nil : track.name, tracks: [track]) }
    public func airspaces(_ airspaces: [Airspace]) -> String { featureCollection(airspaces: airspaces) }
    public func waypoints(_ waypoints: [UserWaypoint]) -> String { featureCollection(waypoints: waypoints) }

    /// UTF-8 bytes of `featureCollection(…)`.
    public func data(name: String? = nil, waypoints: [UserWaypoint] = [], routes: [Route] = [],
                     tracks: [RecordedTrack] = [], airspaces: [Airspace] = []) -> Data {
        Data(featureCollection(name: name, waypoints: waypoints, routes: routes, tracks: tracks, airspaces: airspaces).utf8)
    }

    // MARK: - Features

    private func position(_ c: Coordinate, altitudeM: Double? = nil) -> FormatJSONOut {
        var a: [FormatJSONOut] = [.num(c.longitude, coordinateDecimals), .num(c.latitude, coordinateDecimals)]
        if let alt = altitudeM { a.append(.num(alt, 1)) }
        return .array(a)
    }

    private func feature(_ geometry: [(String, FormatJSONOut)], _ properties: [(String, FormatJSONOut)]) -> FormatJSONOut {
        .object([("type", .string("Feature")), ("properties", .object(properties)), ("geometry", .object(geometry))])
    }

    private func routeFeatures(_ r: Route) -> [FormatJSONOut] {
        guard !r.waypoints.isEmpty else { return [] }
        let meta: [FormatJSONOut] = r.waypoints.map { wp in
            var o: [(String, FormatJSONOut)] = [("name", .string(wp.name)), ("kind", .string(wp.kind.rawValue))]
            if let i = wp.identifier { o.append(("identifier", .string(i))) }
            if let a = wp.legAltitudeFt { o.append(("legAltitudeFt", .num(a, 0))) }
            if let e = wp.elevationFt { o.append(("elevationFt", .num(e, 1))) }
            return .object(o)
        }
        var out: [FormatJSONOut] = []
        if r.waypoints.count >= 2 {
            var props: [(String, FormatJSONOut)] = [
                ("role", .string("route")), ("id", .string(r.id.uuidString)), ("name", .string(r.title)),
                ("cruiseAltitudeFt", .num(r.cruiseAltitudeFt, 0)), ("distanceNM", .num(r.totalDistanceNM, 1)),
            ]
            if let n = r.notes { props.append(("notes", .string(n))) }
            props.append(("waypoints", .array(meta)))
            out.append(feature([("type", .string("LineString")),
                                ("coordinates", .array(r.waypoints.map { position($0.coordinate) }))], props))
        }
        for wp in r.waypoints {
            var props: [(String, FormatJSONOut)] = [("role", .string(r.waypoints.count >= 2 ? "route-waypoint" : "waypoint")),
                                                    ("name", .string(wp.name)), ("kind", .string(wp.kind.rawValue))]
            if let i = wp.identifier { props.append(("identifier", .string(i))) }
            if let a = wp.legAltitudeFt { props.append(("legAltitudeFt", .num(a, 0))) }
            out.append(feature([("type", .string("Point")), ("coordinates", position(wp.coordinate))], props))
        }
        return out
    }

    private func trackFeature(_ t: RecordedTrack) -> FormatJSONOut? {
        guard !t.points.isEmpty else { return nil }
        let hasAltitude = t.points.contains { $0.altitudeFt != nil }
        var last = t.points.compactMap(\.altitudeFt).first
        let coords: [FormatJSONOut] = t.points.map { p in
            if let a = p.altitudeFt { last = a }
            return position(p.coordinate, altitudeM: hasAltitude ? UnitConversion.feetToMeters(p.altitudeFt ?? last ?? 0) : nil)
        }
        var props: [(String, FormatJSONOut)] = [
            ("role", .string("track")), ("id", .string(t.id.uuidString)), ("name", .string(t.name)),
            ("distanceNM", .num(t.distanceNM, 2)),
            ("coordTimes", .array(t.points.map { .string(FormatText.isoString($0.timestamp)) })),
        ]
        if t.points.contains(where: { $0.groundSpeedKt != nil }) {
            props.append(("groundSpeedsKt", .array(t.points.map { .optionalNumber($0.groundSpeedKt, 1) })))
        }
        if t.points.contains(where: { $0.trackTrue != nil }) {
            props.append(("tracksTrue", .array(t.points.map { .optionalNumber($0.trackTrue, 1) })))
        }
        let geometry: [(String, FormatJSONOut)] = t.points.count >= 2
            ? [("type", .string("LineString")), ("coordinates", .array(coords))]
            : [("type", .string("Point")), ("coordinates", coords[0])]
        return feature(geometry, props)
    }

    private func airspaceFeature(_ a: Airspace) -> FormatJSONOut? {
        let rings = a.polygons.map(closedRing).filter { distinctVertexCount($0) >= 3 }.map(Self.counterClockwise)
        guard !rings.isEmpty else { return nil }
        let geometry: [(String, FormatJSONOut)]
        if rings.count == 1 {
            geometry = [("type", .string("Polygon")), ("coordinates", .array([.array(rings[0].map { position($0) })]))]
        } else {
            geometry = [("type", .string("MultiPolygon")),
                        ("coordinates", .array(rings.map { .array([.array($0.map { position($0) })]) }))]
        }
        return feature(geometry, [("role", .string("airspace"))] + AirspacePropertyMapper.properties(of: a))
    }

    private func waypointFeature(_ w: UserWaypoint) -> FormatJSONOut {
        var props: [(String, FormatJSONOut)] = [("role", .string("waypoint")), ("id", .string(w.id.uuidString)),
                                                ("name", .string(w.name))]
        if let n = w.notes { props.append(("notes", .string(n))) }
        if let e = w.elevationFt { props.append(("elevationFt", .num(e, 1))) }
        props.append(("createdAt", .string(FormatText.isoString(w.createdAt))))
        return feature([("type", .string("Point")), ("coordinates", position(w.coordinate))], props)
    }

    /// RFC 7946 §3.1.6: exterior rings are counter-clockwise (planar lon/lat shoelace).
    static func counterClockwise(_ ring: [Coordinate]) -> [Coordinate] {
        guard ring.count >= 3 else { return ring }
        var area = 0.0
        for i in 0..<(ring.count - 1) {
            area += ring[i].longitude * ring[i + 1].latitude - ring[i + 1].longitude * ring[i].latitude
        }
        return area < 0 ? ring.reversed() : ring
    }
}
