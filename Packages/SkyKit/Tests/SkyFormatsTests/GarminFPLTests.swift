import Foundation
import Testing
@testable import SkyFormats
import SkyCore

@Suite struct GarminFPLWriterTests {
    @Test func writesWaypointTableAndRoute() {
        let text = GarminFPLWriter(createdDate: BE.t0).write(BE.sampleRoute)
        #expect(text.hasPrefix("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<flight-plan xmlns=\"http://www8.garmin.com/xmlschemas/FlightPlan/v1\">"))
        #expect(text.contains("<created>2026-12-11T14:40:00Z</created>"))
        #expect(text.contains("""
              <identifier>EBAW</identifier>
              <type>AIRPORT</type>
              <country-code>EB</country-code>
              <lat>51.1894</lat>
              <lon>4.4603</lon>
              <comment>ANTWERP</comment>
        """))
        #expect(text.contains("<identifier>HUL</identifier>\n      <type>VOR</type>\n      <country-code></country-code>"))
        #expect(text.contains("<identifier>NINOVE</identifier>\n      <type>USER WAYPOINT</type>"))
        #expect(text.contains("<identifier>WPT01</identifier>"))
        #expect(text.contains("<comment>50 54 N 003 30 E</comment>"))
        #expect(text.contains("<route-name>ANTWERP TO KORTRIJK</route-name>"))
        #expect(text.contains("<flight-plan-index>1</flight-plan-index>"))
        #expect(text.contains("<waypoint-identifier>EBKT</waypoint-identifier>\n      <waypoint-type>AIRPORT</waypoint-type>\n      <waypoint-country-code>EB</waypoint-country-code>"))
        #expect(text.components(separatedBy: "<route-point>").count == 6)
    }

    @Test func roundTrip() throws {
        let route = BE.sampleRoute
        let back = GarminFPLParser().parse(GarminFPLWriter().write(route))
        #expect(!back.hasErrors)
        #expect(back.waypoints.isEmpty)
        let r = try #require(back.routes.first)
        #expect(r.name == "ANTWERP TO KORTRIJK")
        #expect(r.waypoints.map(\.kind) == [.airport, .navaid, .userWaypoint, .userWaypoint, .airport])
        #expect(r.waypoints.map(\.label) == ["EBAW", "HUL", "Ninove Bridge", "50 54 N 003 30 E", "EBKT"])
        #expect(r.waypoints[0].name == "Antwerp")
        for (a, b) in zip(route.waypoints, r.waypoints) { #expect(near(a.coordinate, b.coordinate, nm: 0.001)) }
    }

    @Test func identifiersAreSanitisedAndUnique() throws {
        let route = Route(name: "Liège loop", waypoints: [
            BE.airport("EBLG", "Liège", BE.eblg),
            RouteWaypoint(name: "Château d'Aigremont", kind: .userWaypoint, coordinate: Coordinate(50.60, 5.45)),
            RouteWaypoint(name: "Château de Jehay", kind: .userWaypoint, coordinate: Coordinate(50.58, 5.32)),
            RouteWaypoint(name: "Château d'Aigremont", kind: .userWaypoint, coordinate: Coordinate(50.60, 5.45)),
            RouteWaypoint(name: "VRP Ε!", kind: .reportingPoint, coordinate: Coordinate(50.7, 5.5)),
            RouteWaypoint(name: "Ultralight field", identifier: nil, kind: .airport, coordinate: Coordinate(50.75, 5.6)),
            BE.airport("EBLG", "Liège", BE.eblg),
        ])
        let text = GarminFPLWriter().write(route)
        #expect(text.contains("<identifier>CHATEA</identifier>"))
        #expect(text.contains("<identifier>CHATE1</identifier>"))
        #expect(text.contains("<identifier>VRP</identifier>"))
        #expect(text.contains("<identifier>ULTRAL</identifier>"))
        #expect(text.contains("<comment>CHATEAU D AIGREMONT</comment>"))
        #expect(text.contains("<route-name>LIEGE LOOP</route-name>"))
        // Each table entry once, route points as listed.
        #expect(text.components(separatedBy: "<identifier>EBLG</identifier>").count == 2)
        #expect(text.components(separatedBy: "<identifier>CHATEA</identifier>").count == 2)
        #expect(text.components(separatedBy: "<route-point>").count == 8)
        let back = GarminFPLParser().parse(text)
        let r = try #require(back.routes.first)
        #expect(r.waypoints.count == 7)
        #expect(near(r.waypoints[1].coordinate, Coordinate(50.60, 5.45)))
        #expect(near(r.waypoints[2].coordinate, Coordinate(50.58, 5.32)))
        #expect(near(r.waypoints[3].coordinate, Coordinate(50.60, 5.45)))
    }

    @Test func describeOverridesAndHelpers() {
        let route = Route(waypoints: [BE.airport("EBOS", "Ostend", BE.ebos), BE.navaid("OO", "Ostend NDB", Coordinate(51.2, 2.9))])
        let text = GarminFPLWriter().write(route) { wp in
            wp.identifier == "OO" ? .init(type: .ndb, countryCode: GarminFPLWriter.icaoRegionPrefix(forCountry: "BE") ?? "") : nil
        }
        #expect(text.contains("<identifier>OO</identifier>\n      <type>NDB</type>\n      <country-code>EB</country-code>"))
        #expect(GarminFPLWriter.defaultInfo(for: BE.navaid("OO", "Ostend NDB", BE.ebos)).type == .ndb)
        #expect(GarminFPLWriter.sanitizedIdentifier("Kiewit-Hasselt", maxLength: 6) == "KIEWIT")
        #expect(GarminFPLWriter.sanitizedIdentifier("ébène") == "EBENE")
        #expect(GarminFPLWriter.sanitizedComment("  Spa — la Sauvenière!! airfield with long name  ") == "SPA LA SAUVENIERE AIRFIEL")
        #expect(GarminFPLWriter.icaoRegionPrefix(forCountry: "lu") == "EL")
        #expect(GarminFPLWriter.icaoRegionPrefix(forCountry: "XX") == nil)
        #expect(GarminFPLWaypointType(fplText: "user waypoint") == .userWaypoint)
        #expect(GarminFPLWaypointType(fplText: "INT-VRP") == .intersection)
        #expect(GarminFPLWaypointType(fplText: "SPACEPORT") == nil)
        #expect(GarminFPLWriter().data(Route()).count > 50)
    }
}

@Suite struct GarminFPLParserTests {
    let foreign = """
    <?xml version="1.0" encoding="utf-8"?>
    <flight-plan xmlns="http://www8.garmin.com/xmlschemas/FlightPlan/v1">
      <created>20261201T10:00:00Z</created>
      <waypoint-table>
        <waypoint><identifier>EBCI</identifier><type>AIRPORT</type><country-code>EB</country-code>
          <lat>50.459200</lat><lon>4.453800</lon><comment>CHARLEROI</comment></waypoint>
        <waypoint><identifier>CIV</identifier><type>VOR</type><country-code>EB</country-code>
          <lat>50.5747</lat><lon>3.8317</lon><comment>CHIEVRES</comment></waypoint>
        <waypoint><identifier>KOK</identifier><type>NDB</type><country-code>EB</country-code>
          <lat>51.0944</lat><lon>2.6528</lon></waypoint>
        <waypoint><identifier>ROUSY</identifier><type>INT</type><country-code>EB</country-code>
          <lat>50.6</lat><lon>3.5</lon></waypoint>
        <waypoint><identifier>MYWPT</identifier><type>USER WAYPOINT</type><country-code></country-code>
          <lat>50.7</lat><lon>3.2</lon><comment>LAKE</comment></waypoint>
        <waypoint><identifier>SPARE</identifier><type>USER WAYPOINT</type><country-code></country-code>
          <lat>50.1</lat><lon>4.1</lon></waypoint>
        <waypoint><identifier>BROKEN</identifier><type>USER WAYPOINT</type><lat>abc</lat><lon>4.1</lon></waypoint>
        <waypoint><identifier>ODD</identifier><type>SPACEPORT</type><lat>50.2</lat><lon>4.2</lon></waypoint>
      </waypoint-table>
      <route>
        <route-name>EBCI EBOS</route-name>
        <flight-plan-index>1</flight-plan-index>
        <route-point><waypoint-identifier>EBCI</waypoint-identifier><waypoint-type>AIRPORT</waypoint-type><waypoint-country-code>EB</waypoint-country-code></route-point>
        <route-point><waypoint-identifier>CIV</waypoint-identifier><waypoint-type>VOR</waypoint-type><waypoint-country-code>EB</waypoint-country-code></route-point>
        <route-point><waypoint-identifier>ROUSY</waypoint-identifier><waypoint-type>INT</waypoint-type><waypoint-country-code>EB</waypoint-country-code></route-point>
        <route-point><waypoint-identifier>MYWPT</waypoint-identifier><waypoint-type>USER WAYPOINT</waypoint-type><waypoint-country-code/></route-point>
        <route-point><waypoint-identifier>KOK</waypoint-identifier><waypoint-type>NDB</waypoint-type><waypoint-country-code>EB</waypoint-country-code></route-point>
        <route-point><waypoint-identifier>EBOS</waypoint-identifier><waypoint-type>AIRPORT</waypoint-type><waypoint-country-code>EB</waypoint-country-code></route-point>
      </route>
    </flight-plan>
    """

    @Test func parsesForeignPlan() throws {
        let r = GarminFPLParser(importDate: BE.t0).parse(foreign)
        #expect(r.fileType == .garminFPL)
        #expect(r.documentName == "EBCI EBOS")
        let route = try #require(r.routes.first)
        #expect(route.waypoints.map(\.label) == ["EBCI", "CIV", "ROUSY", "Lake", "KOK"])
        #expect(route.waypoints.map(\.kind) == [.airport, .navaid, .reportingPoint, .userWaypoint, .navaid])
        #expect(route.waypoints[0].name == "Charleroi")
        #expect(route.waypoints[3].notes == "Garmin identifier MYWPT")
        // EBOS is not in the table; BROKEN has no position; ODD has an unknown type.
        #expect(r.issues.contains { $0.severity == .error && $0.message.contains("'EBOS' is not in the waypoint table") })
        #expect(r.issues.contains { $0.severity == .error && $0.message.contains("'BROKEN'") })
        #expect(r.issues.contains { $0.severity == .warning && $0.message.contains("SPACEPORT") })
        // Unused entries are kept as user waypoints.
        #expect(r.waypoints.map(\.name) == ["SPARE", "ODD"])
        #expect(r.waypoints[0].notes == "Garmin user waypoint SPARE")
        #expect(r.waypoints[0].createdAt == BE.t0)
    }

    @Test func resolverReplacesDatabasePoints() throws {
        let r = GarminFPLParser().parse(foreign) { lookup in
            lookup.identifier == "CIV" && lookup.typeHint == "VOR" ? BE.navaid("CIV", "Chièvres", BE.civ) : nil
        }
        let route = try #require(r.routes.first)
        #expect(route.waypoints[1].name == "Chièvres")
        #expect(route.waypoints[1].referenceID == "nav-CIV")
    }

    @Test func malformed() {
        #expect(GarminFPLParser().parse("<gpx/>").issues.first?.message.contains("Not a Garmin flight plan") == true)
        #expect(GarminFPLParser().parse(data: Data()).hasErrors)
        let noRoute = GarminFPLParser().parse("""
        <flight-plan><waypoint-table><waypoint><identifier>A</identifier><lat>50</lat><lon>4</lon></waypoint></waypoint-table></flight-plan>
        """)
        #expect(noRoute.routes.isEmpty && noRoute.waypoints.count == 1)
        #expect(noRoute.issues.contains { $0.message.contains("no <route>") })
        let emptyRoute = GarminFPLParser().parse("<flight-plan><route><route-point/></route></flight-plan>")
        #expect(emptyRoute.routes.isEmpty && emptyRoute.hasErrors)
        let noIdent = GarminFPLParser().parse("<flight-plan><waypoint-table><waypoint><lat>50</lat></waypoint></waypoint-table></flight-plan>")
        #expect(noIdent.issues.contains { $0.message.contains("no identifier") })
    }
}
