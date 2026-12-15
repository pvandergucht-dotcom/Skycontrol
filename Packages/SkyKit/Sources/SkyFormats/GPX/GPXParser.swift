import Foundation
import SkyCore

/// Namespaces used by SkyControl's GPX files.
enum GPXNamespace {
    static let gpx11 = "http://www.topografix.com/GPX/1/1"
    static let schemaLocation = "http://www.topografix.com/GPX/1/1 http://www.topografix.com/GPX/1/1/gpx.xsd"
    static let xsi = "http://www.w3.org/2001/XMLSchema-instance"
    /// Garmin TrackPointExtension v2 (carries `speed` in m/s and `course` in degrees).
    static let trackPointExtension = "http://www.garmin.com/xmlschemas/TrackPointExtension/v2"
    /// SkyControl's own extension namespace (leg and cruise altitudes). Readers that do not know it ignore it.
    static let skyControl = "urn:be.skycontrol:gpx:v1"
}

/// Reads GPX 1.1 (and 1.0) files: waypoints (`wpt` → `UserWaypoint`), routes (`rte`/`rtept` → `Route`)
/// and tracks (`trk`/`trkseg`/`trkpt` → `RecordedTrack`). Elevations are converted from metres to feet.
///
/// Route points become `.userWaypoint` (named) or `.coordinate` (unnamed) waypoints unless the optional
/// resolver maps them to database objects, or the file was written by SkyControl (its `<type>` holds the
/// `RouteWaypoint.Kind`).
public struct GPXParser: Sendable {
    /// Creation date for waypoints without `<time>` (and timestamp of untimed track points when nothing better exists).
    public var importDate: Date
    /// Fill missing ground speed, track and vertical speed of track points from consecutive positions.
    public var deriveMissingKinematics: Bool

    public init(importDate: Date = Date(), deriveMissingKinematics: Bool = true) {
        self.importDate = importDate
        self.deriveMissingKinematics = deriveMissingKinematics
    }

    /// Parses GPX text.
    public func parse(_ text: String, resolver: InterchangeResolver? = nil) -> InterchangeImportResult {
        parse(data: Data(text.utf8), resolver: resolver)
    }

    /// Parses GPX bytes.
    public func parse(data: Data, resolver: InterchangeResolver? = nil) -> InterchangeImportResult {
        var result = InterchangeImportResult(fileType: .gpx)
        let doc = FormatXMLReader.parse(data)
        if let message = doc.errorMessage {
            result.issues.append(.error(message + " — data after this point is lost", line: doc.errorLine))
        }
        guard let root = doc.root else {
            if doc.errorMessage == nil { result.issues.append(.error("Empty file")) }
            return result
        }
        guard root.key == "gpx" else {
            result.issues.append(.error("Not a GPX file (root element <\(root.name)>)", line: root.line))
            return result
        }
        result.documentName = root.child("metadata")?.childText("name") ?? root.childText("name")

        for (i, wpt) in root.children("wpt").enumerated() {
            if let w = userWaypoint(wpt, index: i + 1, issues: &result.issues) { result.waypoints.append(w) }
        }
        for (i, rte) in root.children("rte").enumerated() {
            if let r = route(rte, index: i + 1, resolver: resolver, issues: &result.issues) { result.routes.append(r) }
        }
        for (i, trk) in root.children("trk").enumerated() {
            if let t = track(trk, index: i + 1, issues: &result.issues) { result.tracks.append(t) }
        }
        if result.isEmpty && !result.hasErrors {
            result.issues.append(.warning("The GPX file contains no waypoints, routes or tracks"))
        }
        return result
    }

    // MARK: - Elements

    static func coordinate(of e: FormatXMLElement) -> Coordinate? {
        guard let lat = FormatText.double(e.attribute("lat")), let lon = FormatText.double(e.attribute("lon")) else { return nil }
        let c = Coordinate(latitude: lat, longitude: lon)
        return c.isValid ? c : nil
    }

    static func elevationFt(of e: FormatXMLElement) -> Double? {
        FormatText.double(e.childText("ele")).map(UnitConversion.metersToFeet)
    }

    private func userWaypoint(_ e: FormatXMLElement, index: Int, issues: inout [InterchangeIssue]) -> UserWaypoint? {
        guard let c = Self.coordinate(of: e) else {
            issues.append(.error("Waypoint \(index) has no valid lat/lon — skipped", line: e.line))
            return nil
        }
        let name = e.childText("name") ?? FormatText.coordinateLabel(c)
        let notes = [e.childText("desc"), e.childText("cmt")].compactMap { $0 }
        let uniqueNotes = notes.count == 2 && notes[0] == notes[1] ? [notes[0]] : notes
        return UserWaypoint(name: name, coordinate: c, elevationFt: Self.elevationFt(of: e),
                            notes: uniqueNotes.isEmpty ? nil : uniqueNotes.joined(separator: "\n"),
                            createdAt: FormatText.parseISODate(e.childText("time")) ?? importDate)
    }

    private func route(_ e: FormatXMLElement, index: Int, resolver: InterchangeResolver?,
                       issues: inout [InterchangeIssue]) -> Route? {
        var waypoints: [RouteWaypoint] = []
        for (i, pt) in e.children("rtept").enumerated() {
            guard let c = Self.coordinate(of: pt) else {
                issues.append(.error("Route point \(i + 1) of route \(index) has no valid lat/lon — skipped", line: pt.line))
                continue
            }
            let name = pt.childText("name")
            let typeText = pt.childText("type")
            let legAltitude = FormatText.double(pt.child("extensions")?.firstDescendant("legAltitudeFt")?.trimmedText)
            if let resolver, let n = name,
               var resolved = resolver(InterchangeLookup(identifier: n.uppercased(), coordinate: c,
                                                         previousCoordinate: waypoints.last?.coordinate, typeHint: typeText)) {
                resolved.legAltitudeFt = resolved.legAltitudeFt ?? legAltitude
                waypoints.append(resolved)
                continue
            }
            var wp: RouteWaypoint
            if let kindText = typeText, let kind = RouteWaypoint.Kind(rawValue: kindText), let n = name {
                // Written by SkyControl: <name> holds the label, <desc> the full name.
                let hasIdent = kind == .airport || kind == .navaid || kind == .reportingPoint
                wp = RouteWaypoint(name: pt.childText("desc") ?? n, identifier: hasIdent ? n : nil, kind: kind, coordinate: c)
            } else if let n = name {
                wp = RouteWaypoint(name: n, kind: .userWaypoint, coordinate: c, notes: pt.childText("desc"))
            } else {
                wp = RouteWaypoint(name: FormatText.coordinateLabel(c), kind: .coordinate, coordinate: c)
            }
            wp.elevationFt = Self.elevationFt(of: pt)
            wp.legAltitudeFt = legAltitude
            waypoints.append(wp)
        }
        let name = e.childText("name") ?? ""
        if waypoints.isEmpty {
            issues.append(.error("Route \(index)\(name.isEmpty ? "" : " '\(name)'") has no points — skipped", line: e.line))
            return nil
        }
        if waypoints.count == 1 {
            issues.append(.warning("Route \(index)\(name.isEmpty ? "" : " '\(name)'") has a single point", line: e.line))
        }
        var route = Route(name: name, waypoints: waypoints, notes: e.childText("desc"))
        if let cruise = FormatText.double(e.child("extensions")?.firstDescendant("cruiseAltitudeFt")?.trimmedText) {
            route.cruiseAltitudeFt = cruise
        }
        return route
    }

    private func track(_ e: FormatXMLElement, index: Int, issues: inout [InterchangeIssue]) -> RecordedTrack? {
        var fixes: [PositionFix] = []
        var invalid = 0, untimed = 0
        var segments = e.children("trkseg")
        if segments.isEmpty, !e.children("trkpt").isEmpty { segments = [e] } // lenient: points directly under <trk>
        for seg in segments {
            for pt in seg.children("trkpt") {
                guard let c = Self.coordinate(of: pt) else { invalid += 1; continue }
                let time = FormatText.parseISODate(pt.childText("time"))
                if time == nil { untimed += 1 }
                let speedMps = FormatText.double(pt.firstDescendant("speed")?.trimmedText)
                let course = FormatText.double(pt.firstDescendant("course")?.trimmedText)
                    ?? FormatText.double(pt.firstDescendant("bearing")?.trimmedText)
                fixes.append(PositionFix(timestamp: time ?? fixes.last?.timestamp ?? importDate, coordinate: c,
                                         altitudeFt: Self.elevationFt(of: pt),
                                         groundSpeedKt: speedMps.map(UnitConversion.mpsToKt),
                                         trackTrue: course.map(Geodesy.normalize), source: .replay))
            }
        }
        let name = e.childText("name") ?? ""
        let label = "Track \(index)\(name.isEmpty ? "" : " '\(name)'")"
        if invalid > 0 { issues.append(.error("\(label): \(invalid) point(s) without valid lat/lon skipped", line: e.line)) }
        if untimed > 0 {
            issues.append(.warning("\(label): \(untimed) point(s) without time — previous time used", line: e.line))
        }
        guard !fixes.isEmpty else {
            issues.append(.error("\(label) has no points — skipped", line: e.line))
            return nil
        }
        if deriveMissingKinematics { Self.deriveKinematics(&fixes) }
        return RecordedTrack(name: name, points: fixes)
    }

    /// Fills missing ground speed, track and vertical speed from the previous fix (backward differences).
    static func deriveKinematics(_ fixes: inout [PositionFix]) {
        guard fixes.count >= 2 else { return }
        for i in 1..<fixes.count {
            let a = fixes[i - 1], b = fixes[i]
            let dt = b.timestamp.timeIntervalSince(a.timestamp)
            guard dt > 0 else { continue }
            let d = Geodesy.distanceNM(a.coordinate, b.coordinate)
            if fixes[i].groundSpeedKt == nil { fixes[i].groundSpeedKt = d / dt * 3600 }
            if fixes[i].trackTrue == nil, d > 0.002 { fixes[i].trackTrue = Geodesy.initialBearing(a.coordinate, b.coordinate) }
            if fixes[i].verticalSpeedFpm == nil, let za = a.altitudeFt, let zb = b.altitudeFt {
                fixes[i].verticalSpeedFpm = (zb - za) / dt * 60
            }
        }
    }
}
