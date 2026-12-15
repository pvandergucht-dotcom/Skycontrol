import Foundation
import Testing
@testable import SkyFormats
import SkyCore

@Suite struct KMLWriterTests {
    @Test func routeExportAndRoundTrip() throws {
        let route = BE.sampleRoute
        let text = KMLWriter().route(route)
        #expect(text.contains("<kml xmlns=\"http://www.opengis.net/kml/2.2\""))
        #expect(text.contains("<LineString>"))
        #expect(text.contains("<coordinates>4.4603,51.1894 4.6378,50.7503")) // lon,lat order
        #expect(text.contains("<color>ffff00ff</color>"))                     // magenta route line
        #expect(text.contains("<name>EBAW</name>"))

        let back = KMLParser().parse(text)
        #expect(!back.hasErrors)
        #expect(back.waypoints.isEmpty) // route waypoint placemarks are consumed by the route
        let r = try #require(back.routes.first)
        #expect(r.name == route.title)
        #expect(r.cruiseAltitudeFt == 2500)
        #expect(r.waypoints.map(\.kind) == route.waypoints.map(\.kind))
        #expect(r.waypoints.map(\.name) == route.waypoints.map(\.name))
        #expect(r.waypoints.map(\.identifier) == route.waypoints.map(\.identifier))
        #expect(r.waypoints[1].legAltitudeFt == 3500)
        #expect(r.notes == nil)
    }

    @Test func routeAtPlannedAltitude() {
        let text = KMLWriter(routeAtPlannedAltitude: true).route(BE.sampleRoute)
        #expect(text.contains("<altitudeMode>absolute</altitudeMode>"))
        #expect(text.contains("4.4603,51.1894,762")) // 2500 ft = 762 m
        #expect(text.contains("4.6378,50.7503,1066.8")) // leg altitude 3500 ft
    }

    @Test func trackExportAndRoundTrip() throws {
        let track = BE.sampleTrack
        let text = KMLWriter().track(track)
        #expect(text.contains("<extrude>1</extrude>"))
        #expect(text.contains("<altitudeMode>absolute</altitudeMode>"))
        #expect(text.contains(",18.9 ")) // 62 ft = 18.9 m
        #expect(text.contains("<gx:Track>"))
        #expect(text.contains("<TimeSpan>"))
        let back = KMLParser().parse(text)
        let t = try #require(back.tracks.first)
        #expect(back.tracks.count == 1)
        #expect(t.id == track.id)
        #expect(t.name == track.name)
        #expect(t.points.count == track.points.count)
        for (a, b) in zip(track.points, t.points) {
            #expect(a.timestamp == b.timestamp)
            #expect(approx(a.altitudeFt, b.altitudeFt ?? -1, 0.2))
            #expect(near(a.coordinate, b.coordinate, nm: 0.0001))
        }
        #expect(back.issues.contains { $0.severity == .info })

        // Without the timed copy the line is still imported, with a warning.
        let untimed = KMLParser(importDate: BE.t0).parse(KMLWriter(includeTimedTrack: false).track(track))
        #expect(untimed.tracks.first?.points.count == track.points.count)
        #expect(untimed.issues.contains { $0.severity == .warning })
    }

    @Test func trackWithoutAltitudeIsClamped() {
        var t = BE.sampleTrack
        for i in t.points.indices { t.points[i].altitudeFt = nil }
        let text = KMLWriter().track(t)
        #expect(text.contains("<altitudeMode>clampToGround</altitudeMode>"))
        #expect(!text.contains("<extrude>"))
        #expect(KMLWriter().track(RecordedTrack(name: "empty")).contains("<Document>"))
    }

    @Test func airspaceExportStylesAndRoundTrip() throws {
        let text = KMLWriter().airspaces(BE.sampleAirspaces)
        #expect(text.contains("<Style id=\"airspace-controlled\">"))
        #expect(text.contains("<Style id=\"airspace-special\">"))
        #expect(!text.contains("<Style id=\"airspace-military\">"))
        #expect(text.contains("<styleUrl>#airspace-special</styleUrl>"))
        #expect(text.contains("<name>ANTWERPEN CTR (D)</name>"))
        #expect(text.contains("<Polygon>"))
        let back = KMLParser().parse(text)
        #expect(!back.hasErrors)
        #expect(back.airspaces.count == 3)
        for (a, b) in zip(BE.sampleAirspaces, back.airspaces) {
            #expect(a.id == b.id && a.name == b.name)
            #expect(a.type == b.type && a.airspaceClass == b.airspaceClass)
            #expect(a.lower == b.lower && a.upper == b.upper)
            #expect(b.polygons[0].first == b.polygons[0].last)
            #expect(a.polygons[0].count == b.polygons[0].count)
        }
        #expect(back.airspaces[0].frequencies.first?.mhz == 119.705)
        #expect(back.airspaces[0].frequencies.first?.name == "Antwerpen Tower")
        #expect(back.airspaces[1].activation.kind == .unknown)
    }

    @Test func colours() {
        #expect(KMLWriter.kmlColor((255, 0, 0), alpha: 1) == "ff0000ff")
        #expect(KMLWriter.kmlColor((0, 80, 200), alpha: 0.5) == "80c85000")
        #expect(KMLWriter.kmlColor((300, -5, 16), alpha: 2) == "ff1000ff")
        let mil = Airspace(id: "m", name: "M", type: .militaryCTR, airspaceClass: .d, lower: .ground, upper: .feetMSL(2500), polygons: [])
        #expect(KMLWriter.AirspaceStyle.of(mil) == .military)
        var e = mil; e.type = .other; e.airspaceClass = .e
        #expect(KMLWriter.AirspaceStyle.of(e) == .classE)
    }

    @Test func combinedDocumentWithEscaping() throws {
        let w = UserWaypoint(name: "Château & <tower>", coordinate: BE.ebsp, elevationFt: 1581, notes: "Spa \"VRP\"", createdAt: BE.t0)
        let text = KMLWriter().document(name: "Mix", waypoints: [w], routes: [BE.sampleRoute], tracks: [BE.sampleTrack],
                                        airspaces: BE.sampleAirspaces)
        #expect(text.contains("Château &amp; &lt;tower&gt;"))
        let back = KMLParser().parse(text)
        #expect(back.documentName == "Mix")
        #expect(back.waypoints.count == 1 && back.routes.count == 1 && back.tracks.count == 1 && back.airspaces.count == 3)
        #expect(back.waypoints[0].id == w.id)
        #expect(back.waypoints[0].name == w.name)
        #expect(approx(back.waypoints[0].elevationFt, 1581, 0.01))
        #expect(back.waypoints[0].notes == "Spa \"VRP\"")
    }
}

@Suite struct KMLParserTests {
    let foreign = """
    <?xml version="1.0" encoding="UTF-8"?>
    <kml xmlns="http://www.opengis.net/kml/2.2">
    <Document><name>Club points</name>
      <Folder><name>VRPs</name>
        <Placemark><name>Ronse</name><description><![CDATA[<b>VRP</b> near the church&nbsp;tower]]></description>
          <Point><coordinates>3.6000,50.7450,120</coordinates></Point></Placemark>
        <Folder>
          <Placemark><name>Oudenaarde</name><Point><coordinates>
            3.6058, 50.8436
          </coordinates></Point></Placemark>
        </Folder>
      </Folder>
      <Placemark><name>Planned line</name>
        <LineString><coordinates>
          3.6000,50.7450,0
          3.6058,50.8436,0 3.2047,50.8172,0
        </coordinates></LineString>
      </Placemark>
      <Placemark><name>Multi</name>
        <MultiGeometry>
          <Point><coordinates>4.0,50.0</coordinates></Point>
          <LineString><coordinates>4.0,50.0 4.1,50.1 bad,data 4.2,50.2</coordinates></LineString>
        </MultiGeometry>
      </Placemark>
      <Placemark><name>Field boundary</name>
        <Polygon><outerBoundaryIs><LinearRing><coordinates>4,50 4.1,50 4.1,50.1 4,50</coordinates></LinearRing></outerBoundaryIs></Polygon>
      </Placemark>
      <Placemark><name>TMA with data</name>
        <ExtendedData><SchemaData><SimpleData name="class">C</SimpleData><SimpleData name="lower">1500ft MSL</SimpleData>
          <SimpleData name="upper">FL45</SimpleData></SchemaData></ExtendedData>
        <MultiGeometry>
          <Polygon><outerBoundaryIs><LinearRing><coordinates>4,50 4.1,50 4.1,50.1</coordinates></LinearRing></outerBoundaryIs>
            <innerBoundaryIs><LinearRing><coordinates>4.02,50.02 4.03,50.02 4.03,50.03</coordinates></LinearRing></innerBoundaryIs></Polygon>
          <Polygon><outerBoundaryIs><LinearRing><coordinates>5,50 5.1,50 5.1,50.1 5,50</coordinates></LinearRing></outerBoundaryIs></Polygon>
        </MultiGeometry>
      </Placemark>
      <Placemark><name>Nothing</name><Point><coordinates>x,y</coordinates></Point></Placemark>
    </Document></kml>
    """

    @Test func parsesForeignKML() throws {
        let r = KMLParser(importDate: BE.t0).parse(foreign)
        #expect(r.documentName == "Club points")
        #expect(r.waypoints.map(\.name) == ["Ronse", "Oudenaarde", "Multi"])
        #expect(r.waypoints[0].notes == "VRP near the church tower")
        #expect(approx(r.waypoints[0].elevationFt, 393.7, 0.1))
        #expect(near(r.waypoints[1].coordinate, Coordinate(50.8436, 3.6058)))

        #expect(r.routes.count == 2)
        let planned = r.routes[0]
        #expect(planned.name == "Planned line")
        #expect(planned.waypoints.map(\.name) == ["Ronse", "Oudenaarde", "50°49'N 003°12'E"])
        #expect(planned.waypoints.map(\.kind) == [.userWaypoint, .userWaypoint, .coordinate])
        #expect(r.routes[1].waypoints.count == 3) // invalid tuple skipped
        #expect(r.routes[1].waypoints[0].name == "Multi")

        #expect(r.airspaces.count == 1)
        let tma = r.airspaces[0]
        #expect(tma.name == "TMA with data")
        #expect(tma.airspaceClass == .c && tma.type == .tma)
        #expect(tma.polygons.count == 2)
        #expect(tma.polygons[0].first == tma.polygons[0].last)
        #expect(tma.source == "KML import")

        #expect(r.issues.contains { $0.message.contains("Field boundary") && $0.severity == .warning })
        #expect(r.issues.contains { $0.message.contains("holes") })
        #expect(r.issues.contains { $0.message.contains("Nothing") && $0.severity == .error })
    }

    @Test func coordinateTuples() {
        let t = KMLParser.coordinateTuples(" 4.1,50.1,10\n4.2 , 50.2  4.3,50.3,\t\n 200,50 4.4,95 junk ")
        #expect(t.count == 3)
        #expect(t[0].1 == 10 && t[1].1 == nil)
        #expect(t[1].0 == Coordinate(50.2, 4.2))
        #expect(KMLParser.coordinateTuples(nil).isEmpty)
        #expect(KMLParser.coordinateTuples("").isEmpty)
    }

    @Test func htmlStripping() {
        #expect(KMLParser.stripHTML("<p>Hello&nbsp;<b>world</b></p>") == "Hello world")
        #expect(KMLParser.stripHTML("plain") == "plain")
    }

    @Test func malformedAndUnsupported() {
        let kmz = KMLParser().parse(data: Data([0x50, 0x4B, 0x03, 0x04, 0, 0]))
        #expect(kmz.hasErrors && kmz.issues[0].message.contains("KMZ"))
        #expect(KMLParser().parse("<gpx/>").issues.first?.message.contains("Not a KML") == true)
        let truncated = KMLParser().parse("<kml><Document><Placemark><name>A</name><Point><coordinates>4,50</coordinates></Point></Placemark><Placemark>")
        #expect(truncated.waypoints.count == 1 && truncated.hasErrors)
        let empty = KMLParser().parse("<kml><Document/></kml>")
        #expect(empty.isEmpty && empty.issues.first?.severity == .warning)
        let shortLine = KMLParser().parse("<kml><Placemark><LineString><coordinates>4,50</coordinates></LineString></Placemark></kml>")
        #expect(shortLine.routes.isEmpty && shortLine.hasErrors)
        let model = KMLParser().parse("<Placemark><name>3D</name><Model/></Placemark>")
        #expect(model.issues.contains { $0.severity == .info })
    }

    @Test func gxTrackWithMismatchedCounts() throws {
        let text = """
        <kml xmlns:gx="http://www.google.com/kml/ext/2.2"><Placemark><name>T</name><gx:Track>
          <when>2026-05-01T10:00:00Z</when><when>2026-05-01T10:00:10Z</when><when>2026-05-01T10:00:20Z</when>
          <gx:coord>4.0 50.0 100</gx:coord><gx:coord>4.01 50.01 150</gx:coord>
        </gx:Track></Placemark></kml>
        """
        let r = KMLParser().parse(text)
        let t = try #require(r.tracks.first)
        #expect(t.points.count == 2)
        #expect(approx(t.points[1].altitudeFt, 492.13, 0.01))
        #expect(t.points[1].groundSpeedKt != nil)
        #expect(r.issues.contains { $0.message.contains("3 timestamps for 2 positions") })
    }

    @Test func resolverForLineVertices() throws {
        let text = """
        <kml><Placemark><name>EBKT</name><Point><coordinates>3.2047,50.8172</coordinates></Point></Placemark>
        <Placemark><name>Line</name><LineString><coordinates>3.2047,50.8172 3.5,50.9</coordinates></LineString></Placemark></kml>
        """
        let r = KMLParser().parse(text) { $0.identifier == "EBKT" ? BE.airport("EBKT", "Kortrijk", BE.ebkt) : nil }
        let route = try #require(r.routes.first)
        #expect(route.waypoints[0].kind == .airport && route.waypoints[0].identifier == "EBKT")
        #expect(route.waypoints[1].kind == .coordinate)
    }
}
