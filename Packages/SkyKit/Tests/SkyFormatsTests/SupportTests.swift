import Foundation
import Testing
@testable import SkyFormats
import SkyCore

@Suite struct FormatTextTests {
    @Test func isoDatesParse() throws {
        let base = try #require(FormatText.parseISODate("2026-12-15T10:20:30Z"))
        #expect(base.timeIntervalSince1970 == 1_797_330_030)
        #expect(FormatText.parseISODate("2026-12-15T10:20:30.250Z")?.timeIntervalSince1970 == 1_797_330_030.25)
        #expect(FormatText.parseISODate("2026-12-15T11:20:30+01:00") == base)
        #expect(FormatText.parseISODate("2026-12-15T11:20:30+0100") == base)
        #expect(FormatText.parseISODate("2026-12-15T05:20:30-05:00") == base)
        #expect(FormatText.parseISODate("2026-12-15 10:20:30") == base)
        #expect(FormatText.parseISODate(" 2026-12-15T10:20:30 ") == base)
        #expect(FormatText.parseISODate("2026-12-15")?.timeIntervalSince1970 == 1_797_292_800)
        #expect(FormatText.parseISODate("2028-02-29T00:00:00Z") != nil)
        #expect(FormatText.parseISODate("1969-07-20T20:17:40Z")?.timeIntervalSince1970 == -14_182_940)
        for bad in [nil, "", "garbage", "2026-13-01T00:00:00Z", "2026-12-32", "2026-12-15T25:00:00Z", "2026-02-29", "2026-04-31T00:00:00Z", "15/12/2026", "2026-12-15T10:20:30+1"] {
            #expect(FormatText.parseISODate(bad) == nil, "\(bad ?? "nil")")
        }
    }

    @Test func isoDatesFormatAndRoundTrip() {
        #expect(FormatText.isoString(BE.t0) == "2026-12-11T14:40:00Z")
        #expect(FormatText.isoString(BE.t0.addingTimeInterval(0.25)) == "2026-12-11T14:40:00.250Z")
        #expect(FormatText.isoString(Date(timeIntervalSince1970: -14_182_940)) == "1969-07-20T20:17:40Z")
        #expect(FormatText.isoString(Date(timeIntervalSince1970: 0.9996)) == "1970-01-01T00:00:01Z")
        for t in [0.0, 951_782_400, 1_835_395_199, -1, 4_102_444_800] {
            let d = Date(timeIntervalSince1970: t)
            #expect(FormatText.parseISODate(FormatText.isoString(d)) == d)
        }
    }

    @Test func numbers() {
        #expect(FormatText.number(1.5, maxDecimals: 3) == "1.5")
        #expect(FormatText.number(2, maxDecimals: 3) == "2")
        #expect(FormatText.number(-0.00001, maxDecimals: 3) == "0")
        #expect(FormatText.number(51.18940001, maxDecimals: 4) == "51.1894")
        #expect(FormatText.number(1_234_567.891, maxDecimals: 2) == "1234567.89")
        #expect(FormatText.number(.nan, maxDecimals: 2) == "0")
        #expect(FormatText.number(-4.25, maxDecimals: 0) == "-4")
        #expect(FormatText.double("1,5") == 1.5)
        #expect(FormatText.double(" +3 ") == 3)
        #expect(FormatText.double("1,234.5") == nil)
        #expect(FormatText.double("abc") == nil)
        #expect(FormatText.double("inf") == nil)
        #expect(FormatText.double(nil) == nil)
    }

    @Test func coordinateLabels() {
        #expect(FormatText.coordinateLabel(BE.ebbr) == "50°54'N 004°29'E")
        #expect(FormatText.coordinateLabel(Coordinate(-33.9, -18.6)) == "33°54'S 018°36'W")
        #expect(FormatText.coordinateLabel(Coordinate(50.99999, 4.0)) == "51°00'N 004°00'E")
    }

    @Test func decodingAndLines() {
        #expect(FormatText.decode(Data([0xEF, 0xBB, 0xBF, 0x41, 0xC3, 0xA9])) == "Aé")
        #expect(FormatText.decode(Data([0xFF, 0xFE, 0x41, 0x00, 0xE9, 0x00])) == "Aé")
        #expect(FormatText.decode(Data([0x4C, 0x69, 0xE8, 0x67, 0x65])) == "Liège")
        #expect(FormatText.decode(Data([0x80, 0x31])) == "€1")
        #expect(FormatText.decode(Data()) == "")
        #expect(FormatText.lines("a\r\nb\rc\nd\n") == ["a", "b", "c", "d"])
        #expect(FormatText.lines("a\n\nb") == ["a", "", "b"])
        #expect(FormatText.lines("") == [])
    }

    @Test func coordinateParsingNeverCrashesOnUnicodeDigits() {
        // SkyCore's CoordinateFormat.parse would force-unwrap Double("5½"); the guarded wrapper refuses it.
        for text in ["5½N 004E", "5½54N00429E", "٥٠N٠٠٤E", "50²N 004E", "50°54'N 004°29'E"] {
            _ = FormatText.parseCoordinate(text)
            _ = OpenAirParser.parseCoordinate(text)
            _ = RouteStringParser.parseCoordinateToken(text)
        }
        #expect(FormatText.parseCoordinate("5½54N00429E") == nil)
        #expect(FormatText.parseCoordinate("5054N00429E") != nil)
        let csv = WaypointCSVParser().parse("name,lat,lon\nA,5½,4½\nB,5½54N,00429E\n")
        #expect(csv.waypoints.isEmpty && csv.issues.filter { $0.severity == .error }.count == 2)
        #expect(WaypointCSVParser().parse("Spot,5½54N00429E\n").waypoints.isEmpty)
    }

    @Test func identifiers() {
        #expect(FormatText.alphanumericUppercase("Liège-Bierset 2") == "LIEGEBIERSET2")
        #expect(FormatText.slug("Antwerpen CTR (Deurne)") == "antwerpen-ctr-deurne")
        #expect(FormatText.slug("***") == "")
        #expect(FormatText.pad(7, 3) == "007" && FormatText.pad(-7, 3) == "-007" && FormatText.pad(1234, 2) == "1234")
        #expect(FormatText.nonEmpty("  ") == nil && FormatText.nonEmpty(" x ") == "x")
        #expect(closedRing([Coordinate(50, 4), Coordinate(50, 5), Coordinate(51, 5)]).count == 4)
        #expect(closedRing([Coordinate(50, 4), Coordinate(50, 5), Coordinate(50, 4)]).count == 3)
        #expect(distinctVertexCount([Coordinate(50, 4), Coordinate(50, 4), Coordinate(50, 5), Coordinate(50, 4)]) == 2)
    }
}

@Suite struct FormatXMLTests {
    @Test func escaping() {
        #expect(FormatXMLWriter.escape("a<b & \"c\" 'd'") == "a&lt;b &amp; \"c\" 'd'")
        #expect(FormatXMLWriter.escape("a\"b'c\nd", attribute: true) == "a&quot;b&apos;c&#10;d")
        #expect(FormatXMLWriter.escape("bell\u{07} nul\u{00} ok\u{FFFE}") == "bell nul ok")
        var w = FormatXMLWriter(declaration: true)
        w.open("root", [("name", "Liège & <Spa>")])
        w.leaf("a", "x")
        w.leaf("b", ifPresent: nil)
        w.empty("c")
        w.cdataLeaf("d", "<b>bold</b> ]]> end")
        w.closeAll()
        let doc = FormatXMLReader.parse(Data(w.output.utf8))
        #expect(doc.errorMessage == nil)
        #expect(doc.root?.attribute("name") == "Liège & <Spa>")
        #expect(doc.root?.childText("a") == "x")
        #expect(doc.root?.child("b") == nil && doc.root?.child("c") != nil)
        #expect(doc.root?.childText("d") == "<b>bold</b> ]]> end")
    }

    @Test func lenientReading() {
        let doc = FormatXMLReader.parse(Data("<a xmlns='urn:x'><B id='1'>one</B><b>two</b><c>".utf8))
        #expect(doc.errorMessage != nil && doc.errorLine == 1)
        #expect(doc.root?.children("b").count == 2)
        #expect(doc.root?.child("b")?.attribute("ID") == "1")
        #expect(FormatXMLReader.parse(Data()).root == nil)
    }
}

@Suite struct InterchangeResultTests {
    @Test func issueDescriptionAndExcerpt() {
        let long = String(repeating: "x", count: 200)
        let issue = InterchangeIssue(severity: .warning, line: 12, message: "Unknown record 'XY'", excerpt: long)
        #expect(issue.excerpt?.count == 118 && issue.excerpt?.hasSuffix("…") == true)
        #expect(InterchangeIssue(severity: .error, line: 3, message: "Bad", excerpt: "XY 1").description == "Line 3: Bad — \"XY 1\"")
        #expect(InterchangeIssue(severity: .info, message: "Styles ignored").description == "Styles ignored")
        #expect(InterchangeIssue.Severity.allCases.sorted() == [.info, .warning, .error])
        #expect(InterchangeIssue.Severity.warning < .error)
    }

    @Test func summaryAndFlags() {
        var r = InterchangeImportResult(fileType: .gpx)
        #expect(r.isEmpty && r.summary == "" && r.worstSeverity == nil && !r.hasErrors)
        r.routes = [BE.sampleRoute]
        r.waypoints = [UserWaypoint(name: "A", coordinate: BE.ebbr), UserWaypoint(name: "B", coordinate: BE.ebaw)]
        r.tracks = [BE.sampleTrack]
        r.issues = [.info("i"), .warning("w")]
        #expect(r.summary == "1 route · 2 waypoints · 1 track")
        #expect(r.worstSeverity == .warning && !r.hasErrors && !r.isEmpty)
        var d = InterchangeImportResult(fileType: .openAIPJSON, database: AviationDatabase())
        #expect(d.isEmpty)
        d.database?.obstacles = [Obstacle(id: "o", type: .crane, coordinate: BE.ebaw, elevationFt: 300, heightAGLFt: 260)]
        #expect(!d.isEmpty && d.summary == "1 obstacle")
    }
}
