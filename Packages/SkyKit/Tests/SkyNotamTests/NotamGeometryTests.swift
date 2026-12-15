import Foundation
import Testing
@testable import SkyNotam
import SkyCore

private func polygon(_ a: NotamArea?) -> [Coordinate]? {
    guard case .polygon(let p)? = a?.shape else { return nil }
    return p
}

private func circle(_ a: NotamArea?) -> (Coordinate, Double)? {
    guard case .circle(let c, let r)? = a?.shape else { return nil }
    return (c, r)
}

@Suite struct NotamGeometryTests {
    @Test func coordinatesInText() {
        let cs = NotamGeometryParser.coordinates(in: "PSN 505432N0043012E AND 5054N00429E, N505500 E0043200, 505432.5N 0043012.0E")
        #expect(cs.count == 4)
        #expect(abs(cs[0].latitude - (50 + 54.0 / 60 + 32.0 / 3600)) < 1e-9)
        #expect(abs(cs[0].longitude - (4 + 30.0 / 60 + 12.0 / 3600)) < 1e-9)
        #expect(abs(cs[1].latitude - 50.9) < 1e-9)
        #expect(abs(cs[2].longitude - (4 + 32.0 / 60)) < 1e-9)
        #expect(abs(cs[3].latitude - (50 + 54.0 / 60 + 32.5 / 3600)) < 1e-9)
        // Not coordinates: times, runway designators, NOTAM numbers, impossible values.
        #expect(NotamGeometryParser.coordinates(in: "RWY 11/29 2612150800 A1234/26 FL095 5054N 9999N99999E 509900N0043012E").isEmpty)
        #expect(NotamGeometryParser.coordinates(in: "").isEmpty)
        // Southern / western hemispheres.
        let sw = NotamGeometryParser.coordinates(in: "3352S01825E 4040N07400W")
        #expect(sw.first?.latitude ?? 0 < 0 && sw.last?.longitude ?? 0 < 0)
    }

    @Test func polygonWithDashes() throws {
        let n = NotamSamples.parse(NotamSamples.florennesExercise)
        let areas = n.textAreas
        #expect(areas.count == 1)
        let p = try #require(polygon(areas.first))
        #expect(p.count == 5)
        #expect(p.first == p.last)
        #expect(areas[0].origin == .text)
        #expect(areas[0].contains(Coordinate(50.2333, 4.6667)))
        #expect(!areas[0].contains(NotamSamples.ebci))
        // Item E geometry wins over the Q-line circle.
        #expect(n.areas == areas)
        #expect(n.areas[0].displayText == "Polygon (4 points)")
    }

    @Test func polygonWithCommasSpacesAndAutoClose() throws {
        let commas = try #require(polygon(NotamGeometryParser.areas(in: "AREA BOUNDED BY 5020N00430E, 5020N00450E, 5008N00450E.").first))
        #expect(commas.count == 4 && commas.first == commas.last)
        let spaces = try #require(polygon(NotamGeometryParser.areas(in: "WI 505432N0043012E 505500N0043200E 505300N0043300E 505432N0043012E").first))
        #expect(spaces.count == 4)
        let lines = try #require(polygon(NotamGeometryParser.areas(in: "AREA:\n505432N0043012E -\n505500N0043200E -\n505300N0043300E").first))
        #expect(lines.count == 4)
        let prefix = try #require(polygon(NotamGeometryParser.areas(in: "N505432 E0043012 - N505500 E0043200 - N505300 E0043300 - N505432 E0043012").first))
        #expect(prefix.count == 4)
        let words = try #require(polygon(NotamGeometryParser.areas(in: "FM 505432N0043012E TO 505500N0043200E THEN TO 505300N0043300E TO 505432N0043012E").first))
        #expect(words.count == 4)
    }

    @Test func twoSeparatePolygons() {
        let text = "AREA 1: 505432N0043012E - 505500N0043200E - 505300N0043300E. AREA 2: 504000N0050000E - 504000N0051000E - 503000N0051000E - 503000N0050000E."
        let areas = NotamGeometryParser.areas(in: text)
        #expect(areas.count == 2)
        #expect(polygon(areas.last)?.count == 5)
    }

    @Test func circles() throws {
        let psn = try #require(circle(NotamGeometryParser.areas(in: "PSN 505432N0043012E RADIUS 2NM").first))
        #expect(psn.1 == 2)
        #expect(abs(psn.0.latitude - (50 + 54.0 / 60 + 32.0 / 3600)) < 1e-9)
        let km = try #require(circle(NotamGeometryParser.areas(in: "PSN 505432N0043012E RADIUS 1KM").first))
        #expect(abs(km.1 - 1000.0 / 1852) < 1e-9)
        let centred = try #require(circle(NotamGeometryParser.areas(in: "CIRCLE RADIUS 0.5NM CENTRED ON 505432N0043012E").first))
        #expect(centred.1 == 0.5)
        let within = try #require(circle(NotamGeometryParser.areas(in: "UAS FLIGHTS WI 2NM RADIUS OF 505432N0043012E UP TO 400FT AGL").first))
        #expect(within.1 == 2)
        let metres = try #require(circle(NotamGeometryParser.areas(in: "WI 500M OF 505432N0043012E").first))
        #expect(abs(metres.1 - 500.0 / 1852) < 1e-9)
        let spaced = try #require(circle(NotamGeometryParser.areas(in: "PSN 505432N0043012E (RADIUS 2,5 NM)").first))
        #expect(spaced.1 == 2.5)
        // The PJE sample: "WI 2NM RADIUS OF PSN <c> (SCHAFFEN AD)".
        let pje = NotamSamples.parse(NotamSamples.schaffenPJE)
        let pjeCircle = try #require(circle(pje.areas.first))
        #expect(pjeCircle.1 == 2 && pje.areas.first?.origin == .text)
    }

    @Test func radiusDoesNotLeakAcrossSentences() {
        let areas = NotamGeometryParser.areas(in: "AREA 1: PSN 505432N0043012E RADIUS 2NM. AREA 2: PSN 504000N0050000E.")
        #expect(areas.count == 1)
        // A position without radius is not an area.
        #expect(NotamGeometryParser.areas(in: "OBST PSN 505405N0042904E HGT 150FT AGL").isEmpty)
        // Two coordinates form a line, not an area.
        #expect(NotamGeometryParser.areas(in: "BTN 505432N0043012E AND 505500N0043200E").isEmpty)
        // Degenerate polygon (repeated point).
        #expect(NotamGeometryParser.areas(in: "505432N0043012E - 505432N0043012E - 505432N0043012E").isEmpty)
    }

    @Test func arcBoundary() throws {
        // Start 5 NM north of the centre, clockwise arc to 5 NM east, then straight back.
        let text = "505000N0043000E THEN CLOCKWISE ALONG ARC OF 5NM RADIUS CENTRED ON 504500N0043000E TO 504500N0043754E - 505000N0043000E"
        let p = try #require(polygon(NotamGeometryParser.areas(in: text).first))
        #expect(p.count > 20)
        let centre = Coordinate(50.75, 4.5)
        let area = NotamArea(shape: .polygon(p), origin: .text)
        #expect(area.contains(Geodesy.destination(from: centre, bearing: 45, distanceNM: 4.5)))
        #expect(!area.contains(Geodesy.destination(from: centre, bearing: 45, distanceNM: 3.0)))   // inside the chord
        #expect(!area.contains(Geodesy.destination(from: centre, bearing: 225, distanceNM: 4.5)))
        let anti = "505000N0043000E THEN ANTI-CLOCKWISE ALONG ARC OF 5NM RADIUS CENTRED ON 504500N0043000E TO 504500N0043754E - 505000N0043000E"
        let q = try #require(polygon(NotamGeometryParser.areas(in: anti).first))
        let big = NotamArea(shape: .polygon(q), origin: .text)
        #expect(big.contains(Geodesy.destination(from: centre, bearing: 225, distanceNM: 4.5)))
    }

    @Test func qLineFallbackAndFIRWide() throws {
        let rwy = NotamSamples.parse(NotamSamples.antwerpRunway)
        #expect(rwy.textAreas.isEmpty)
        let q = try #require(circle(rwy.areas.first))
        #expect(q.1 == 5 && rwy.areas.first?.origin == .qLine)
        #expect(NotamSamples.parse(NotamSamples.firWide).areas.isEmpty)
        #expect(Notam(text: "NOTHING").areas.isEmpty)
        let crane = NotamSamples.parse(NotamSamples.brusselsCrane)
        let pos = try #require(crane.position)
        #expect(abs(pos.latitude - (50 + 54.0 / 60 + 5.0 / 3600)) < 1e-9)
        #expect(rwy.position == rwy.qLine?.center)
    }

    @Test func areaDistances() {
        let c = NotamArea(shape: .circle(center: NotamSamples.ebbr, radiusNM: 5), origin: .qLine)
        #expect(c.contains(Coordinate(50.92, 4.5)))
        #expect(c.distanceNM(from: NotamSamples.ebbr) == 0)
        let d = c.distanceNM(from: NotamSamples.ebaw)
        #expect(abs(d - (Geodesy.distanceNM(NotamSamples.ebbr, NotamSamples.ebaw) - 5)) < 1e-9)
        // A segment passing through the circle.
        #expect(c.distanceNM(toSegmentFrom: Coordinate(50.9, 4.0), to: Coordinate(50.9, 5.0)) == 0)
        #expect(c.distanceNM(toPath: []) == .infinity)
        #expect(c.distanceNM(toPath: [NotamSamples.ebbr]) == 0)
        #expect(c.ring(segments: 36).count == 37)
        #expect(c.boundingBox.contains(NotamSamples.ebbr))

        let square = NotamArea(shape: .polygon([Coordinate(50, 4), Coordinate(50, 5), Coordinate(51, 5), Coordinate(51, 4), Coordinate(50, 4)]), origin: .text)
        // Crossing segment with both ends outside.
        #expect(square.distanceNM(toSegmentFrom: Coordinate(50.5, 3.5), to: Coordinate(50.5, 5.5)) == 0)
        // Segment north of the square: ~0.2° = 12 NM.
        let north = square.distanceNM(toSegmentFrom: Coordinate(51.2, 4.2), to: Coordinate(51.2, 4.8))
        #expect(abs(north - 12) < 0.1)
        // Segment beside a corner.
        let corner = square.distanceNM(toSegmentFrom: Coordinate(51.1, 5.1), to: Coordinate(51.3, 5.3))
        #expect(corner > 6 && corner < 8)
        #expect(square.center.latitude > 50.49 && square.center.latitude < 50.51)
    }

    @Test func verticalLimitParser() {
        let p = NotamVerticalLimitParser.parse
        #expect(p("GND") == .ground)
        #expect(p("SFC") == .ground)
        #expect(p("gnd") == .ground)
        #expect(p("1500FT AMSL") == .feetMSL(1500))
        #expect(p("1500 FT AMSL") == .feetMSL(1500))
        #expect(p("3000FT MSL") == .feetMSL(3000))
        #expect(p("1500MSL") == .feetMSL(1500))
        #expect(p("2000FT AGL") == .feetAGL(2000))
        #expect(p("400FT GND") == .feetAGL(400))
        #expect(p("0FT AGL") == .ground)
        #expect(p("FL095") == .flightLevel(95))
        #expect(p("FL 65") == .flightLevel(65))
        #expect(p("UNL") == .unlimited)
        #expect(p("UNLIMITED") == .unlimited)
        #expect(p("500M AMSL") == .feetMSL(1640))
        #expect(p("150M AGL") == .feetAGL(492))
        #expect(p("ALT 2500FT") == .feetMSL(2500))
        #expect(p("1500") == .feetMSL(1500))
        #expect(p("1500FT AMSL (QNH)") == .feetMSL(1500))
        #expect(p("") == nil)
        #expect(p("FL") == nil)
        #expect(p("FL12345") == nil)
        #expect(p("SEE TEXT") == nil)
        #expect(p("1500 FURLONGS") == nil)
    }

    @Test func notamVerticalBand() {
        #expect(NotamSamples.parse(NotamSamples.schaffenPJE).verticalBand == VerticalBand(lower: .ground, upper: .flightLevel(95)))
        #expect(NotamSamples.parse(NotamSamples.kiewitGliders).verticalBand == VerticalBand(lower: .ground, upper: .feetMSL(3500)))
        // Q-line only: 000/999 → GND–UNL.
        #expect(NotamSamples.parse(NotamSamples.antwerpRunway).verticalBand == VerticalBand(lower: .ground, upper: .unlimited))
        // Q-line FLs when F/G are absent.
        let qOnly = NotamSamples.parse("(A0001/26 NOTAMN Q) EBBU/QWULW/IV/BO/W/000/015/5054N00429E002 A) EBBR B) 2612150600 C) 2612151800 E) UAS)")
        #expect(qOnly.verticalBand == VerticalBand(lower: .ground, upper: .flightLevel(15)))
        #expect(qOnly.verticalLimitsText == "GND – FL015")
        // Unreadable F falls back to the Q-line and is reported.
        let odd = NotamSamples.parse("(A0002/26 NOTAMN Q) EBBU/QWULW/IV/BO/W/000/015/5054N00429E002 A) EBBR B) 2612150600 C) 2612151800 E) UAS F) TREETOP G) 400FT AGL)")
        #expect(odd.lowerLimit == .ground && odd.upperLimit == .feetAGL(400))
        #expect(odd.parseIssues.contains { $0.kind == .unrecognisedLimit })
        #expect(Notam(text: "X").verticalBand == nil)
        #expect(Notam(text: "X").verticalLimitsText == "")
    }
}
