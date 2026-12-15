import Foundation
import Testing
@testable import SkyFormats
import SkyCore

@Suite struct OpenAirAltitudeTests {
    @Test(arguments: [
        ("SFC", VerticalLimit.ground), ("GND", .ground), ("0", .ground), ("gnd", .ground),
        ("1500ft MSL", .feetMSL(1500)), ("1500 FT AMSL", .feetMSL(1500)), ("1500FT", .feetMSL(1500)),
        ("1500", .feetMSL(1500)), ("4500 ft ALT", .feetMSL(4500)),
        ("2000ft AGL", .feetAGL(2000)), ("2000 AGL", .feetAGL(2000)), ("1000ft ASFC", .feetAGL(1000)),
        ("1000 ft GND", .feetAGL(1000)),
        ("FL65", .flightLevel(65)), ("FL 65", .flightLevel(65)), ("FL065", .flightLevel(65)), ("fl 95", .flightLevel(95)),
        ("UNLTD", .unlimited), ("UNL", .unlimited), ("UNLIMITED", .unlimited),
        ("6500ft STD", .flightLevel(65)),
        ("FL65 (6500ft)", .flightLevel(65)),
    ])
    func parsesLimits(text: String, expected: VerticalLimit) {
        #expect(OpenAirParser.parseAltitude(text) == expected)
    }

    @Test func parsesMetres() throws {
        let a = try #require(OpenAirParser.parseAltitude("500M MSL"))
        #expect(a.reference == .msl)
        #expect(approx(a.value, 1640.42, 0.01))
        let b = try #require(OpenAirParser.parseAltitude("500 m AMSL"))
        #expect(b.reference == .msl && approx(b.value, 1640.42, 0.01))
        let c = try #require(OpenAirParser.parseAltitude("300m AGL"))
        #expect(c.reference == .agl && approx(c.value, 984.25, 0.01))
        // "500MSL" is 500 ft MSL — the M belongs to MSL.
        #expect(OpenAirParser.parseAltitude("500MSL") == .feetMSL(500))
    }

    @Test(arguments: ["", "   ", "FL", "ABC", "-500", "FLX", "12 parsecs"])
    func rejectsGarbage(text: String) {
        #expect(OpenAirParser.parseAltitude(text) == nil)
    }
}

@Suite struct OpenAirCoordinateTests {
    @Test func colonNotations() throws {
        let a = try #require(OpenAirParser.parseCoordinate("50:54:05 N 004:29:04 E"))
        #expect(approx(a.latitude, 50 + 54 / 60.0 + 5 / 3600.0))
        #expect(approx(a.longitude, 4 + 29 / 60.0 + 4 / 3600.0))
        let b = try #require(OpenAirParser.parseCoordinate("50:54.08 N 4:29.07 E"))
        #expect(approx(b.latitude, 50 + 54.08 / 60))
        #expect(approx(b.longitude, 4 + 29.07 / 60))
        let c = try #require(OpenAirParser.parseCoordinate("50:54:05N 004:29:04E"))
        #expect(c == a)
        let d = try #require(OpenAirParser.parseCoordinate("N50:54:05 E004:29:04"))
        #expect(d == a)
        let e = try #require(OpenAirParser.parseCoordinate("49:37:24 N 006:12:16 E"))
        #expect(near(e, BE.ellx, nm: 0.1))
    }

    @Test func southAndWest() throws {
        let c = try #require(OpenAirParser.parseCoordinate("33:56:32 S 151:10:38 W"))
        #expect(c.latitude < 0 && c.longitude < 0)
        let w = try #require(OpenAirParser.parseCoordinate("51:28:39 N 000:27:41 W"))
        #expect(approx(w.longitude, -(27 / 60.0 + 41 / 3600.0)))
    }

    @Test func decimalSecondsAndFallback() throws {
        let c = try #require(OpenAirParser.parseCoordinate("50:54:05.5 N 004:29:04.2 E"))
        #expect(approx(c.latitude, 50 + 54 / 60.0 + 5.5 / 3600))
        // Other notations fall back to CoordinateFormat.
        #expect(OpenAirParser.parseCoordinate("5054N00429E") != nil)
        #expect(OpenAirParser.parseCoordinate("50.9014 4.4844") != nil)
    }

    @Test(arguments: ["50:61:00 N 004:29:04 E", "50:54:60 N 004:29:04 E", "95:00:00 N 004:00:00 E",
                      "50:54:05 N", "", "hello", "50:54:05 N 181:00:00 E", "50:54:05 N 004:29:04 N"])
    func rejectsInvalid(text: String) {
        #expect(OpenAirParser.parseCoordinate(text) == nil)
    }
}

@Suite struct OpenAirParserTests {
    let sample = """
    * Belgian airspace sample — approximate, for tests only
    *
    AC D
    AN ANTWERPEN CTR
    AL GND
    AH 2000ft MSL
    V X=51:11:22 N 004:27:37 E
    DC 5

    AC Q
    AN EBD26 OTAN
    AL SFC
    AH FL65
    DP 50:54:05 N 004:29:04 E
    DP 50:54.08 N 4:35.07 E
    DP 50:50:00N 004:35:00E * corner with inline comment
    DP 50:50:00 N 004:29:04 E

    AC C
    AY TMA
    AN BRUSSELS TMA ONE
    AF 118.255
    AG Brussels Approach
    AL 1500 FT AMSL
    AH FL 45
    DP 51:00:00 N 004:12:00 E
    DP 51:00:00 N 004:48:00 E
    DP 50:42:00 N 004:48:00 E
    DP 50:42:00 N 004:12:00 E
    """

    @Test func parsesSample() throws {
        let r = OpenAirParser(country: "BE").parse(sample)
        #expect(r.fileType == .openAir)
        #expect(r.airspaces.count == 3)
        #expect(!r.hasErrors)

        let ctr = r.airspaces[0]
        #expect(ctr.name == "ANTWERPEN CTR")
        #expect(ctr.airspaceClass == .d)
        #expect(ctr.type == .ctr)                    // inferred from the name
        #expect(ctr.lower == .ground && ctr.upper == .feetMSL(2000))
        #expect(ctr.country == "BE" && ctr.source == "OpenAir import")
        let ring = try #require(ctr.polygons.first)
        #expect(ring.count == 73)
        #expect(ring.first == ring.last)
        let center = try #require(OpenAirParser.parseCoordinate("51:11:22 N 004:27:37 E"))
        for p in ring { #expect(abs(Geodesy.distanceNM(center, p) - 5) < 0.01) }
        #expect(ctr.contains(BE.ebaw))

        let danger = r.airspaces[1]
        #expect(danger.type == .danger && danger.airspaceClass == .unclassified)
        #expect(danger.upper == .flightLevel(65))
        #expect(danger.polygons[0].count == 5)
        #expect(danger.polygons[0].first == danger.polygons[0].last)
        #expect(danger.activation.kind == .unknown)  // must be checked before flight

        let tma = r.airspaces[2]
        #expect(tma.type == .tma && tma.airspaceClass == .c)
        #expect(tma.lower == .feetMSL(1500) && tma.upper == .flightLevel(45))
        #expect(tma.frequencies == [Frequency(mhz: 118.255, type: .approach, name: "Brussels Approach")])
        #expect(Set(r.airspaces.map(\.id)).count == 3)
        #expect(tma.id.hasPrefix("openair-3"))
    }

    @Test func arcsByAngleRespectDirectionAndWrap() throws {
        let text = """
        AC R
        AN EBR18 TEST
        AL GND
        AH 3000ft MSL
        V X=50:54:05 N 004:29:04 E
        DA 5,350,10
        V D=-
        DA 2,10,350
        """
        let r = OpenAirParser().parse(text)
        let a = try #require(r.airspaces.first)
        let center = try #require(OpenAirParser.parseCoordinate("50:54:05 N 004:29:04 E"))
        let ring = a.polygons[0]
        // Clockwise 350→10 is a 20° arc (not 340°): 7–8 points at 5 NM, then the inner arc at 2 NM.
        let outer = ring.filter { abs(Geodesy.distanceNM(center, $0) - 5) < 0.01 }
        let inner = ring.filter { abs(Geodesy.distanceNM(center, $0) - 2) < 0.01 }
        #expect(outer.count >= 7 && outer.count <= 9)
        #expect(inner.count >= 7 && inner.count <= 9)
        for p in outer {
            let b = Geodesy.initialBearing(center, p)
            #expect(b >= 349.9 || b <= 10.1)
        }
        // Counter-clockwise: bearings go 10 → 0 → 350.
        let innerBearings = inner.map { Geodesy.initialBearing(center, $0) }
        #expect(abs(innerBearings.first! - 10) < 0.1)
        #expect(abs(innerBearings.last! - 350) < 0.1)
        #expect(a.type == .restricted)
    }

    @Test func arcByPointsEndsExactly() throws {
        let text = """
        AC C
        AN EBLG CTR
        AL GND
        AH 2500ft MSL
        V X=50:38:15 N 005:26:35 E
        DB 50:43:15 N 005:26:35 E, 50:38:15 N 005:34:30 E
        DP 50:33:00 N 005:20:00 E
        """
        let r = OpenAirParser().parse(text)
        let a = try #require(r.airspaces.first)
        let p1 = try #require(OpenAirParser.parseCoordinate("50:43:15 N 005:26:35 E"))
        let p2 = try #require(OpenAirParser.parseCoordinate("50:38:15 N 005:34:30 E"))
        let ring = a.polygons[0]
        #expect(ring[0] == p1)
        #expect(ring.contains(p2))
        #expect(ring.count > 10)
        #expect(a.type == .ctr && a.airspaceClass == .c)
        #expect(a.contains(BE.eblg))
    }

    @Test(arguments: [
        ("A", AirspaceClass.a, AirspaceType.other), ("B", .b, .other), ("E", .e, .other), ("F", .f, .other), ("G", .g, .other),
        ("R", .unclassified, .restricted), ("Q", .unclassified, .danger), ("P", .unclassified, .prohibited),
        ("CTR", .d, .ctr), ("TMZ", .unclassified, .tmz), ("RMZ", .unclassified, .rmz),
        ("W", .unclassified, .glidingSector), ("GP", .unclassified, .other),
        ("UNC", .unclassified, .other), ("UNCLASSIFIED", .unclassified, .other),
    ])
    func classCodes(code: String, cls: AirspaceClass, type: AirspaceType) throws {
        let text = "AC \(code)\nAN AREA\nAL GND\nAH FL45\nDP 50:00:00 N 004:00:00 E\nDP 50:10:00 N 004:00:00 E\nDP 50:10:00 N 004:10:00 E\n"
        let a = try #require(OpenAirParser().parse(text).airspaces.first)
        #expect(a.airspaceClass == cls)
        #expect(a.type == type)
    }

    @Test func extendedTypeOverridesAndMilitaryName() throws {
        let text = """
        AC D
        AY CTR
        AN BEAUVECHAIN CTR MIL
        AF 122.100
        AG Beauvechain Tower
        AA MON-FRI 0700-1600
        AX 7000
        AL GND
        AH 2500ft MSL
        V X=50:45:31 N 004:46:06 E
        DC 5
        """
        let r = OpenAirParser().parse(text)
        let a = try #require(r.airspaces.first)
        #expect(a.type == .militaryCTR)
        #expect(a.airspaceClass == .d)
        #expect(a.frequencies.first?.type == .tower)
        #expect(a.frequencies.first?.name == "Beauvechain Tower")
        #expect(a.activation == AirspaceActivation(kind: .scheduled, schedule: "MON-FRI 0700-1600"))
        #expect(a.remarks == "SSR code 7000")
    }

    @Test func reportsProblemsWithLineNumbers() {
        let text = """
        AC D
        AN BROKEN ONE
        AL GND
        AH 1500ft
        DP 50:54:05 N 004:29:04 E
        DP not a coordinate
        DP 50:56:00 N 004:29:04 E
        DP 50:56:00 N 004:31:00 E
        DC 3
        XX unknown record
        AC R
        AN ONLY TWO POINTS
        AL GND
        AH FL50
        DP 50:00:00 N 004:00:00 E
        DP 50:01:00 N 004:00:00 E
        AC Q
        AN NO LIMITS
        DP 50:00:00 N 004:00:00 E
        DP 50:01:00 N 004:00:00 E
        DP 50:01:00 N 004:01:00 E
        """
        let r = OpenAirParser().parse(text)
        #expect(r.airspaces.map(\.name) == ["BROKEN ONE", "NO LIMITS"])
        #expect(r.issues.contains { $0.line == 6 && $0.severity == .error && $0.message.contains("polygon point") })
        #expect(r.issues.contains { $0.line == 9 && $0.message.contains("Circle without centre") })
        #expect(r.issues.contains { $0.line == 10 && $0.severity == .warning && $0.message.contains("XX") })
        #expect(r.issues.contains { $0.line == 11 && $0.severity == .error && $0.message.contains("ONLY TWO POINTS") })
        #expect(r.issues.contains { $0.line == 17 && $0.message.contains("no lower limit") })
        #expect(r.issues.contains { $0.line == 17 && $0.message.contains("no upper limit") })
        let noLimits = r.airspaces[1]
        #expect(noLimits.lower == .ground && noLimits.upper == .unlimited)
        #expect(r.hasErrors)
    }

    @Test func recordsBeforeACAndMissingACAreRecovered() {
        let text = """
        AN FIRST WITHOUT AC
        AL GND
        AH 1000ft
        DP 50:00:00 N 004:00:00 E
        DP 50:01:00 N 004:00:00 E
        DP 50:01:00 N 004:01:00 E
        AN SECOND WITHOUT AC
        AL GND
        AH 1000ft
        DP 51:00:00 N 004:00:00 E
        DP 51:01:00 N 004:00:00 E
        DP 51:01:00 N 004:01:00 E
        """
        let r = OpenAirParser().parse(text)
        #expect(r.airspaces.count == 2)
        #expect(r.issues.contains { $0.line == 1 && $0.message.contains("before any AC") })
        #expect(r.issues.contains { $0.line == 7 && $0.message.contains("without an AC") })
    }

    @Test func swappedLimitsAreRepaired() throws {
        let text = "AC E\nAN SWAPPED\nAL FL65\nAH 2500ft MSL\nDP 50:00:00 N 004:00:00 E\nDP 50:10:00 N 004:00:00 E\nDP 50:10:00 N 004:10:00 E\n"
        let r = OpenAirParser().parse(text)
        let a = try #require(r.airspaces.first)
        #expect(a.lower == .feetMSL(2500) && a.upper == .flightLevel(65))
        #expect(r.issues.contains { $0.message.contains("swapped") })
    }

    @Test func crlfLatin1AndEmptyInput() throws {
        let text = "AC D\r\nAN LIÈGE CTR\r\nAL GND\r\nAH 2500ft MSL\r\nV X=50:38:15 N 005:26:35 E\r\nDC 6\r\n"
        let r = OpenAirParser().parse(data: Data(latin1: text))
        let a = try #require(r.airspaces.first)
        #expect(a.name == "LIÈGE CTR")
        #expect(a.id == "openair-1-liege-ctr")

        let empty = OpenAirParser().parse("")
        #expect(empty.airspaces.isEmpty)
        #expect(empty.issues.count == 1 && empty.issues[0].severity == .warning)

        let comments = OpenAirParser().parse("* only\n* comments\n\n")
        #expect(comments.airspaces.isEmpty)
    }

    @Test func badCentreSkipsArcButKeepsPoints() {
        let text = """
        AC D
        AN BAD CENTRE
        AL GND
        AH 2000ft
        V X=garbage
        DA 5,0,90
        DB 50:10:00 N 004:00:00 E, 50:00:00 N 004:10:00 E
        DP 50:00:00 N 004:00:00 E
        """
        let r = OpenAirParser().parse(text)
        #expect(r.issues.contains { $0.line == 5 && $0.severity == .error })
        #expect(r.issues.contains { $0.line == 6 && $0.message.contains("without centre") })
        // DB end points + DP form a triangle, so the airspace survives.
        #expect(r.airspaces.count == 1)
        #expect(r.airspaces.first?.polygons.first?.count == 4)
    }

    @Test func unreadableValuesAreReported() {
        let text = """
        AC D
        AN VALUES
        AL banana
        AH FL45
        AF abc
        V D=?
        V Q=1
        DA x,y,z
        DC -3
        DP 50:00:00 N 004:00:00 E
        DP 50:10:00 N 004:00:00 E
        DP 50:10:00 N 004:10:00 E
        DY 50:00:00 N 004:00:00 E
        """
        let r = OpenAirParser().parse(text)
        let lines = Set(r.issues.compactMap(\.line))
        for l in [3, 5, 6, 7, 8, 9, 13] { #expect(lines.contains(l), "missing issue for line \(l)") }
        #expect(r.airspaces.count == 1)
        #expect(r.airspaces.first?.frequencies.isEmpty == true)
    }
}

@Suite struct OpenAirWriterTests {
    @Test func formats() {
        #expect(OpenAirWriter.formatAltitude(.ground) == "GND")
        #expect(OpenAirWriter.formatAltitude(.feetMSL(1500)) == "1500ft MSL")
        #expect(OpenAirWriter.formatAltitude(.feetAGL(2000)) == "2000ft AGL")
        #expect(OpenAirWriter.formatAltitude(.flightLevel(65)) == "FL65")
        #expect(OpenAirWriter.formatAltitude(.unlimited) == "UNLTD")
        #expect(OpenAirWriter.formatCoordinate(Coordinate(50 + 54 / 60.0 + 5 / 3600.0, 4 + 29 / 60.0 + 4 / 3600.0))
                == "50:54:05 N 004:29:04 E")
        #expect(OpenAirWriter.formatCoordinate(Coordinate(-33.5, -0.25)) == "33:30:00 S 000:15:00 W")
        // Rounding carries into minutes and degrees.
        #expect(OpenAirWriter.formatCoordinate(Coordinate(50.9999999, 4.9999999)) == "51:00:00 N 005:00:00 E")
    }

    @Test func classicOutputIsValidAndRoundTrips() throws {
        let text = OpenAirWriter().write(BE.sampleAirspaces)
        #expect(text.hasPrefix("* Exported by SkyControl"))
        #expect(text.contains("AC CTR\nAN ANTWERPEN CTR\nAL GND\nAH 2000ft MSL\nDP "))
        #expect(text.contains("AC Q\nAN EBD26\n"))
        #expect(text.contains("AC C\nAN BRUSSELS TMA ONE\nAL 1500ft MSL\nAH FL45\n"))
        #expect(!text.contains("AY ") && !text.contains("AF "))
        let back = OpenAirParser().parse(text)
        #expect(!back.hasErrors)
        #expect(back.airspaces.count == 3)
        #expect(back.airspaces.map(\.type) == [.ctr, .danger, .tma])
        #expect(back.airspaces[1].polygons[0].count == 5) // 4 written points + closing
        for (a, b) in zip(BE.sampleAirspaces, back.airspaces) {
            #expect(a.lower == b.lower && a.upper == b.upper && a.name == b.name)
            #expect(a.polygons[0].count == b.polygons[0].count)
            for (p, q) in zip(a.polygons[0], b.polygons[0]) { #expect(near(p, q, nm: 0.01)) }
        }
    }

    @Test func extendedRoundTripKeepsClassTypeAndFrequencies() throws {
        let text = OpenAirWriter(dialect: .extended, headerComments: []).write(BE.sampleAirspaces)
        #expect(text.hasPrefix("AC D\nAY CTR\nAN ANTWERPEN CTR\nAF 119.705\nAG Antwerpen Tower\n"))
        #expect(text.contains("AC UNC\nAY DANGER\nAN EBD26"))
        let back = OpenAirParser().parse(text)
        #expect(back.airspaces.map(\.airspaceClass) == [.d, .unclassified, .c])
        #expect(back.airspaces.map(\.type) == [.ctr, .danger, .tma])
        #expect(back.airspaces[0].frequencies == BE.sampleAirspaces[0].frequencies)
        #expect(back.airspaces[2].frequencies == BE.sampleAirspaces[2].frequencies)
        #expect(!back.issues.contains { $0.severity != .info })
    }

    @Test func multiPolygonAndDegenerateRings() {
        let a = Airspace(id: "x", name: "SPLIT\nNAME", type: .tra, airspaceClass: .unclassified, lower: .feetAGL(500), upper: .flightLevel(95),
                         polygons: [[Coordinate(50, 4), Coordinate(50, 4.1), Coordinate(50.1, 4.1)],
                                    [Coordinate(51, 4), Coordinate(51, 4.1)],
                                    [Coordinate(51, 5), Coordinate(51, 5.1), Coordinate(51.1, 5.1), Coordinate(51, 5)]])
        let text = OpenAirWriter(headerComments: []).write([a])
        #expect(text.components(separatedBy: "AN SPLIT NAME").count == 3) // two valid blocks, newline flattened
        let back = OpenAirParser().parse(text)
        #expect(back.airspaces.count == 2)
        #expect(back.airspaces[0].lower == .feetAGL(500))
        #expect(back.airspaces[0].type == .restricted) // classic OpenAir has no TRA code
        #expect(OpenAirWriter().write([]).hasPrefix("*"))
        // With "TRA" in the name the type survives a classic round trip.
        var named = a
        named.name = "TRA S1"
        #expect(OpenAirParser().parse(OpenAirWriter().write([named])).airspaces.first?.type == .tra)
    }
}
