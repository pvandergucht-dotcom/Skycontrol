import Foundation
import Testing
@testable import SkyFormats
import SkyCore

@Suite struct WaypointCSVParserTests {
    let parser = WaypointCSVParser(importDate: BE.t0)

    @Test func commaFileWithHeaderQuotesAndNewlines() throws {
        let text = #"""
        name,latitude,longitude,elevation_ft,notes
        EBAW Antwerp,51.1894,4.4603,39,"Tower 119.705, PPR"
        "Ninove ""bridge""",50.8333,4.0167,,"line1
        line2"
        # a comment row
        Kiewit,50.97,5.375,135ft,

        """#
        let r = parser.parse(text)
        #expect(!r.hasErrors)
        #expect(r.fileType == .waypointCSV)
        #expect(r.waypoints.map(\.name) == ["EBAW Antwerp", "Ninove \"bridge\"", "Kiewit"])
        #expect(r.waypoints[0].notes == "Tower 119.705, PPR" && r.waypoints[0].elevationFt == 39)
        #expect(r.waypoints[1].notes == "line1\nline2" && r.waypoints[1].elevationFt == nil)
        #expect(r.waypoints[2].elevationFt == 135 && r.waypoints[2].notes == nil)
        #expect(r.waypoints[0].coordinate == BE.ebaw)
        #expect(r.waypoints.allSatisfy { $0.createdAt == BE.t0 })
    }

    @Test func semicolonFileWithDecimalCommasAndDutchHeader() throws {
        let text = "Naam;Breedte;Lengte;Elevation_m;Opmerking\r\nBrecht;51,35;4,6;20;VRP\r\nZoersel;51,2667;4,7167;;\r\n"
        let r = parser.parse(text)
        #expect(!r.hasErrors)
        #expect(r.waypoints.count == 2)
        #expect(r.waypoints[0].coordinate == Coordinate(51.35, 4.6))
        #expect(approx(r.waypoints[0].elevationFt, 65.62, 0.01))
        #expect(r.waypoints[0].notes == "VRP")
        #expect(r.waypoints[1].coordinate == Coordinate(51.2667, 4.7167))
    }

    @Test func sexagesimalColumns() throws {
        let text = """
        name,lat,lon
        EBBR,50°54'05"N,004°29'04"E
        EBCI,50:27:33 N,004:27:14 E
        """
        let r = parser.parse(text)
        #expect(!r.hasErrors)
        #expect(near(r.waypoints.first?.coordinate, BE.ebbr, nm: 0.05))
        #expect(near(r.waypoints.last?.coordinate, BE.ebci, nm: 0.05))
    }

    @Test func headerlessLayouts() throws {
        let r = parser.parse("EBCI,50.4592,4.4538\nEBLG,50.6374,5.4432,659,Liège airport\n")
        #expect(r.waypoints.map(\.name) == ["EBCI", "EBLG"])
        #expect(r.waypoints[1].elevationFt == 659 && r.waypoints[1].notes == "Liège airport")

        let latFirst = parser.parse("50.4825;5.9103;Spa\n")
        #expect(latFirst.waypoints.first?.name == "Spa")
        #expect(latFirst.waypoints.first?.coordinate == BE.ebsp)

        let single = parser.parse("Ostend VRP\t51°12'N 002°52'E\tcoast\n")
        #expect(single.waypoints.first?.name == "Ostend VRP" && single.waypoints.first?.notes == "coast")
        #expect(near(single.waypoints.first?.coordinate, Coordinate(51.2, 2.8667), nm: 0.05))

        let column = parser.parse("waypoint;position\nLux;49:37:24 N 006:12:16 E\n")
        #expect(near(column.waypoints.first?.coordinate, BE.ellx, nm: 0.05))
    }

    @Test func badRowsAreReportedWithLineNumbers() {
        let text = """
        name,lat,lon,elevation
        Good,50.5,4.5,100 m
        Bad,95,4.5,
        NoPos,,
        ,50.6,4.6,
        Odd,50.7,4.7,abc
        Feet,50.8,4.8,650'
        """
        let r = parser.parse(text)
        #expect(r.waypoints.map(\.name) == ["Good", "50°36'N 004°36'E", "Odd", "Feet"])
        #expect(approx(r.waypoints[0].elevationFt, 328.08, 0.01))
        #expect(r.waypoints[2].elevationFt == nil)
        #expect(r.waypoints[3].elevationFt == 650)
        #expect(r.issues.filter { $0.severity == .error }.compactMap(\.line) == [3, 4])
        #expect(r.issues.contains { $0.line == 5 && $0.message.contains("without a name") })
        #expect(r.issues.contains { $0.line == 6 && $0.message.contains("Unreadable elevation") && $0.excerpt == "abc" })
    }

    @Test func emptyAndUnrecognised() {
        #expect(parser.parse("").issues.first?.message.contains("empty") == true)
        #expect(parser.parse("\n\n ,, \n").issues.first?.message.contains("empty") == true)
        #expect(parser.parse("name,lat,lon\n").issues.first?.message.contains("No waypoints") == true)
        let garbage = parser.parse("hello world\nthis is not a waypoint file\n")
        #expect(garbage.waypoints.isEmpty && garbage.hasErrors)
        #expect(parser.parse("name;foo;bar\nA;b;c\n").hasErrors)
    }

    @Test func bomCRLFAndLatin1() {
        var bom = Data([0xEF, 0xBB, 0xBF])
        bom.append(Data("name,lat,lon\r\nLiège,50.6374,5.4432\r\nBad,x,y\r\n".utf8))
        let r = parser.parse(data: bom)
        #expect(r.waypoints.first?.name == "Liège")
        #expect(r.issues.first?.line == 3)
        let latin1 = parser.parse(data: Data(latin1: "name;lat;lon\nNamêche;50,47;5,0\n"))
        #expect(latin1.waypoints.first?.name == "Namêche")
        #expect(latin1.waypoints.first?.coordinate == Coordinate(50.47, 5.0))
    }

    @Test func delimiterDetection() {
        #expect(WaypointCSVParser.detectDelimiter("a,b,c\n1,2,3") == .comma)
        #expect(WaypointCSVParser.detectDelimiter("a;b;c\n1,5;2,5;3") == .semicolon)
        #expect(WaypointCSVParser.detectDelimiter("a\tb\tc\n1\t2\t3") == .tab)
        #expect(WaypointCSVParser.detectDelimiter("\"a;b\",c,d\n1,2,3") == .comma)
        #expect(WaypointCSVParser.detectDelimiter("") == .comma)
    }
}

@Suite struct WaypointCSVWriterTests {
    let waypoints = [
        UserWaypoint(name: "Ninove, \"bridge\"", coordinate: Coordinate(50.8333, 4.0167), elevationFt: 49.6,
                     notes: "Dender\r\ncrossing", createdAt: BE.t0),
        UserWaypoint(name: " Spa lake", coordinate: Coordinate(50.4825, 5.9103), createdAt: BE.t0),
        UserWaypoint(name: "Southwest", coordinate: Coordinate(-33.9, -18.6), elevationFt: 151, notes: "Cape Town", createdAt: BE.t0),
    ]

    @Test func writesRFC4180() {
        let text = WaypointCSVWriter().write(waypoints)
        #expect(text.hasPrefix("name,latitude,longitude,elevation_ft,notes\r\n"))
        #expect(text.contains("\"Ninove, \"\"bridge\"\"\",50.833300,4.016700,50,\"Dender\r\ncrossing\"\r\n"))
        #expect(text.contains("\" Spa lake\",50.482500,5.910300,,\r\n"))
        #expect(text.contains("Southwest,-33.900000,-18.600000,151,Cape Town\r\n"))
        #expect(WaypointCSVWriter(includeHeader: false).write([]) == "")
        #expect(WaypointCSVWriter().write([]) == "name,latitude,longitude,elevation_ft,notes\r\n")
    }

    @Test func roundTripAllDelimiters() {
        for writer in [WaypointCSVWriter(), WaypointCSVWriter(delimiter: .semicolon, decimalComma: true),
                       WaypointCSVWriter(delimiter: .tab), WaypointCSVWriter(includeHeader: false)] {
            let back = WaypointCSVParser(importDate: BE.t0).parse(data: writer.data(waypoints))
            #expect(!back.hasErrors)
            // Surrounding spaces are trimmed on import.
            #expect(back.waypoints.map(\.name) == ["Ninove, \"bridge\"", "Spa lake", "Southwest"])
            #expect(back.waypoints.map(\.notes) == ["Dender\r\ncrossing", nil, "Cape Town"])
            #expect(back.waypoints.map(\.elevationFt) == [50, nil, 151])
            for (a, b) in zip(waypoints, back.waypoints) { #expect(near(a.coordinate, b.coordinate, nm: 0.001)) }
        }
    }

    @Test func decimalCommaOnlyWithNonCommaDelimiter() {
        let semi = WaypointCSVWriter(delimiter: .semicolon, decimalComma: true).write([waypoints[1]])
        #expect(semi.contains("\" Spa lake\";50,482500;5,910300;;"))
        let comma = WaypointCSVWriter(delimiter: .comma, decimalComma: true).write([waypoints[1]])
        #expect(comma.contains("50.482500,5.910300"))
        #expect(WaypointCSVWriter.header == ["name", "latitude", "longitude", "elevation_ft", "notes"])
    }
}
