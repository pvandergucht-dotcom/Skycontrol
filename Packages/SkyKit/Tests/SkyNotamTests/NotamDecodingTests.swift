import Foundation
import Testing
@testable import SkyNotam
import SkyCore

@Suite struct NotamQCodeTests {
    @Test func decodesCommonCodes() throws {
        let rt = try #require(NotamQCode.decode("QRTCA"))
        #expect(rt.subjectCode == "RT" && rt.conditionCode == "CA")
        #expect(rt.subject == "Temporary restricted area")
        #expect(rt.condition == "activated")
        #expect(rt.title == "Temporary restricted area activated")
        #expect(rt.isFullyDecoded)

        #expect(NotamQCode.decode("QMRLC")?.title == "Runway closed")
        #expect(NotamQCode.decode("QNVAS")?.title == "VOR unserviceable")
        #expect(NotamQCode.decode("QOBCE")?.title == "Obstacle erected")
        #expect(NotamQCode.decode("QFAAH")?.title == "Aerodrome hours of service changed")
        #expect(NotamQCode.decode("QICAS")?.title == "Instrument landing system (ILS) unserviceable")
        #expect(NotamQCode.decode("QWULW")?.title == "Unmanned aircraft will take place")
        #expect(NotamQCode.decode("QWPLW")?.subject == "Parachute jumping exercise, paragliding or hang gliding")
        #expect(NotamQCode.decode("QWPLW")?.shortSubject == "PJE / paragliding")
        #expect(NotamQCode.decode("QRDCA")?.subject == "Danger area")
        #expect(NotamQCode.decode("QRPCA")?.subject == "Prohibited area")
        #expect(NotamQCode.decode("QRRCA")?.subject == "Restricted area")
        #expect(NotamQCode.decode("QRACA")?.subject == "Airspace reservation")
        #expect(NotamQCode.decode("QRMCA")?.subject == "Military operating area")
        #expect(NotamQCode.decode("QSTAH")?.subject == "Aerodrome control tower")
        #expect(NotamQCode.decode("QLPAS")?.title == "Precision approach path indicator (PAPI) unserviceable")
        #expect(NotamQCode.decode("QMXLC")?.title == "Taxiway closed")
        #expect(NotamQCode.decode("QOLAS")?.title == "Obstacle lights unserviceable")
        #expect(NotamQCode.decode("QWMLW")?.subject == "Missile, gun or rocket firing")
        #expect(NotamQCode.decode("QWZLW")?.subject == "Model flying")
    }

    @Test func plainLanguageAndUnknownCodes() throws {
        let xx = try #require(NotamQCode.decode("QMRXX"))
        #expect(xx.title == "Runway (see text)")
        #expect(xx.isFullyDecoded)
        let all = try #require(NotamQCode.decode("QXXXX"))
        #expect(all.title == "NOTAM (see text)")
        let unknown = try #require(NotamQCode.decode("QZZQQ"))
        #expect(unknown.subject == nil && unknown.condition == nil)
        #expect(unknown.title == "Subject ZZ (condition QQ)")
        #expect(!unknown.isFullyDecoded)
        #expect(NotamQCode.decode("QMRTT")?.title == "Runway — trigger NOTAM")
        // Lenient input.
        #expect(NotamQCode.decode("rtca")?.subject == "Temporary restricted area")
        #expect(NotamQCode.decode("QRT")?.subjectCode == "RT")
        #expect(NotamQCode.decode("") == nil)
        #expect(NotamQCode.decode("Q") == nil)
        #expect(NotamQCode.subjectName("mr") == "Runway")
        #expect(NotamQCode.conditionName("LC") == "closed")
    }

    @Test func tablesAreComplete() {
        // Every warning subject requested by the spec is present.
        for code in ["WA", "WB", "WC", "WD", "WE", "WF", "WG", "WH", "WJ", "WL", "WM", "WP", "WR", "WS", "WT", "WU", "WV", "WW", "WZ",
                     "FA", "MR", "MX", "MN", "LA", "LB", "LC", "LH", "LR", "NV", "ND", "NB", "NA", "IC", "OB", "OL", "CA",
                     "ST", "SA", "SF", "SP", "RT", "RD", "RP", "RA", "RM", "AR", "AF"] {
            #expect(NotamQCode.subjects[code] != nil, "missing subject \(code)")
        }
        for code in ["AS", "AU", "AH", "AL", "CA", "CC", "CD", "CN", "CS", "LC", "LT", "LW", "LP"] {
            #expect(NotamQCode.conditions[code] != nil, "missing condition \(code)")
        }
        #expect(NotamQCode.subjects.count > 150)
        #expect(NotamQCode.conditions.count > 70)
    }

    @Test func notamTitle() {
        #expect(NotamSamples.parse(NotamSamples.antwerpRunway).title == "Runway closed")
        #expect(NotamSamples.parse(NotamSamples.florennesExercise).title == "Temporary restricted area activated")
        // No Q-line: heuristic from the text.
        #expect(NotamSamples.parse("(A0001/26 NOTAMN A) EBKT B) 2612150600 C) 2612151800 E) RWY 06/24 CLSD)").title == "Runway closed")
        #expect(NotamSamples.parse("(A0001/26 NOTAMN A) EBKT B) 2612150600 C) 2612151800 E) TEXT WITHOUT KEYWORDS)").title == "NOTAM")
    }
}

@Suite struct NotamTextDecoderTests {
    @Test func expandsRunwayClosure() {
        #expect(NotamTextDecoder.readable("RWY 11/29 CLSD DUE WIP.") == "Runway 11/29 closed due to work in progress.")
    }

    @Test func expandsObstacleText() {
        let r = NotamTextDecoder.readable("OBST CRANE ERECTED PSN 505405N0042904E, HGT 150FT AGL, ELEV 330FT AMSL, LGTD.")
        #expect(r == "Obstacle crane erected position 505405N0042904E, height 150 ft above ground level, elevation 330 ft above mean sea level, lighted.")
    }

    @Test func keepsIdentifiersAndAcronyms() {
        let r = NotamTextDecoder.readable("VOR BUB 114.600MHZ U/S. TWY A AND B CLSD. CTC EBAW TWR.")
        #expect(r == "VOR BUB 114.600 MHz unserviceable. Taxiway A and B closed. Contact EBAW TWR.")
        let pje = NotamTextDecoder.readable("PJE WI 2NM RADIUS OF SCHAFFEN AD. FL095")
        #expect(pje == "Parachute jumping exercise within 2 NM radius of SCHAFFEN aerodrome. FL095")
    }

    @Test func multiLineAndSentenceCase() {
        let r = NotamTextDecoder.readable("AD CLSD FOR GA ACFT.\nPPR 24 HR BFR ARR")
        #expect(r == "Aerodrome closed for GA aircraft.\nPrior permission required 24 hours before arrival")
    }

    @Test func monthMayIsContextual() {
        #expect(NotamTextDecoder.readable("WORKS MAY CAUSE DELAYS") == "Works may cause delays")
        #expect(NotamTextDecoder.readable("FM 15 MAY") == "From 15 May")
        #expect(NotamTextDecoder.readable("CLSD DUE TO MAINT") == "Closed due to maintenance")
    }

    @Test func slashCompounds() {
        #expect(NotamTextDecoder.readable("RWY/TWY LGT U/S") == "Runway/taxiway lighting unserviceable")
        #expect(NotamTextDecoder.readable("SFC/FL095") == "SFC/FL095")
    }

    @Test func glossary() {
        let g = NotamTextDecoder.glossary(for: "RWY 11/29 CLSD DUE WIP. VOR U/S. RWY AGAIN")
        #expect(g.map(\.abbreviation) == ["RWY", "CLSD", "WIP", "VOR", "U/S"])
        #expect(g.first?.meaning == "runway")
        #expect(NotamTextDecoder.meaning(of: "ppr") == "prior permission required")
        #expect(NotamTextDecoder.meaning(of: "QNH") != nil)
        #expect(NotamTextDecoder.meaning(of: "XYZZY") == nil)
        #expect(NotamTextDecoder.allAbbreviations.count >= 150)
        let n = NotamSamples.parse(NotamSamples.antwerpRunway)
        #expect(n.readableText == "Runway 11/29 closed due to work in progress.")
        #expect(n.glossary.count == 3)
        // Raw text is kept.
        #expect(n.text == "RWY 11/29 CLSD DUE WIP.")
    }

    @Test func emptyAndOddInput() {
        #expect(NotamTextDecoder.readable("") == "")
        #expect(NotamTextDecoder.readable("...") == "...")
        #expect(NotamTextDecoder.readable("  RWY  ") == "  Runway  ")
        #expect(NotamTextDecoder.glossary(for: "").isEmpty)
        #expect(NotamTextDecoder.readable("0.5NM 2,5KM 120M") == "0.5 NM 2,5 km 120 m")
    }
}

@Suite struct NotamCategoryTests {
    @Test func categoriesFromQCode() {
        #expect(NotamSamples.parse(NotamSamples.antwerpRunway).category == .runwayTaxiway)
        #expect(NotamSamples.parse(NotamSamples.schaffenPJE).category == .airspaceWarnings)
        #expect(NotamSamples.parse(NotamSamples.florennesExercise).category == .airspaceWarnings)
        #expect(NotamSamples.parse(NotamSamples.brusselsCrane).category == .obstacles)
        #expect(NotamSamples.parse(NotamSamples.navaidIFR).category == .navigationAids)
        #expect(NotamSamples.parse(NotamSamples.firWide).category == .communicationsServices)
        #expect(NotamCategory.category(forSubject: "FA") == .aerodrome)
        #expect(NotamCategory.category(forSubject: "LP") == .aerodrome)
        #expect(NotamCategory.category(forSubject: "IC") == .navigationAids)
        #expect(NotamCategory.category(forSubject: "OA") == .other)
        #expect(NotamCategory.category(forSubject: "PB", scope: [.aerodrome]) == .aerodrome)
        #expect(NotamCategory.category(forSubject: "PB", scope: [.enRoute]) == .other)
        #expect(NotamCategory.category(forSubject: "XX") == nil)
        #expect(NotamCategory.category(forSubject: "") == nil)
    }

    @Test func heuristicCategories() {
        func cat(_ e: String) -> NotamCategory { NotamSamples.parse("(A0001/26 NOTAMN Q) EBBU/QXXXX/IV/M/A/000/999/5054N00429E005 A) EBBR B) 2612150600 C) 2612151800 E) \(e))").category }
        #expect(cat("CRANE ERECTED 2NM N OF AD") == .obstacles)
        #expect(cat("PJE OVER CITY CENTRE") == .airspaceWarnings)
        #expect(cat("TWY C CLSD") == .runwayTaxiway)
        #expect(cat("DME U/S") == .navigationAids)
        #expect(cat("ATIS FREQ CHANGED") == .communicationsServices)
        #expect(cat("FUEL NOT AVBL") == .aerodrome)
        #expect(cat("SOMETHING ELSE") == .other)
    }

    @Test func orderingAndLabels() {
        #expect(NotamCategory.allCases.sorted().first == .airspaceWarnings)
        for c in NotamCategory.allCases {
            #expect(!c.title.isEmpty && !c.systemImageName.isEmpty)
        }
    }

    @Test func flagsAndSummary() {
        let pje = NotamSamples.parse(NotamSamples.schaffenPJE)
        #expect(pje.isFIRLocation)
        #expect(pje.summary.hasPrefix("Parachute jumping exercise, paragliding or hang gliding will take place (GND – FL095) — Parachute jumping"))
        #expect(pje.summary.count <= 110)
        #expect(pje.summary.hasSuffix("…"))
        let rwy = NotamSamples.parse(NotamSamples.antwerpRunway)
        #expect(rwy.summary == "EBAW · Runway closed — Runway 11/29 closed due to work in progress.")
        #expect(!rwy.isFIRLocation)
        #expect(rwy.summaryLine(maxLength: 20) == "EBAW · Runway close…")
        #expect(NotamSamples.parse(NotamSamples.navaidIFR).isIFROnly)
        #expect(!pje.isIFROnly)
        let checklist = NotamSamples.parse("(A0100/26 NOTAMN Q) EBBU/QKKKK/K/K/K/000/999/5030N00440E999 A) EBBU B) 2612010000 C) 2701010000 E) CHECKLIST YEAR=2026 0001 0002)")
        #expect(checklist.isChecklist)
        #expect(!pje.isChecklist)
    }
}
