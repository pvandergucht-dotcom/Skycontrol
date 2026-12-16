import Foundation
import Testing
@testable import SkyNotam
import SkyCore

// Regression tests for defects found in review. Each test names the failure it guards against.

private func d(_ day: Int, _ h: Int, _ m: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
    NotamSamples.date(year, month, day, h, m)
}

@Suite struct NotamParserRegressionTests {
    /// Item E written as a numbered list used to be cut to "1" (the "1)" closed the NOTAM).
    @Test func numberedListInItemEIsKept() throws {
        let body = """
        (A0010/26 NOTAMN
        Q) EBBU/QMXLC/IV/M/A/000/999/5054N00429E005
        A) EBBR B) 2612150600 C) 2612151800
        E) 1) TWY B CLSD. 2) APN 3 CLSD.)
        """
        let n = try #require(NotamParser.parse(body))
        #expect(n.text == "1) TWY B CLSD. 2) APN 3 CLSD.")
        #expect(n.parseIssues.isEmpty)
        // Same with junk pasted after the NOTAM.
        let withJunk = try #require(NotamParser.parse(body + "\nEBAW NOTAMS\n"))
        #expect(withJunk.text == "1) TWY B CLSD. 2) APN 3 CLSD.")
        // And as the first of two NOTAMs.
        let two = NotamParser.parseAll(body + "\n" + NotamSamples.antwerpRunway)
        #expect(two.map(\.text) == ["1) TWY B CLSD. 2) APN 3 CLSD.", "RWY 11/29 CLSD DUE WIP."])
    }

    /// A "(… TWY B)" in item E used to leave the NOTAM's closing ")" in item G ("FL095)").
    @Test func parenthesisInTextDoesNotLeakIntoLimits() throws {
        let n = try #require(NotamParser.parse(
            "(A0011/26 NOTAMN Q) EBBU/QWULW/IV/BO/W/000/095/5054N00429E005 A) EBBR B) 2612150600 C) 2612151800 E) UAS ACT (SEE TWY B). F) GND G) FL095)"))
        #expect(n.text == "UAS ACT (SEE TWY B).")
        #expect(n.lowerLimitText == "GND")
        #expect(n.upperLimitText == "FL095")
    }

    /// Lost line breaks glue a marker to the previous digits ("…1400E) RWY"): item E used to vanish.
    @Test func itemMarkersGluedToDigits() throws {
        let n = try #require(NotamParser.parse(
            "(A0303/26 NOTAMN Q) EBBU/QMRLC/IV/NBO/A/000/999/5111N00428E005A) EBAW B) 2612160600C) 2612161400E) RWY 11/29 CLSD)"))
        #expect(n.locations == ["EBAW"])
        #expect(n.validFrom == d(16, 6) && n.validUntil == d(16, 14))
        #expect(n.text == "RWY 11/29 CLSD")
        #expect(n.parseIssues.isEmpty)
        // F)/G) glued to digits inside item E are text, not limits.
        let fig = try #require(NotamParser.parse("(A0304/26 NOTAMN A) EBLG B) 2612160600 C) 2612161400 E) WIP ON APN 2, SEE AIP CHART 2F) FOR THE TEMPORARY TAXI ROUTES.)"))
        #expect(fig.text == "WIP ON APN 2, SEE AIP CHART 2F) FOR THE TEMPORARY TAXI ROUTES.")
        #expect(fig.lowerLimitText == nil)
    }

    /// A header quoted inside item E used to split the NOTAM in two.
    @Test func headerQuotedInTextDoesNotSplit() {
        let quoted = NotamParser.parseAll("(A0001/26 NOTAMN A) EBKT B) 2612150000 C) 2612160000 E) THIS REPLACES A0000/26 NOTAMN ISSUED EARLIER.)")
        #expect(quoted.count == 1)
        #expect(quoted.first?.text == "THIS REPLACES A0000/26 NOTAMN ISSUED EARLIER.")
        // Real headers mid-line (followed by items) still split.
        let oneLine = NotamParser.parseAll(
            "A0001/26 NOTAMN A) EBOS B) 2612150600 C) 2612151800 E) RWY 08/26 CLSD A0002/26 NOTAMR A0001/26 A) EBOS B) 2612151000 C) 2612152000 E) RWY 08/26 CLSD")
        #expect(oneLine.map(\.identifierText) == ["A0001/26", "A0002/26"])
        #expect(oneLine.last?.referencedIdentifier == NotamIdentifier("A0001/26"))
    }

    @Test func qLineCodeWithoutLeadingQ() throws {
        let q = try #require(NotamParser.parseQLine("EBBU/RTCA/IV/BO/W/000/045/5054N00429E005"))
        #expect(q.code == "QRTCA" && q.subjectCode == "RT" && q.traffic == .ifrAndVfr)
        // Purpose letters in the code slot stay purpose letters.
        let noCode = try #require(NotamParser.parseQLine("EBBU/NBOM/A/000/999/5054N00429E005"))
        #expect(noCode.code == nil)
        #expect(noCode.purpose == [.immediateAttention, .bulletin, .operational, .miscellaneous])
        #expect(noCode.scope == [.aerodrome])
    }

    @Test func itemAIgnoresPartNumbering() {
        #expect(NotamParser.parseLocations("EBBU PART 2 OF 3") == ["EBBU"])
    }

    /// A NOTAMC passed on without its Q-line (issuer = item A aerodrome) used to leave
    /// the cancelled NOTAM in the briefing.
    @Test func cancellationWithoutQLineStillCancels() throws {
        let original = NotamSamples.parse(NotamSamples.antwerpRunway)
        let cancel = NotamSamples.parse("(A2400/26 NOTAMC A2345/26 A) EBAW B) 2612161000 E) RWY 11/29 AVBL.)")
        #expect(cancel.issuer == "EBAW" && original.issuer == "EBBU")
        #expect(cancel.references(original))
        #expect(!NotamBriefing.currentNotams([original, cancel]).contains { $0.identifierText == "A2345/26" })
        // The same number from another State is a different NOTAM.
        let dutch = NotamSamples.parse("(A2400/26 NOTAMC A2345/26 A) EHRD B) 2612161000 E) RWY 06/24 AVBL.)")
        #expect(!dutch.references(original))
        // Brussels FIR and UIR NOTAMs share the Belgian numbering.
        var upper = original
        upper.qLine?.fir = "EBUR"
        #expect(cancel.references(upper))
    }

    /// "QRTC" (truncated) used to decode as subject "QR".
    @Test func truncatedQCodeKeepsSubject() throws {
        let t = try #require(NotamQCode.decode("QRTC"))
        #expect(t.subjectCode == "RT")
        #expect(t.title == "Temporary restricted area")
        #expect(NotamQLine(code: "QRTC").subjectCode == t.subjectCode)
        #expect(NotamQCode.decode("QWPLW")?.subjectCode == "WP")
        #expect(NotamQCode.decode("WPLW")?.conditionCode == "LW")
    }
}

@Suite struct NotamLimitRegressionTests {
    /// "2,500FT AMSL" used to read as 3 ft — an upper limit that hid the area from the briefing.
    @Test func thousandsSeparatorsInLimits() {
        let p = NotamVerticalLimitParser.parse
        #expect(p("2,500FT AMSL") == .feetMSL(2500))
        #expect(p("1.500 FT AMSL") == .feetMSL(1500))
        #expect(p("1,500FT AGL") == .feetAGL(1500))
        #expect(p("10,000 FT") == .feetMSL(10_000))
        #expect(p("152.4M AMSL") == .feetMSL(500))
        #expect(p("0,5") == .feetMSL(1))   // a decimal comma is still a decimal
        #expect(NotamTextUtil.altitudeNumber("1,500") == 1500)
        #expect(NotamTextUtil.altitudeNumber("1,500.5") == nil)
        #expect(NotamTextUtil.altitudeNumber("12,50") == 12.5)
        #expect(NotamTextUtil.altitudeNumber("") == nil)
    }

    @Test func unlimitedNeedsTheWholeWord() {
        #expect(NotamVerticalLimitParser.parse("UNL") == .unlimited)
        #expect(NotamVerticalLimitParser.parse("UNLTD") == .unlimited)
        #expect(NotamVerticalLimitParser.parse("UNL.") == .unlimited)
        #expect(NotamVerticalLimitParser.parse("UNLESS") == nil)
        #expect(NotamVerticalLimitParser.parse("UNLIT MAST") == nil)
    }

    @Test func briefingSeesAThousandsSeparatedLimit() {
        // Drone area GND–2,500 ft on the middle leg (more than 10 NM from the departure
        // and arrival legs) of a 2000 ft flight EBAW – P1 – P2 – EBSP.
        let uas = NotamSamples.parse("""
        (A3600/26 NOTAMN
        Q) EBBU/QWULW/IV/BO/W/000/025/5053N00500E002
        A) EBBU B) 2612160000 C) 2612162359
        E) UAS ACT WI 2NM RADIUS OF 505230N0050000E.
        F) GND G) 2,500FT AMSL)
        """)
        #expect(uas.upperLimit == .feetMSL(2500))
        let route = Route(waypoints: [
            NotamSamples.airport("EBAW", NotamSamples.ebaw),
            RouteWaypoint(name: "P1", kind: .coordinate, coordinate: Coordinate(51.0, 4.7)),
            RouteWaypoint(name: "P2", kind: .coordinate, coordinate: Coordinate(50.75, 5.3)),
            NotamSamples.airport("EBSP", NotamSamples.ebsp),
        ], cruiseAltitudeFt: 2000)
        let b = NotamBriefing.build(from: [uas], request: NotamBriefingRequest(route: route, start: d(16, 9), end: d(16, 12)))
        #expect(b.items.map(\.notam.identifierText) == ["A3600/26"])
        // The same area capped at 500 ft is below the middle leg's 1000–3000 ft band.
        var low = uas
        low.upperLimitText = "500FT AMSL"
        let bLow = NotamBriefing.build(from: [low], request: NotamBriefingRequest(route: route, start: d(16, 9), end: d(16, 12)))
        #expect(bLow.exclusions.map(\.reason) == [.outsideAltitudeBand])
    }
}

@Suite struct NotamGeometryRegressionTests {
    /// Heights ("120M AGL") used to be taken for circle radii.
    @Test func heightsAreNotRadii() throws {
        #expect(NotamGeometryParser.distances(["UP", "TO", "500M", "AMSL", "RADIUS", "2NM"]) == [2])
        #expect(NotamGeometryParser.distances(["150", "M", "AGL"]).isEmpty)
        #expect(NotamGeometryParser.distances(["2", "NM", "RADIUS"]) == [2])
        let area = try #require(NotamGeometryParser.areas(in: "UAS ACT WI 2NM RADIUS UP TO 120M AGL CENTRED ON 505432N0043012E").first)
        guard case .circle(_, let r) = area.shape else { Issue.record("expected a circle"); return }
        #expect(r == 2)
    }

    @Test func openPolygonRingsAreClosed() {
        let open = NotamArea(shape: .polygon([Coordinate(50.5, 4.5), Coordinate(50.5, 4.7), Coordinate(50.4, 4.6)]), origin: .text)
        let ring = open.ring()
        #expect(ring.count == 4 && ring.first == ring.last)
        let closed = NotamArea(shape: .polygon(ring), origin: .text)
        #expect(closed.ring() == ring)
    }
}

@Suite struct NotamScheduleRegressionTests {
    /// "AND" between ranges used to make the second range daily (active on Saturday).
    @Test func andBetweenRangesKeepsTheDays() {
        for text in ["MON-FRI 0700-1100 AND 1300-1700", "MON-FRI 0700-1100, 1300-1700", "MON-FRI 0700-1100 & 1300-1700"] {
            let s = NotamSchedule(text: text)
            #expect(s.isInterpreted, "\(text)")
            #expect(s.rules.count == 1, "\(text)")
            #expect(s.isActive(at: d(15, 14)) == true, "\(text)")     // Tuesday
            #expect(s.isActive(at: d(15, 12)) == false, "\(text)")
            #expect(s.isActive(at: d(19, 14)) == false, "\(text)")    // Saturday
        }
        #expect(NotamSchedule(text: "MON-FRI 0700-1100 AND 1300-1700").displayText == "Mon–Fri 07:00–11:00, 13:00–17:00 UTC")
    }

    /// Days written after the times used to become an extra H24 rule.
    @Test func daysAfterTheTimes() {
        let s = NotamSchedule(text: "0800-1600 MON-FRI")
        #expect(s.isActive(at: d(15, 3)) == false)
        #expect(s.isActive(at: d(15, 10)) == true)
        #expect(s.isActive(at: d(19, 10)) == false)
        #expect(s.displayText == "Mon–Fri 08:00–16:00 UTC")
        let sr = NotamSchedule(text: "SR-SS DAILY")
        #expect(sr.rules.count == 1)
        #expect(sr.isActive(at: d(16, 3), coordinate: NotamSamples.ebbr) == false)
        #expect(sr.isActive(at: d(16, 12), coordinate: NotamSamples.ebbr) == true)
        let dates = NotamSchedule(text: "0900-1200 DEC 24 31")
        #expect(dates.isActive(at: d(24, 10)) == true && dates.isActive(at: d(25, 10)) == false)
        // Days with their own times after another group are a new group.
        let groups = NotamSchedule(text: "MON 0800-1000 SAT SUN")
        #expect(groups.isActive(at: d(19, 3)) == true)    // Saturday all day
        #expect(groups.isActive(at: d(15, 9)) == false)   // Tuesday
    }

    /// "DAILY 0800-1200 EXC SUN, SAT 1300-1500" used to exclude Saturday from the daily
    /// period — reporting the area inactive on Saturday morning while it is active.
    @Test func commaEndsAnExceptionList() {
        let s = NotamSchedule(text: "DAILY 0800-1200 EXC SUN, SAT 1300-1500")
        #expect(s.isInterpreted)
        #expect(s.isActive(at: d(19, 10)) == true)    // Saturday morning: daily period
        #expect(s.isActive(at: d(19, 14)) == true)    // Saturday afternoon
        #expect(s.isActive(at: d(20, 10)) == false)   // Sunday
        #expect(s.isActive(at: d(21, 14)) == false)   // Monday afternoon
        #expect(s.displayText == "Daily 08:00–12:00 except Sun; Sat 13:00–15:00 UTC")
        // A comma inside the exception list keeps excluding.
        let weekend = NotamSchedule(text: "DAILY 0800-1600 EXC SAT, SUN")
        #expect(weekend.isActive(at: d(19, 10)) == false && weekend.isActive(at: d(20, 10)) == false)
        #expect(weekend.isActive(at: d(18, 10)) == true)
        let xmas = NotamSchedule(text: "MON-FRI 0800-1600 EXC DEC 25, 26")
        #expect(xmas.isActive(at: d(25, 10)) == false && xmas.isActive(at: d(24, 10)) == true)
        #expect(xmas.rules.first?.excludedDates.count == 2)
        // Exceptions written before the times, with a comma, stay exceptions.
        let before = NotamSchedule(text: "DAILY EXC SAT, SUN 0800-1600")
        #expect(before.isActive(at: d(19, 10)) == false)
        #expect(before.isActive(at: d(20, 10)) == false)
        #expect(before.isActive(at: d(21, 10)) == true)
    }

    /// Without the comma the exception list is ambiguous: not interpreted (possibly active).
    @Test func ambiguousExceptionListIsNotInterpreted() {
        let s = NotamSchedule(text: "DAILY 0800-1200 EXC SUN SAT 1300-1500")
        #expect(!s.isInterpreted)
        #expect(s.isActive(at: d(19, 10)) == nil)
        var n = NotamSamples.parse(NotamSamples.schaffenPJE)
        n.schedule = "DAILY 0800-1200 EXC SUN SAT 1300-1500"
        #expect(n.activity(at: d(19, 10)) == .possiblyActive)
    }

    @Test func clockAndSuffixedTimes() {
        for text in ["08:00-16:00", "0800UTC-1600UTC", "08:00Z-16:00Z", "MON-FRI 08:00 - 16:00"] {
            let s = NotamSchedule(text: text)
            #expect(s.isInterpreted, "\(text)")
            #expect(s.isActive(at: d(15, 9)) == true, "\(text)")
            #expect(s.isActive(at: d(15, 17)) == false, "\(text)")
        }
        #expect(!NotamSchedule(text: "08:0-16:00").isInterpreted)
    }
}

@Suite struct NotamObstacleRegressionTests {
    /// Two cranes used to both get the first height (100 ft) although crane 2 is 250 ft.
    @Test func severalObstaclesGetTheHighestHeight() {
        let n = NotamSamples.parse("""
        (A0300/26 NOTAMN Q) EBBU/QOBCE/IV/M/AE/000/005/5054N00429E001 A) EBBR B) 2612150000 C) 2612312359
        E) CRANE 1 PSN 505405N0042904E HGT 100FT AGL. CRANE 2 PSN 505420N0042930E HGT 250FT AGL.)
        """)
        let obs = n.obstacles
        #expect(obs.count == 2)
        #expect(obs.map(\.heightAGLFt) == [250, 250])
        #expect(obs.map(\.id) == ["EBBU A0300/26#1", "EBBU A0300/26#2"])
    }

    /// The top AMSL used to be set to the height above ground (ground at sea level).
    @Test func elevationFromTerrainOrQLine() throws {
        let text = "(A0301/26 NOTAMN Q) EBBU/QOBCE/IV/M/AE/000/004/5054N00429E001 A) EBBR B) 2612150000 C) 2612312359 E) CRANE PSN 505405N0042904E HGT 150FT AGL.)"
        let n = NotamSamples.parse(text)
        // EBBR area terrain ~184 ft.
        let withTerrain = try #require(n.obstacles(elevationProvider: ConstantElevationProvider(184)).first)
        #expect(withTerrain.heightAGLFt == 150 && withTerrain.elevationFt == 334)
        // No terrain: the Q-line upper limit (004 → 400 ft) is the published top.
        let qTop = try #require(n.obstacles.first)
        #expect(qTop.elevationFt == 400)
        // A generic Q-line upper limit far above the obstacle is ignored.
        let generic = NotamSamples.parse(text.replacingOccurrences(of: "/000/004/", with: "/000/050/"))
        #expect(generic.obstacles.first?.elevationFt == 150)
        // Only the elevation given: the height follows from the terrain.
        let elevOnly = NotamSamples.parse(text.replacingOccurrences(of: "HGT 150FT AGL", with: "ELEV 1,330FT AMSL"))
        let e = try #require(elevOnly.obstacles(elevationProvider: ConstantElevationProvider(1180)).first)
        #expect(e.elevationFt == 1330 && e.heightAGLFt == 150)
        // The converter passes the terrain on.
        let converted = NotamAirspaceConverter.obstacles(from: [n], elevationProvider: ConstantElevationProvider(184))
        #expect(converted.first?.elevationFt == 334)
    }

    @Test func explicitReferenceWinsOverHGT() {
        let heights = Notam.obstacleHeights(["HGT", "150FT", "AMSL", "ELEV", "120", "M"])
        #expect(heights.amsl == 394)   // max(150, 120 m = 394 ft)
        #expect(heights.agl == nil)
    }
}

@Suite struct NotamAirspaceRegressionTests {
    /// A "danger area deactivated" NOTAM used to become an active NOTAM airspace.
    @Test func releasingNotamsAreNotAirspaces() {
        let deactivated = NotamSamples.parse("(A0310/26 NOTAMN Q) EBBU/QRDCD/IV/BO/W/000/045/5030N00500E005 A) EBBU B) 2612150000 C) 2612312359 E) EBD26 DEACTIVATED.)")
        #expect(deactivated.category == .airspaceWarnings)
        #expect(!deactivated.isAreaNotam && deactivated.airspace() == nil)
        let pjeCancelled = NotamSamples.parse("(B0470/26 NOTAMN Q) EBBU/QWPHQ/IV/BO/W/000/095/5100N00504E002 A) EBBU B) 2612160700 C) 2612161600 E) PJE AT SCHAFFEN CANCELLED.)")
        #expect(pjeCancelled.airspace() == nil)
        #expect(NotamAirspaceConverter.airspaces(from: [deactivated, pjeCancelled]).isEmpty)
        // An activation is an airspace.
        let activated = NotamSamples.parse("(A0311/26 NOTAMN Q) EBBU/QRDCA/IV/BO/W/000/045/5030N00500E005 A) EBBU B) 2612150000 C) 2612312359 E) EBD26 ACTIVATED.)")
        #expect(activated.airspace() != nil)
    }

    /// An ATS-route closure's Q-line circle (area of influence) used to become a 50 NM NOTAM airspace.
    @Test func routeAndPointSubjectsNeedTextGeometry() {
        let route = NotamSamples.parse("(A0302/26 NOTAMN Q) EBBU/QARLC/I/NBO/E/085/245/5030N00500E050 A) EBBU B) 2612150000 C) 2612312359 E) ATS RTE L607 CLSD.)")
        #expect(route.areas.count == 1)          // still usable for the briefing corridor
        #expect(!route.isAreaNotam && route.airspace() == nil)
        // With a polygon written in item E it is an area.
        let polygon = NotamSamples.parse("(A0303/26 NOTAMN Q) EBBU/QARLC/IV/NBO/E/000/245/5030N00500E050 A) EBBU B) 2612150000 C) 2612312359 E) AREA 503000N0045000E - 503000N0051000E - 502000N0051000E - 502000N0045000E CLSD.)")
        #expect(polygon.isAreaNotam)
    }
}

@Suite struct NotamStatusRegressionTests {
    /// An estimated end used to show plain "Active" with no hint of when it ends.
    @Test func estimatedEndIsShown() {
        let crane = NotamSamples.parse(NotamSamples.brusselsCrane)
        #expect(crane.statusText(at: d(15, 12)) == "Active · estimated end in 47 d 11 h")
        #expect(crane.statusText(at: d(1, 0, month: 3, year: 2027)) == "Possibly active · estimated end passed")
    }
}

@Suite struct NotamBriefingRegressionTests {
    /// With a fixed cruise band, low NOTAMs on the departure/arrival legs used to be dropped
    /// although the aircraft climbs and descends through them.
    @Test func fixedBandStillBriefsTerminalLegsFromTheGround() {
        let route = Route(waypoints: [
            NotamSamples.airport("EBAW", NotamSamples.ebaw),
            RouteWaypoint(name: "P1", kind: .coordinate, coordinate: Coordinate(51.0, 4.7)),
            RouteWaypoint(name: "P2", kind: .coordinate, coordinate: Coordinate(50.75, 5.3)),
            NotamSamples.airport("EBSP", NotamSamples.ebsp),
        ], cruiseAltitudeFt: 4500)
        // Drone area GND–400 ft AGL on the first leg, 2 NM east of Antwerp.
        let nearDeparture = NotamSamples.parse("""
        (A3700/26 NOTAMN Q) EBBU/QWULW/V/BO/W/000/005/5111N00431E001 A) EBBU B) 2612160000 C) 2612162359
        E) UAS ACT WI 0.5NM RADIUS OF 511120N0043100E. F) GND G) 400FT AGL)
        """)
        // Model flying GND–1000 ft AMSL near the middle leg.
        let midRoute = NotamSamples.parse("""
        (A3701/26 NOTAMN Q) EBBU/QWZLW/V/BO/W/000/010/5052N00502E001 A) EBBU B) 2612160000 C) 2612162359
        E) MODEL FLYING WI 1NM RADIUS OF 505200N0050200E. F) GND G) 1000FT AMSL)
        """)
        let request = NotamBriefingRequest(route: route, start: d(16, 9), end: d(16, 12),
                                           altitudeBand: VerticalBand(lower: .feetMSL(4000), upper: .feetMSL(5500)))
        let b = NotamBriefing.build(from: [nearDeparture, midRoute], request: request)
        #expect(b.items.map(\.notam.identifierText) == ["A3700/26"])
        #expect(b.exclusions.map(\.reason) == [.outsideAltitudeBand])
    }
}
