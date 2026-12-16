import Foundation
import Testing
@testable import SkyNotam
import SkyCore

private func d(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { NotamSamples.date(2026, 12, day, h, m) }

private let spaHours = """
(A3400/26 NOTAMN
Q) EBBU/QFAAH/IV/NBO/A/000/999/5029N00555E005
A) EBSP B) 2612150000 C) 2612312359
E) AD HR OF SER: 0900-1500. PPR.)
"""

private let liegeApron = """
(A3401/26 NOTAMN
Q) EBBU/QMNLC/IV/NBO/A/000/999/5038N00527E005
A) EBLG B) 2612150000 C) 2612202359
E) APN 2 CLSD.)
"""

private let charleroiTaxiway = """
(A3402/26 NOTAMN
Q) EBBU/QMXLC/IV/M/A/000/999/5028N00427E005
A) EBCI B) 2612150000 C) 2612202359
E) TWY B CLSD.)
"""

private let antwerpReplacement = """
(A2401/26 NOTAMR A2345/26
Q) EBBU/QMRLC/IV/NBO/A/000/999/5111N00428E005
A) EBAW B) 2612161000 C) 2612161800
E) RWY 11/29 CLSD DUE WIP. CLOSURE EXTENDED.)
"""

@Suite struct NotamBriefingTests {
    var notams: [Notam] { NotamParser.parseAll(NotamSamples.all + "\n" + spaHours + liegeApron + charleroiTaxiway) }

    func briefing(_ notams: [Notam], departure: Date = d(16, 10), corridor: Double = 10,
                  configure: (inout NotamBriefingRequest) -> Void = { _ in }) -> NotamBriefing {
        var request = NotamBriefingRequest.forRoute(NotamSamples.antwerpToSpa, departure: departure, duration: 3600,
                                                    corridorHalfWidthNM: corridor)
        configure(&request)
        return NotamBriefing.build(from: notams, request: request)
    }

    func reason(_ b: NotamBriefing, _ id: String) -> NotamBriefing.ExclusionReason? {
        b.exclusions.first { $0.notamID == id }?.reason
    }

    @Test func requestDefaults() {
        let r = NotamBriefingRequest.forRoute(NotamSamples.antwerpToSpa, departure: d(16, 10), duration: 3600)
        #expect(r.start == d(16, 9) && r.end == d(16, 12))
        #expect(r.aerodromeRoles.map(\.icao) == ["EBAW", "EBSP", "EBLG"])
        #expect(r.aerodromeRoles.map(\.role) == [.departure, .destination, .alternate])
        #expect(r.firs == ["EBBU"])
        let swapped = NotamBriefingRequest(route: nil, start: d(17, 0), end: d(16, 0), corridorHalfWidthNM: -3)
        #expect(swapped.start == d(16, 0) && swapped.corridorHalfWidthNM == 0)
    }

    @Test func routeBriefing() {
        let b = briefing(notams)
        let ids = b.items.map(\.notam.identifierText)
        // Destination, alternate, en-route PJE, FIR-wide information — in that order.
        #expect(ids == ["A3400/26", "A3401/26", "B0456/26", "B0500/26"])
        #expect(b.items[0].relevance == .aerodrome(icao: "EBSP", role: .destination))
        #expect(b.items[1].relevance == .aerodrome(icao: "EBLG", role: .alternate))
        if case .enRoute(let dist, let along) = b.items[2].relevance {
            #expect(dist > 2 && dist < 4.5)       // ~5 NM from track minus the 2 NM radius
            #expect(along > 20 && along < 30)
        } else {
            Issue.record("Schaffen PJE should be en route")
        }
        #expect(b.items[3].relevance == .firWide(fir: "EBBU"))
        #expect(b.items[2].activePeriods == [DateInterval(start: d(16, 9), end: d(16, 12))])
        #expect(!b.items[2].scheduleNotInterpreted)

        #expect(reason(b, "EBBU A2345/26") == .superseded)          // runway closure cancelled
        #expect(reason(b, "EBBU A2400/26") == .cancellation)
        #expect(reason(b, "EBBU A3200/26") == .ifrOnly)
        #expect(reason(b, "EBBU A3100/26") == .outsideTimeWindow)   // Florennes, next day
        #expect(reason(b, "EBBU B0610/26") == .outsideTimeWindow)   // Kiewit gliders, weekends only
        #expect(reason(b, "EBBU A3300/26") == .outsideAltitudeBand) // FL100–FL245 above a 2500 ft route
        #expect(reason(b, "EBBU A3001/26") == .outsideCorridor)     // crane at EBBR, 17 NM away
        #expect(reason(b, "EBBU A3402/26") == .outsideCorridor)     // EBCI aerodrome-only NOTAM
        #expect(b.items.count + b.exclusions.count == notams.count)
        #expect(b.exclusionCounts[.outsideTimeWindow] == 2)

        let sections = b.sections
        #expect(sections.map(\.title) == ["EBSP · Destination", "EBLG · Alternate", "En route", "FIR-wide"])
        #expect(sections.map(\.items.count) == [1, 1, 1, 1])
        #expect(b.items[2].relevance.displayText.hasPrefix("En route · "))
    }

    @Test func corridorWidthAndWeekend() {
        // Saturday: the Kiewit glider area (~7.8 NM from track) is in force.
        let wide = briefing(notams, departure: d(19, 10), corridor: 10)
        #expect(wide.items.contains { $0.notam.identifierText == "B0610/26" })
        let narrow = briefing(notams, departure: d(19, 10), corridor: 5)
        #expect(!narrow.items.contains { $0.notam.identifierText == "B0610/26" })
        #expect(reason(narrow, "EBBU B0610/26") == .outsideCorridor)
        // En-route items are ordered along the route: Schaffen (~25 NM) before Kiewit (~35 NM).
        let enRoute = wide.items.filter { if case .enRoute = $0.relevance { return true }; return false }.map(\.notam.identifierText)
        #expect(enRoute == ["B0456/26", "B0610/26"])
    }

    @Test func optionalIFROnlyAndAltitudeBand() {
        let ifr = briefing(notams) { $0.includeIFROnly = true }
        #expect(ifr.items.contains { $0.notam.identifierText == "A3200/26" })
        let high = briefing(notams) { $0.altitudeBand = VerticalBand(lower: .feetMSL(9000), upper: .flightLevel(115)) }
        let ids = Set(high.items.map(\.notam.identifierText))
        #expect(ids.contains("A3300/26"))     // FL100–FL245 now relevant
        #expect(ids.contains("B0456/26"))     // GND–FL095 overlaps 8000–12500 ft
        // GND–FL045 is below the cruise band, but the single EBAW–EBSP leg starts and
        // ends on the ground, so the climb and descent pass through it.
        #expect(ids.contains("B0500/26"))
        let low = briefing(notams) { $0.altitudeBand = VerticalBand(lower: .feetMSL(1500), upper: .feetMSL(3000)) }
        #expect(reason(low, "EBBU A3300/26") == .outsideAltitudeBand)   // FL100–FL245 above 500–4000 ft
    }

    @Test func legAltitudesMatter() {
        // A low-level area (GND–2000 ft) near the middle leg of a 4-point route.
        let area = NotamSamples.parse("""
        (A3500/26 NOTAMN
        Q) EBBU/QWULW/V/BO/W/000/020/5052N00502E002
        A) EBBU B) 2612160000 C) 2612162359
        E) UAS ACT WI 2NM RADIUS OF 505200N0050200E.
        F) GND G) 2000FT AMSL)
        """)
        func route(middleAltitude: Double) -> Route {
            Route(waypoints: [
                NotamSamples.airport("EBAW", NotamSamples.ebaw),
                RouteWaypoint(name: "P1", kind: .coordinate, coordinate: Coordinate(51.0, 4.7)),
                RouteWaypoint(name: "P2", kind: .coordinate, coordinate: Coordinate(50.75, 5.3), legAltitudeFt: nil),
                NotamSamples.airport("EBSP", NotamSamples.ebsp),
            ], cruiseAltitudeFt: 2500)
        }
        var high = route(middleAltitude: 6500)
        high.waypoints[1].legAltitudeFt = 6500
        let low = route(middleAltitude: 2500)
        let window = (d(16, 9), d(16, 12))
        let bHigh = NotamBriefing.build(from: [area], request: NotamBriefingRequest(route: high, start: window.0, end: window.1))
        #expect(bHigh.items.isEmpty)
        #expect(bHigh.exclusions.first?.reason == .outsideAltitudeBand)
        let bLow = NotamBriefing.build(from: [area], request: NotamBriefingRequest(route: low, start: window.0, end: window.1))
        #expect(bLow.items.map(\.notam.identifierText) == ["A3500/26"])
    }

    @Test func aerodromeOnlyBriefingAndReplacement() {
        let all = notams + NotamParser.parseAll(antwerpReplacement)
        let request = NotamBriefingRequest(route: nil, start: d(16, 9), end: d(16, 20), aerodromes: ["ebaw"])
        let b = NotamBriefing.build(from: all, request: request)
        #expect(b.items.map(\.notam.identifierText) == ["A2401/26", "B0500/26"])
        #expect(b.items[0].relevance == .aerodrome(icao: "EBAW", role: .other))
        #expect(reason(b, "EBBU A2345/26") == .superseded)
        #expect(b.sections.map(\.title) == ["EBAW · Aerodrome", "FIR-wide"])
        // Without FIRs, only aerodrome NOTAMs remain.
        let noFIR = NotamBriefing.build(from: all, request: NotamBriefingRequest(route: nil, start: d(16, 9), end: d(16, 20),
                                                                                 aerodromes: ["EBAW"], firs: []))
        #expect(noFIR.items.map(\.notam.identifierText) == ["A2401/26"])
    }

    @Test func duplicatesAndEmptyInput() {
        let dup = NotamParser.parseAll(NotamSamples.schaffenPJE + "\n" + NotamSamples.schaffenPJE)
        #expect(dup.count == 2)
        let b = briefing(dup)
        #expect(b.items.count == 1)
        #expect(b.exclusions.map(\.reason) == [.duplicate])
        #expect(NotamBriefing.currentNotams(dup).count == 1)
        #expect(briefing([]).items.isEmpty)
        // A route without waypoints: only FIR-wide NOTAMs remain.
        let empty = NotamBriefing.build(from: notams, request: NotamBriefingRequest(route: Route(), start: d(16, 9), end: d(16, 12)))
        #expect(empty.items.map(\.notam.identifierText) == ["B0500/26"])
    }

    @Test func checklistsAreExcludedByDefault() {
        let list = NotamParser.parseAll("(A0100/26 NOTAMN Q) EBBU/QKKKK/K/K/K/000/999/5030N00440E999 A) EBBU B) 2612010000 C) 2701010000 E) CHECKLIST)")
        #expect(reason(briefing(list), "EBBU A0100/26") == .checklist)
        #expect(briefing(list) { $0.includeChecklists = true }.items.count == 1)
    }

    @Test func intermediateAerodromeWaypoints() {
        var route = NotamSamples.antwerpToSpa
        route.waypoints.insert(NotamSamples.airport("EBCI", NotamSamples.ebci), at: 1)
        let request = NotamBriefingRequest.forRoute(route, departure: d(16, 10), duration: 7200)
        #expect(request.aerodromeRoles.map(\.icao) == ["EBAW", "EBSP", "EBLG", "EBCI"])
        let b = NotamBriefing.build(from: notams, request: request)
        #expect(b.items.contains { $0.relevance == .aerodrome(icao: "EBCI", role: .other) })
    }
}

@Suite struct NotamAirspaceTests {
    @Test func areaNotamBecomesAirspace() throws {
        let n = NotamSamples.parse(NotamSamples.schaffenPJE)
        #expect(n.isAreaNotam)
        let a = try #require(n.airspace())
        #expect(a.id == "EBBU B0456/26")
        #expect(a.name == "PJE / paragliding B0456/26")
        #expect(a.type == .notam)
        #expect(a.airspaceClass == .unclassified)
        #expect(a.lower == .ground && a.upper == .flightLevel(95))
        #expect(a.polygons.count == 1 && a.polygons[0].count == 73)
        #expect(a.activation.kind == .notam)
        #expect(a.activation.schedule?.contains("Daily 08:00–16:00 UTC") == true)
        #expect(a.frequencies.map(\.formatted) == ["122.105"])
        #expect(a.country == "BE")
        #expect(a.source == "NOTAM EBBU B0456/26")
        #expect(a.remarks?.hasPrefix("Parachute jumping exercise will take place") == true)
        #expect(a.contains(Coordinate(51.0, 5.0667)))
        #expect(!a.contains(NotamSamples.ebaw))
        #expect(a.contains(Coordinate(51.0, 5.0667), altitudeFt: 4000))
        #expect(!a.contains(Coordinate(51.0, 5.0667), altitudeFt: 10_000))
    }

    @Test func polygonAndQLineAirspaces() throws {
        let flo = try #require(NotamSamples.parse(NotamSamples.florennesExercise).airspace())
        #expect(flo.polygons.first?.count == 5)
        #expect(flo.upper == .flightLevel(85))
        let kiewit = try #require(NotamSamples.parse(NotamSamples.kiewitGliders).airspace(circleSegments: 36))
        #expect(kiewit.polygons.first?.count == 37)
        #expect(kiewit.upper == .feetMSL(3500))
        #expect(kiewit.activation.schedule?.contains("Sat, Sun 09:00–17:00") == true)
    }

    @Test func nonAreaNotamsAreNotAirspaces() {
        #expect(NotamSamples.parse(NotamSamples.antwerpRunway).airspace() == nil)
        #expect(NotamSamples.parse(NotamSamples.firWide).airspace() == nil)
        #expect(NotamSamples.parse(NotamSamples.brusselsCrane).airspace() == nil)
        #expect(!NotamSamples.parse(NotamSamples.antwerpCancel).isAreaNotam)
        // Airspace subject but FIR-wide (no geometry).
        let firWide = NotamSamples.parse("(A0200/26 NOTAMN Q) EBBU/QRTCA/IV/BO/W/000/999/5030N00440E999 A) EBBU B) 2612150000 C) 2612152359 E) ALL TRA ACTIVE)")
        #expect(firWide.airspace() == nil)
    }

    @Test func converterFiltersAndRemovesSuperseded() {
        let all = NotamParser.parseAll(NotamSamples.all)
        let every = NotamAirspaceConverter.airspaces(from: all)
        #expect(every.map(\.id) == ["EBBU B0456/26", "EBBU A3100/26", "EBBU B0610/26", "EBBU A3300/26"])
        let duringFlight = NotamAirspaceConverter.airspaces(from: all, start: d(16, 9), end: d(16, 12))
        #expect(duringFlight.map(\.id) == ["EBBU B0456/26", "EBBU A3300/26"])
        // Cancelling the PJE removes its airspace.
        let cancel = NotamParser.parseAll("(B0460/26 NOTAMC B0456/26 Q) EBBU/QWPXX/IV/BO/W/000/095/5100N00504E002 A) EBBU B) 2612160700 E) PJE CNL)")
        #expect(!NotamAirspaceConverter.airspaces(from: all + cancel).contains { $0.id == "EBBU B0456/26" })
    }

    @Test func obstacleFromNotam() throws {
        let crane = NotamSamples.parse(NotamSamples.brusselsCrane)
        let o = try #require(crane.obstacles.first)
        #expect(crane.obstacles.count == 1)
        #expect(o.type == .crane)
        #expect(o.heightAGLFt == 150 && o.elevationFt == 330)
        #expect(o.lighted)
        #expect(o.id == "EBBU A3001/26")
        #expect(abs(o.coordinate.latitude - (50 + 54.0 / 60 + 5.0 / 3600)) < 1e-9)
        #expect(NotamAirspaceConverter.obstacles(from: NotamParser.parseAll(NotamSamples.all)).count == 1)
        let mast = NotamSamples.parse("(A0300/26 NOTAMN Q) EBBU/QOBCE/IV/M/E/000/005/5030N00500E001 A) EBBU B) 2612150000 C) 2612312359 E) TEMPO MAST 45M AGL NOT LGTD PSN 503012N0050015E)")
        let m = try #require(mast.obstacles.first)
        #expect(m.type == .mast && !m.lighted && m.heightAGLFt == 148)
        // No height information → no obstacle.
        #expect(NotamSamples.parse("(A0301/26 NOTAMN Q) EBBU/QOBCE/IV/M/E/000/005/5030N00500E001 A) EBBU B) 2612150000 C) 2612312359 E) CRANE)").obstacles.isEmpty)
        #expect(NotamSamples.parse(NotamSamples.antwerpRunway).obstacles.isEmpty)
    }

    @Test func frequenciesInText() {
        let f = NotamAirspaceConverter.frequencies(in: "CTC SCHAFFEN RADIO 122.105 OR 118.255MHZ, NOT 99.5 OR 1500 OR 137.000 OR 122.105")
        #expect(f.map(\.formatted) == ["122.105", "118.255"])
        #expect(NotamAirspaceConverter.frequencies(in: "").isEmpty)
    }
}

@Suite struct NotamMapOverlayTests {
    @Test func overlaysCarryActivity() {
        let all = NotamParser.parseAll(NotamSamples.all)
        let morning = NotamAirspaceConverter.mapOverlays(from: all, at: d(16, 7))
        #expect(morning.map(\.id) == ["EBBU B0456/26", "EBBU A3100/26", "EBBU B0610/26", "EBBU A3300/26"])
        #expect(morning.map(\.activity) == [.inactive, .notYetActive, .inactive, .active])
        #expect(morning[0].caption == "PJE / paragliding · GND – FL095")
        let midday = NotamAirspaceConverter.mapOverlays(from: all, at: d(16, 12))
        #expect(midday.first?.activity == .active)
        // After everything but the PJE schedule has expired.
        let later = NotamAirspaceConverter.mapOverlays(from: all, at: d(21, 12))
        #expect(later.isEmpty)
        #expect(NotamAirspaceConverter.mapOverlays(from: all, at: d(21, 12), includeExpired: true).count == 4)
    }
}

@Suite struct NotamRobustnessTests {
    /// Deterministic pseudo-random text built from NOTAM-like fragments must never trap.
    @Test func fuzzedInputNeverCrashes() {
        var state: UInt64 = 0x5EED_1234_ABCD_0001
        func next() -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(truncatingIfNeeded: state >> 33)
        }
        let fragments = ["(", ")", "Q)", "A)", "B)", "C)", "D)", "E)", "F)", "G)", "/", " ", "\n", "-", ",", ".", "EBBU", "QRTCA",
                         "IV", "BO", "W", "000", "999", "5054N00429E005", "505432N0043012E", "N505432", "E0043012", "RADIUS", "2NM",
                         "1KM", "CENTRED ON", "ARC", "CLOCKWISE", "TO", "A1234/26", "NOTAMN", "NOTAMR", "NOTAMC", "2612150800",
                         "PERM", "EST", "MON-FRI", "0800-1600", "SR", "SS", "MINUS30", "DEC", "15", "H24", "EXC", "GND", "FL095",
                         "UNL", "FT", "AMSL", "AGL", "U/S", "RWY", "CLSD", "é", "ß", "\u{0}", "9", "N", "S", "W", "E"]
        for _ in 0..<400 {
            let count = next() % 40
            var text = ""
            for _ in 0..<count { text += fragments[next() % fragments.count] }
            for n in NotamParser.parseAll(text) {
                _ = n.summary
                _ = n.areas
                _ = n.verticalBand
                _ = n.statusText(at: d(16, 12))
                _ = n.activePeriods(from: d(15, 0), to: d(20, 0))
                _ = n.airspace()
                _ = n.obstacles
                _ = n.glossary
                _ = n.formattedText
            }
            _ = NotamSchedule(text: text).activePeriods(in: DateInterval(start: d(15, 0), end: d(17, 0)))
            _ = NotamGeometryParser.areas(in: text)
            _ = NotamVerticalLimitParser.parse(text)
            _ = NotamQCode.decode(text)
            _ = NotamTextDecoder.readable(text)
        }
    }

    @Test func longWindowsAreBounded() {
        // A permanent daily NOTAM over a ten-year window still evaluates quickly and correctly.
        let n = NotamSamples.parse("(A0400/26 NOTAMN Q) EBBU/QWGLW/IV/BO/W/000/035/5058N00523E003 A) EBZH B) 2612150000 C) PERM D) SAT SUN 0900-1700 E) GLD ACT)")
        let periods = n.activePeriods(from: d(15, 0), to: NotamSamples.date(2036, 12, 15))
        #expect(periods.count > 1000)
        #expect(periods.allSatisfy { $0.duration == 8 * 3600 })
    }
}
