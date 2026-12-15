import Foundation
import SkyCore

/// Writes GPX 1.1 documents (valid against the Topografix schema; element order respected).
///
/// * `[UserWaypoint]` → `<wpt>`
/// * `Route` → `<rte>`/`<rtept>`; `<name>` is the waypoint label (ICAO code / ident / name),
///   `<desc>` the full name, `<type>` the `RouteWaypoint.Kind`; leg altitudes go into a
///   SkyControl extension that other applications ignore.
/// * `RecordedTrack` → `<trk>`/`<trkseg>`/`<trkpt>` with elevation in metres, UTC time and, optionally,
///   speed (m/s) and course in a Garmin TrackPointExtension v2 block.
public struct GPXWriter: Sendable {
    /// `creator` attribute of the root element.
    public var creator: String
    /// Write ground speed and track into `gpxtpx:TrackPointExtension` (Garmin v2 schema).
    public var includeTrackKinematics: Bool
    /// Time written into `<metadata>`; nil omits it (useful for reproducible files).
    public var exportDate: Date?

    public init(creator: String = "SkyControl", includeTrackKinematics: Bool = true, exportDate: Date? = Date()) {
        self.creator = creator
        self.includeTrackKinematics = includeTrackKinematics
        self.exportDate = exportDate
    }

    /// A GPX document with any combination of waypoints, routes and tracks.
    public func document(name: String? = nil, waypoints: [UserWaypoint] = [], routes: [Route] = [],
                         tracks: [RecordedTrack] = []) -> String {
        var x = FormatXMLWriter()
        x.open("gpx", [("version", "1.1"), ("creator", creator), ("xmlns", GPXNamespace.gpx11),
                       ("xmlns:xsi", GPXNamespace.xsi), ("xmlns:gpxtpx", GPXNamespace.trackPointExtension),
                       ("xmlns:sky", GPXNamespace.skyControl), ("xsi:schemaLocation", GPXNamespace.schemaLocation)])
        writeMetadata(&x, name: name, waypoints: waypoints, routes: routes, tracks: tracks)
        for w in waypoints { writeWaypoint(&x, w) }
        for r in routes { writeRoute(&x, r) }
        for t in tracks { writeTrack(&x, t) }
        x.closeAll()
        return x.output
    }

    /// GPX with a single route.
    public func route(_ route: Route) -> String { document(name: route.title, routes: [route]) }

    /// GPX with waypoints only.
    public func waypoints(_ waypoints: [UserWaypoint], name: String? = nil) -> String {
        document(name: name, waypoints: waypoints)
    }

    /// GPX with a single track.
    public func track(_ track: RecordedTrack) -> String {
        document(name: track.name.isEmpty ? nil : track.name, tracks: [track])
    }

    /// UTF-8 file bytes of `document(…)`.
    public func data(name: String? = nil, waypoints: [UserWaypoint] = [], routes: [Route] = [],
                     tracks: [RecordedTrack] = []) -> Data {
        Data(document(name: name, waypoints: waypoints, routes: routes, tracks: tracks).utf8)
    }

    // MARK: - Elements

    private func writeMetadata(_ x: inout FormatXMLWriter, name: String?, waypoints: [UserWaypoint], routes: [Route],
                               tracks: [RecordedTrack]) {
        let coords = waypoints.map(\.coordinate) + routes.flatMap { $0.waypoints.map(\.coordinate) }
            + tracks.flatMap { $0.points.map(\.coordinate) }
        guard name != nil || exportDate != nil || !coords.isEmpty else { return }
        x.open("metadata")
        x.leaf("name", ifPresent: name)
        if let d = exportDate { x.leaf("time", FormatText.isoString(d)) }
        if let box = BoundingBox(containing: coords) {
            x.empty("bounds", [("minlat", Self.coord(box.minLatitude)), ("minlon", Self.coord(box.minLongitude)),
                               ("maxlat", Self.coord(box.maxLatitude)), ("maxlon", Self.coord(box.maxLongitude))])
        }
        x.close()
    }

    private func writeWaypoint(_ x: inout FormatXMLWriter, _ w: UserWaypoint) {
        x.open("wpt", Self.latLon(w.coordinate))
        if let e = w.elevationFt { x.leaf("ele", Self.metres(e)) }
        x.leaf("time", FormatText.isoString(w.createdAt))
        x.leaf("name", w.name)
        x.leaf("desc", ifPresent: w.notes)
        x.leaf("sym", "Waypoint")
        x.close()
    }

    private func writeRoute(_ x: inout FormatXMLWriter, _ r: Route) {
        x.open("rte")
        x.leaf("name", r.title)
        x.leaf("desc", ifPresent: r.notes)
        x.open("extensions")
        x.leaf("sky:cruiseAltitudeFt", FormatText.number(r.cruiseAltitudeFt, maxDecimals: 0))
        x.close()
        for wp in r.waypoints {
            x.open("rtept", Self.latLon(wp.coordinate))
            if let e = wp.elevationFt { x.leaf("ele", Self.metres(e)) }
            x.leaf("name", wp.label)
            if wp.name != wp.label { x.leaf("desc", wp.name) }
            x.leaf("type", wp.kind.rawValue)
            if let alt = wp.legAltitudeFt {
                x.open("extensions")
                x.leaf("sky:legAltitudeFt", FormatText.number(alt, maxDecimals: 0))
                x.close()
            }
            x.close()
        }
        x.close()
    }

    private func writeTrack(_ x: inout FormatXMLWriter, _ t: RecordedTrack) {
        x.open("trk")
        x.leaf("name", ifPresent: t.name.isEmpty ? nil : t.name)
        x.open("trkseg")
        for p in t.points {
            x.open("trkpt", Self.latLon(p.coordinate))
            if let alt = p.altitudeFt { x.leaf("ele", Self.metres(alt)) }
            x.leaf("time", FormatText.isoString(p.timestamp))
            if includeTrackKinematics, p.groundSpeedKt != nil || p.trackTrue != nil {
                x.open("extensions")
                x.open("gpxtpx:TrackPointExtension")
                if let gs = p.groundSpeedKt { x.leaf("gpxtpx:speed", FormatText.number(UnitConversion.ktToMps(gs), maxDecimals: 2)) }
                if let trk = p.trackTrue { x.leaf("gpxtpx:course", FormatText.number(Geodesy.normalize(trk), maxDecimals: 1)) }
                x.close()
                x.close()
            }
            x.close()
        }
        x.close()
        x.close()
    }

    static func latLon(_ c: Coordinate) -> [(String, String)] {
        [("lat", coord(c.latitude)), ("lon", coord(c.longitude))]
    }

    static func coord(_ v: Double) -> String { FormatText.number(v, maxDecimals: 7) }

    static func metres(_ ft: Double) -> String { FormatText.number(UnitConversion.feetToMeters(ft), maxDecimals: 1) }
}
