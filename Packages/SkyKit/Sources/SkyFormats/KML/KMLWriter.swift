import Foundation
import SkyCore

enum KMLNamespace {
    static let kml22 = "http://www.opengis.net/kml/2.2"
    static let gx = "http://www.google.com/kml/ext/2.2"
}

/// Writes KML 2.2 for Google Earth and other GIS viewers.
///
/// * `Route` → a folder of waypoint placemarks plus a magenta `LineString`.
/// * `RecordedTrack` → a `LineString` at absolute altitude (metres) with `extrude`, and optionally a hidden
///   `gx:Track` carrying the timestamps (time slider in Google Earth, lossless re-import).
/// * `[Airspace]` → polygons styled by type/class (ICAO-chart-like colours) with limits and frequencies in the
///   description and machine-readable `ExtendedData`.
/// * `[UserWaypoint]` → point placemarks.
public struct KMLWriter: Sendable {
    /// Draw the route at its planned altitudes instead of clamped to the ground.
    public var routeAtPlannedAltitude: Bool
    /// Add a hidden `gx:Track` with timestamps next to each track line.
    public var includeTimedTrack: Bool
    /// Fill opacity of airspace polygons, 0…1.
    public var airspaceFillOpacity: Double

    public init(routeAtPlannedAltitude: Bool = false, includeTimedTrack: Bool = true, airspaceFillOpacity: Double = 0.15) {
        self.routeAtPlannedAltitude = routeAtPlannedAltitude
        self.includeTimedTrack = includeTimedTrack
        self.airspaceFillOpacity = airspaceFillOpacity
    }

    /// A KML document with any combination of content.
    public func document(name: String? = nil, waypoints: [UserWaypoint] = [], routes: [Route] = [],
                         tracks: [RecordedTrack] = [], airspaces: [Airspace] = []) -> String {
        var x = FormatXMLWriter()
        x.open("kml", [("xmlns", KMLNamespace.kml22), ("xmlns:gx", KMLNamespace.gx)])
        x.open("Document")
        x.leaf("name", name ?? "SkyControl")
        x.leaf("description", "Exported by SkyControl — not for navigation")
        writeStyles(&x, airspaces: airspaces, hasRoutes: !routes.isEmpty, hasTracks: !tracks.isEmpty,
                    hasWaypoints: !waypoints.isEmpty || !routes.isEmpty)
        if !waypoints.isEmpty {
            x.open("Folder")
            x.leaf("name", "Waypoints")
            for w in waypoints { writeUserWaypoint(&x, w) }
            x.close()
        }
        for r in routes { writeRoute(&x, r) }
        for t in tracks { writeTrack(&x, t) }
        if !airspaces.isEmpty {
            x.open("Folder")
            x.leaf("name", "Airspace")
            for a in airspaces { writeAirspace(&x, a) }
            x.close()
        }
        x.closeAll()
        return x.output
    }

    public func route(_ route: Route) -> String { document(name: route.title, routes: [route]) }

    public func track(_ track: RecordedTrack) -> String {
        document(name: track.name.isEmpty ? "Track" : track.name, tracks: [track])
    }

    public func airspaces(_ airspaces: [Airspace], name: String = "Airspace") -> String {
        document(name: name, airspaces: airspaces)
    }

    public func waypoints(_ waypoints: [UserWaypoint], name: String = "Waypoints") -> String {
        document(name: name, waypoints: waypoints)
    }

    /// UTF-8 bytes of `document(…)`.
    public func data(name: String? = nil, waypoints: [UserWaypoint] = [], routes: [Route] = [],
                     tracks: [RecordedTrack] = [], airspaces: [Airspace] = []) -> Data {
        Data(document(name: name, waypoints: waypoints, routes: routes, tracks: tracks, airspaces: airspaces).utf8)
    }

    // MARK: - Styles

    /// Visual group of an airspace on the exported map.
    enum AirspaceStyle: String, CaseIterable {
        case controlled, military, classE, special, zone, reserved, sport, notam, boundary, other

        static func of(_ a: Airspace) -> AirspaceStyle {
            switch a.type {
            case .restricted, .danger, .prohibited: return .special
            case .militaryCTR, .matz: return .military
            case .tmz, .rmz: return .zone
            case .tra, .tsa, .cba, .lowFlyingArea: return .reserved
            case .glidingSector, .parachuting: return .sport
            case .notam: return .notam
            case .fir, .uir, .fisSector: return .boundary
            case .ctr, .tma, .cta, .atz:
                return a.airspaceClass == .e ? .classE : .controlled
            case .airway, .other:
                switch a.airspaceClass {
                case .a, .b, .c, .d: return .controlled
                case .e: return .classE
                default: return .other
                }
            }
        }

        /// RGB of the outline.
        var rgb: (Int, Int, Int) {
            switch self {
            case .controlled: return (0, 80, 200)
            case .military: return (190, 0, 160)
            case .classE: return (90, 140, 230)
            case .special: return (220, 0, 0)
            case .zone: return (110, 110, 110)
            case .reserved: return (240, 120, 0)
            case .sport: return (0, 150, 60)
            case .notam: return (255, 140, 0)
            case .boundary: return (60, 60, 60)
            case .other: return (130, 130, 130)
            }
        }

        var styleID: String { "airspace-\(rawValue)" }
    }

    /// KML colour `aabbggrr`.
    static func kmlColor(_ rgb: (Int, Int, Int), alpha: Double) -> String {
        func hex(_ v: Int) -> String {
            let s = String(max(0, min(255, v)), radix: 16)
            return s.count == 1 ? "0" + s : s
        }
        return hex(Int((max(0, min(1, alpha)) * 255).rounded())) + hex(rgb.2) + hex(rgb.1) + hex(rgb.0)
    }

    private func writeStyles(_ x: inout FormatXMLWriter, airspaces: [Airspace], hasRoutes: Bool, hasTracks: Bool,
                             hasWaypoints: Bool) {
        if hasRoutes {
            x.open("Style", [("id", "route")])
            x.open("LineStyle"); x.leaf("color", Self.kmlColor((255, 0, 255), alpha: 1)); x.leaf("width", "4"); x.close()
            x.close()
        }
        if hasTracks {
            x.open("Style", [("id", "track")])
            x.open("LineStyle"); x.leaf("color", Self.kmlColor((0, 128, 255), alpha: 1)); x.leaf("width", "3"); x.close()
            x.open("PolyStyle"); x.leaf("color", Self.kmlColor((0, 128, 255), alpha: 0.25)); x.close()
            x.close()
        }
        if hasWaypoints {
            x.open("Style", [("id", "waypoint")])
            x.open("IconStyle"); x.leaf("scale", "0.8")
            x.open("Icon"); x.leaf("href", "http://maps.google.com/mapfiles/kml/shapes/triangle.png"); x.close()
            x.close()
            x.close()
        }
        let used = Set(airspaces.map(AirspaceStyle.of))
        for style in AirspaceStyle.allCases where used.contains(style) {
            x.open("Style", [("id", style.styleID)])
            x.open("LineStyle"); x.leaf("color", Self.kmlColor(style.rgb, alpha: 1)); x.leaf("width", "2"); x.close()
            x.open("PolyStyle"); x.leaf("color", Self.kmlColor(style.rgb, alpha: airspaceFillOpacity)); x.close()
            x.close()
        }
    }

    // MARK: - Features

    private func writeExtendedData(_ x: inout FormatXMLWriter, _ pairs: [(String, String)]) {
        guard !pairs.isEmpty else { return }
        x.open("ExtendedData")
        for (k, v) in pairs {
            x.open("Data", [("name", k)])
            x.leaf("value", v)
            x.close()
        }
        x.close()
    }

    private func writeUserWaypoint(_ x: inout FormatXMLWriter, _ w: UserWaypoint) {
        x.open("Placemark")
        x.leaf("name", w.name)
        x.leaf("description", ifPresent: w.notes)
        x.leaf("styleUrl", "#waypoint")
        var data: [(String, String)] = [("id", w.id.uuidString)]
        if let e = w.elevationFt { data.append(("elevationFt", FormatText.number(e, maxDecimals: 1))) }
        writeExtendedData(&x, data)
        x.open("Point")
        x.leaf("coordinates", Self.tuple(w.coordinate, altitudeM: nil))
        x.close()
        x.close()
    }

    private func writeRoute(_ x: inout FormatXMLWriter, _ r: Route) {
        x.open("Folder")
        x.leaf("name", r.title)
        if let n = r.notes { x.leaf("description", n) }
        for wp in r.waypoints {
            x.open("Placemark")
            x.leaf("name", wp.label)
            if wp.name != wp.label { x.leaf("description", wp.name) }
            x.leaf("styleUrl", "#waypoint")
            var data: [(String, String)] = [("role", "route-waypoint"), ("kind", wp.kind.rawValue)]
            if let i = wp.identifier { data.append(("identifier", i)) }
            data.append(("name", wp.name))
            if let a = wp.legAltitudeFt { data.append(("legAltitudeFt", FormatText.number(a, maxDecimals: 0))) }
            if let e = wp.elevationFt { data.append(("elevationFt", FormatText.number(e, maxDecimals: 1))) }
            writeExtendedData(&x, data)
            x.open("Point")
            x.leaf("coordinates", Self.tuple(wp.coordinate, altitudeM: nil))
            x.close()
            x.close()
        }
        x.open("Placemark")
        x.leaf("name", r.title)
        x.leaf("description", String(format: "%.1f NM", r.totalDistanceNM))
        x.leaf("styleUrl", "#route")
        writeExtendedData(&x, [("role", "route"), ("cruiseAltitudeFt", FormatText.number(r.cruiseAltitudeFt, maxDecimals: 0))])
        x.open("LineString")
        x.leaf("tessellate", "1")
        let coords: [String]
        if routeAtPlannedAltitude {
            x.leaf("altitudeMode", "absolute")
            coords = r.waypoints.indices.map { i in
                let alt = i < r.waypoints.count - 1 ? r.altitude(forLegStartingAt: i)
                    : (r.waypoints[i].elevationFt ?? r.altitude(forLegStartingAt: max(0, i - 1)))
                return Self.tuple(r.waypoints[i].coordinate, altitudeM: UnitConversion.feetToMeters(alt))
            }
        } else {
            x.leaf("altitudeMode", "clampToGround")
            coords = r.waypoints.map { Self.tuple($0.coordinate, altitudeM: nil) }
        }
        x.leaf("coordinates", coords.joined(separator: " "))
        x.close()
        x.close()
        x.close()
    }

    private func writeTrack(_ x: inout FormatXMLWriter, _ t: RecordedTrack) {
        guard !t.points.isEmpty else { return }
        let name = t.name.isEmpty ? "Track" : t.name
        // Fill missing altitudes with the nearest earlier (or first known) value.
        let known = t.points.compactMap(\.altitudeFt)
        var lastAlt = known.first
        let altitudesFt: [Double?] = t.points.map { p in
            if let a = p.altitudeFt { lastAlt = a }
            return p.altitudeFt ?? lastAlt
        }
        let hasAltitude = !known.isEmpty

        x.open("Placemark")
        x.leaf("name", name)
        x.leaf("description", String(format: "%.1f NM", t.distanceNM)
            + (t.maxAltitudeFt.map { String(format: " · max %.0f ft", $0) } ?? ""))
        if let s = t.startedAt, let e = t.endedAt {
            x.open("TimeSpan"); x.leaf("begin", FormatText.isoString(s)); x.leaf("end", FormatText.isoString(e)); x.close()
        }
        x.leaf("styleUrl", "#track")
        writeExtendedData(&x, [("role", "track"), ("id", t.id.uuidString)])
        x.open("LineString")
        if hasAltitude {
            x.leaf("extrude", "1")
            x.leaf("altitudeMode", "absolute")
        } else {
            x.leaf("tessellate", "1")
            x.leaf("altitudeMode", "clampToGround")
        }
        let coords = zip(t.points, altitudesFt).map { p, alt in
            Self.tuple(p.coordinate, altitudeM: hasAltitude ? alt.map(UnitConversion.feetToMeters) ?? 0 : nil)
        }
        x.leaf("coordinates", coords.joined(separator: " "))
        x.close()
        x.close()

        if includeTimedTrack {
            x.open("Placemark")
            x.leaf("name", name + " (timed)")
            x.leaf("visibility", "0")
            x.leaf("styleUrl", "#track")
            writeExtendedData(&x, [("role", "timed-track"), ("id", t.id.uuidString)])
            x.open("gx:Track")
            x.leaf("altitudeMode", hasAltitude ? "absolute" : "clampToGround")
            for p in t.points { x.leaf("when", FormatText.isoString(p.timestamp)) }
            for (p, alt) in zip(t.points, altitudesFt) {
                let altM = hasAltitude ? FormatText.number(UnitConversion.feetToMeters(alt ?? 0), maxDecimals: 1) : "0"
                x.leaf("gx:coord", "\(Self.coord(p.coordinate.longitude)) \(Self.coord(p.coordinate.latitude)) \(altM)")
            }
            x.close()
            x.close()
        }
    }

    private func writeAirspace(_ x: inout FormatXMLWriter, _ a: Airspace) {
        let rings = a.polygons.map(closedRing).filter { $0.count >= 4 }
        guard !rings.isEmpty else { return }
        x.open("Placemark")
        x.leaf("name", a.title)
        x.leaf("description", Self.airspaceDescription(a))
        x.leaf("styleUrl", "#" + AirspaceStyle.of(a).styleID)
        var data: [(String, String)] = [
            ("id", a.id), ("name", a.name), ("class", a.airspaceClass.rawValue), ("type", a.type.rawValue),
            ("lower", OpenAirWriter.formatAltitude(a.lower)), ("upper", OpenAirWriter.formatAltitude(a.upper)),
            ("activation", a.activation.kind.rawValue),
        ]
        if let s = a.activation.schedule { data.append(("schedule", s)) }
        if let f = a.frequencies.first {
            data.append(("frequency", f.formatted))
            if let n = f.name { data.append(("station", n)) }
        }
        if let c = a.country { data.append(("country", c)) }
        writeExtendedData(&x, data)
        if rings.count > 1 { x.open("MultiGeometry") }
        for ring in rings {
            x.open("Polygon")
            x.leaf("tessellate", "1")
            x.leaf("altitudeMode", "clampToGround")
            x.open("outerBoundaryIs")
            x.open("LinearRing")
            x.leaf("coordinates", ring.map { Self.tuple($0, altitudeM: nil) }.joined(separator: " "))
            x.close()
            x.close()
            x.close()
        }
        if rings.count > 1 { x.close() }
        x.close()
    }

    static func airspaceDescription(_ a: Airspace) -> String {
        var lines = ["\(a.type.shortLabel) · class \(a.airspaceClass.rawValue)", "\(a.lower) – \(a.upper)"]
        for f in a.frequencies { lines.append([f.name, f.formatted].compactMap { $0 }.joined(separator: " ")) }
        if a.activation.needsActivationCheck {
            lines.append("Activation: " + (a.activation.schedule ?? a.activation.kind.rawValue))
        }
        if let r = a.remarks { lines.append(r) }
        return lines.joined(separator: "\n")
    }

    static func coord(_ v: Double) -> String { FormatText.number(v, maxDecimals: 7) }

    /// `lon,lat[,alt]` — KML axis order is longitude first.
    static func tuple(_ c: Coordinate, altitudeM: Double?) -> String {
        var s = coord(c.longitude) + "," + coord(c.latitude)
        if let a = altitudeM { s += "," + FormatText.number(a, maxDecimals: 1) }
        return s
    }
}
