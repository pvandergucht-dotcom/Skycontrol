import Foundation
import Testing
@testable import SkyFormats
import SkyCore

@Suite struct GPXParserTests {
    let foreign = """
    <?xml version="1.0" encoding="UTF-8"?>
    <gpx version="1.1" creator="Some EFB" xmlns="http://www.topografix.com/GPX/1/1"
         xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v2">
      <metadata><name>Belgian trip</name></metadata>
      <wpt lat="50.9486" lon="4.3925">
        <ele>19</ele>
        <time>2026-06-01T08:00:00Z</time>
        <name>Grimbergen</name>
        <desc>EBGB &amp; surroundings</desc>
        <cmt>PPR</cmt>
      </wpt>
      <wpt lat="51.1989" lon="2.8622"><name>Ostend</name></wpt>
      <wpt lat="91" lon="2.8622"><name>Broken</name></wpt>
      <rte>
        <name>EBGB-EBOS</name>
        <rtept lat="50.9486" lon="4.3925"><name>EBGB</name></rtept>
        <rtept lat="51.0" lon="3.8"/>
        <rtept lat="51.1989" lon="2.8622"><ele>4</ele><name>EBOS</name></rtept>
      </rte>
      <trk>
        <name>Morning flight</name>
        <trkseg>
          <trkpt lat="50.9486" lon="4.3925"><ele>19.0</ele><time>2026-06-01T08:10:00Z</time></trkpt>
          <trkpt lat="50.9500" lon="4.3950"><ele>60.5</ele><time>2026-06-01T08:10:05.500Z</time>
            <extensions><gpxtpx:TrackPointExtension><gpxtpx:speed>41.2</gpxtpx:speed><gpxtpx:course>47</gpxtpx:course></gpxtpx:TrackPointExtension></extensions>
          </trkpt>
        </trkseg>
        <trkseg>
          <trkpt lat="50.9600" lon="4.4100"><ele>300</ele><time>2026-06-01T10:10:30+02:00</time></trkpt>
        </trkseg>
      </trk>
    </gpx>
    """

    @Test func parsesWaypointsRoutesTracks() throws {
        let r = GPXParser(importDate: BE.t0).parse(foreign)
        #expect(r.fileType == .gpx)
        #expect(r.documentName == "Belgian trip")
        #expect(r.waypoints.count == 2)
        let ebgb = r.waypoints[0]
        #expect(ebgb.name == "Grimbergen")
        #expect(approx(ebgb.elevationFt, 62.34, 0.01))
        #expect(ebgb.notes == "EBGB & surroundings\nPPR")
        #expect(ebgb.createdAt == FormatText.parseISODate("2026-06-01T08:00:00Z"))
        #expect(r.waypoints[1].createdAt == BE.t0)
        #expect(r.issues.contains { $0.severity == .error && $0.message.contains("Waypoint 3") })

        let route = try #require(r.routes.first)
        #expect(route.name == "EBGB-EBOS")
        #expect(route.waypoints.map(\.kind) == [.userWaypoint, .coordinate, .userWaypoint])
        #expect(route.waypoints[1].name == "51°00'N 003°48'E")
        #expect(approx(route.waypoints[2].elevationFt, 13.12, 0.01))

        let track = try #require(r.tracks.first)
        #expect(track.name == "Morning flight")
        #expect(track.points.count == 3) // segments concatenated
        #expect(approx(track.points[1].groundSpeedKt, 80.09, 0.01))   // 41.2 m/s
        #expect(track.points[1].trackTrue == 47)
        #expect(approx(track.points[1].timestamp.timeIntervalSince(track.points[0].timestamp), 5.5))
        // +02:00 offset → 08:10:30Z
        #expect(approx(track.points[2].timestamp.timeIntervalSince(track.points[0].timestamp), 30))
        #expect(approx(track.points[2].altitudeFt, 984.25, 0.01))
        // Derived kinematics for the last point.
        #expect(track.points[2].groundSpeedKt != nil && track.points[2].verticalSpeedFpm != nil)
        #expect(track.points.allSatisfy { $0.source == .replay })
    }

    @Test func resolverTurnsNamesIntoDatabaseObjects() throws {
        let r = GPXParser().parse(foreign) { lookup in
            switch lookup.identifier {
            case "EBGB": return BE.airport("EBGB", "Grimbergen", BE.ebgb)
            case "EBOS": return BE.airport("EBOS", "Ostend-Bruges", BE.ebos)
            default: return nil
            }
        }
        let route = try #require(r.routes.first)
        #expect(route.waypoints.map(\.kind) == [.airport, .coordinate, .airport])
        #expect(route.waypoints[2].identifier == "EBOS")
    }

    @Test func gpx10SpeedAndCourseAndPrefixedElements() throws {
        let gpx10 = """
        <gpx version="1.0" xmlns="http://www.topografix.com/GPX/1/0"><name>Old</name>
        <trk><trkseg>
        <trkpt lat="50.0" lon="4.0"><time>2026-01-01T00:00:00Z</time><speed>51.44</speed><course>270</course></trkpt>
        </trkseg></trk></gpx>
        """
        let r = GPXParser().parse(gpx10)
        #expect(r.documentName == "Old")
        let p = try #require(r.tracks.first?.points.first)
        #expect(approx(p.groundSpeedKt, 100, 0.01))
        #expect(p.trackTrue == 270)

        let prefixed = """
        <g:gpx xmlns:g="http://www.topografix.com/GPX/1/1" version="1.1">
          <g:wpt lat="50.5" lon="4.5"><g:name>Prefixed</g:name></g:wpt>
        </g:gpx>
        """
        #expect(GPXParser().parse(prefixed).waypoints.first?.name == "Prefixed")
    }

    @Test func untimedTrackPointsAreKeptWithWarning() throws {
        let text = """
        <gpx version="1.1"><trk><trkseg>
        <trkpt lat="50.0" lon="4.0"><time>2026-01-01T00:00:00Z</time></trkpt>
        <trkpt lat="50.01" lon="4.0"/>
        <trkpt lat="bad" lon="4.0"/>
        </trkseg></trk></gpx>
        """
        let r = GPXParser().parse(text)
        let t = try #require(r.tracks.first)
        #expect(t.points.count == 2)
        #expect(t.points[1].timestamp == t.points[0].timestamp)
        #expect(r.issues.contains { $0.severity == .warning && $0.message.contains("without time") })
        #expect(r.issues.contains { $0.severity == .error && $0.message.contains("1 point(s)") })
    }

    @Test func malformedInputs() {
        let truncated = """
        <?xml version="1.0"?>
        <gpx version="1.1">
          <wpt lat="50.5" lon="4.5"><name>Kept</name></wpt>
          <wpt lat="50.6" lon="4.6"><name>Cut off
        """
        let r = GPXParser().parse(truncated)
        #expect(r.waypoints.first?.name == "Kept")
        #expect(r.issues.contains { $0.severity == .error && $0.message.contains("Malformed XML") })

        let notGPX = GPXParser().parse("<kml><Document/></kml>")
        #expect(notGPX.isEmpty && notGPX.issues.first?.message.contains("Not a GPX file") == true)

        let empty = GPXParser().parse(data: Data())
        #expect(empty.isEmpty && empty.hasErrors)

        let garbage = GPXParser().parse("this is not xml at all")
        #expect(garbage.isEmpty && garbage.hasErrors)

        let nothing = GPXParser().parse("<gpx version=\"1.1\"></gpx>")
        #expect(nothing.isEmpty && nothing.issues.first?.severity == .warning)

        let emptyRoute = GPXParser().parse("<gpx><rte><name>Empty</name></rte><trk><trkseg/></trk></gpx>")
        #expect(emptyRoute.routes.isEmpty && emptyRoute.tracks.isEmpty)
        #expect(emptyRoute.issues.filter { $0.severity == .error }.count == 2)
    }

    @Test func doesNotResolveExternalEntities() {
        let xxe = """
        <?xml version="1.0"?>
        <!DOCTYPE gpx [<!ENTITY xxe SYSTEM "file:///etc/passwd">]>
        <gpx version="1.1"><wpt lat="50" lon="4"><name>&xxe;</name></wpt></gpx>
        """
        let r = GPXParser().parse(xxe)
        #expect(!(r.waypoints.first?.name.contains("root") ?? false))
    }
}

@Suite struct GPXWriterTests {
    let writer = GPXWriter(exportDate: nil)

    @Test func routeRoundTrip() throws {
        let route = BE.sampleRoute
        let text = writer.route(route)
        #expect(text.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"SkyControl\""))
        #expect(text.contains("xmlns=\"http://www.topografix.com/GPX/1/1\""))
        #expect(text.contains("<rtept lat=\"51.1894\" lon=\"4.4603\">"))
        #expect(text.contains("<name>EBAW</name>"))
        #expect(text.contains("<desc>Antwerp</desc>"))
        #expect(text.contains("<type>airport</type>"))
        #expect(text.contains("<sky:legAltitudeFt>3500</sky:legAltitudeFt>"))

        let back = GPXParser().parse(text)
        #expect(!back.hasErrors)
        let r = try #require(back.routes.first)
        #expect(r.name == route.title)
        #expect(r.cruiseAltitudeFt == 2500)
        #expect(r.waypoints.count == route.waypoints.count)
        for (a, b) in zip(route.waypoints, r.waypoints) {
            #expect(a.kind == b.kind)
            #expect(a.name == b.name)
            #expect(a.identifier == b.identifier)
            #expect(a.legAltitudeFt == b.legAltitudeFt)
            #expect(approx(a.coordinate.latitude, b.coordinate.latitude, 1e-7))
            #expect(approx(a.coordinate.longitude, b.coordinate.longitude, 1e-7))
        }
        #expect(approx(r.waypoints[0].elevationFt, 39, 0.2))
    }

    @Test func waypointsAreEscaped() throws {
        let tricky = [
            UserWaypoint(name: "Liège <VRP> & \"Ourthe\" 'bridge'", coordinate: Coordinate(50.6, 5.57), elevationFt: 600,
                         notes: "Line 1\nLine 2 \u{0001}control", createdAt: BE.t0),
            UserWaypoint(name: "Spa", coordinate: BE.ebsp, createdAt: BE.t0),
        ]
        let text = writer.waypoints(tricky, name: "VRPs")
        #expect(text.contains("&lt;VRP&gt; &amp; \"Ourthe\""))
        #expect(!text.contains("\u{0001}"))
        let back = GPXParser().parse(text)
        #expect(!back.hasErrors)
        #expect(back.documentName == "VRPs")
        #expect(back.waypoints.map(\.name) == tricky.map(\.name))
        #expect(back.waypoints[0].notes == "Line 1\nLine 2 control")
        #expect(back.waypoints[0].createdAt == BE.t0)
        #expect(approx(back.waypoints[0].elevationFt, 600, 0.2))
        #expect(back.waypoints[1].elevationFt == nil)
    }

    @Test func trackRoundTrip() throws {
        let track = BE.sampleTrack
        let text = GPXWriter(exportDate: BE.t0).track(track)
        #expect(text.contains("<time>2026-12-11T14:40:00Z</time>"))
        #expect(text.contains("<gpxtpx:speed>46.3</gpxtpx:speed>"))
        #expect(text.contains("<bounds "))
        let back = GPXParser().parse(text)
        let t = try #require(back.tracks.first)
        #expect(t.name == track.name)
        #expect(t.points.count == track.points.count)
        for (a, b) in zip(track.points, t.points) {
            #expect(a.timestamp == b.timestamp)
            #expect(approx(a.altitudeFt, b.altitudeFt ?? -1, 0.2))
            #expect(approx(a.groundSpeedKt, b.groundSpeedKt ?? -1, 0.1))
            #expect(approx(a.trackTrue, b.trackTrue ?? -1, 0.05))
            #expect(near(a.coordinate, b.coordinate, nm: 0.0001))
        }
        let plain = GPXWriter(includeTrackKinematics: false, exportDate: nil).track(track)
        #expect(!plain.contains("TrackPointExtension>"))
    }

    @Test func combinedDocumentAndEmptyCases() throws {
        let text = writer.document(name: "All", waypoints: [UserWaypoint(name: "A", coordinate: BE.ebzh, createdAt: BE.t0)],
                                   routes: [BE.sampleRoute], tracks: [BE.sampleTrack])
        let back = GPXParser().parse(text)
        #expect(back.waypoints.count == 1 && back.routes.count == 1 && back.tracks.count == 1)
        // Schema order: wpt before rte before trk.
        let w = try #require(text.range(of: "<wpt")), r = try #require(text.range(of: "<rte>")), t = try #require(text.range(of: "<trk>"))
        #expect(w.lowerBound < r.lowerBound && r.lowerBound < t.lowerBound)

        let empty = writer.document()
        #expect(empty.contains("<gpx") && !empty.contains("<metadata>"))
        #expect(GPXParser().parse(empty).routes.isEmpty)
        #expect(writer.data(routes: [BE.sampleRoute]).count > 100)
    }
}
