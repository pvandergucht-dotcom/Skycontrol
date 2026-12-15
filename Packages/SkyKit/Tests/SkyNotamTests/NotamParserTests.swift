import Foundation
import Testing
@testable import SkyNotam
import SkyCore

@Suite struct NotamParserTests {
    @Test func parsesCompleteNotam() throws {
        let n = try #require(NotamParser.parse(NotamSamples.schaffenPJE))
        #expect(n.identifier == NotamIdentifier(series: "B", number: 456, year: 26))
        #expect(n.identifierText == "B0456/26")
        #expect(n.kind == .new)
        #expect(n.referencedIdentifier == nil)
        #expect(n.locations == ["EBBU"])
        #expect(n.validFrom == NotamSamples.date(2026, 12, 15, 8))
        #expect(n.validUntil == NotamSamples.date(2026, 12, 20, 16))
        #expect(!n.isPermanent && !n.isEndEstimated)
        #expect(n.schedule == "DAILY 0800-1600")
        #expect(n.text.hasPrefix("PJE WILL TAKE PLACE WI 2NM RADIUS"))
        #expect(n.text.contains("\nCTC SCHAFFEN RADIO 122.105"))
        #expect(n.lowerLimitText == "GND")
        #expect(n.upperLimitText == "FL095")
        #expect(n.parseIssues.isEmpty)
        #expect(n.id == "EBBU B0456/26")
        #expect(n.raw.hasPrefix("(B0456/26"))

        let q = try #require(n.qLine)
        #expect(q.fir == "EBBU")
        #expect(q.code == "QWPLW")
        #expect(q.subjectCode == "WP")
        #expect(q.conditionCode == "LW")
        #expect(q.traffic == .ifrAndVfr)
        #expect(q.purpose == [.bulletin, .operational])
        #expect(q.scope == [.navigationWarning])
        #expect(q.lowerFL == 0 && q.upperFL == 95)
        #expect(q.radiusNM == 2)
        let c = try #require(q.center)
        #expect(abs(c.latitude - 51.0) < 1e-9 && abs(c.longitude - (5 + 4.0 / 60)) < 1e-9)
        #expect(!q.isFIRWide)
        #expect(q.canonicalText == "EBBU/QWPLW/IV/BO/W/000/095/5100N00504E002")
    }

    @Test func identifierParsing() {
        #expect(NotamIdentifier("A1234/26")?.description == "A1234/26")
        #expect(NotamIdentifier("a0012/26") == NotamIdentifier(series: "A", number: 12, year: 26))
        #expect(NotamIdentifier(" B 7/26 ")?.description == "B0007/26")
        #expect(NotamIdentifier("A1234/2026") == nil)
        #expect(NotamIdentifier("A12345/26") == nil)
        #expect(NotamIdentifier("1234/26") == nil)
        #expect(NotamIdentifier("") == nil)
        #expect(NotamIdentifier("A1234") == nil)
        #expect(NotamIdentifier("A0001/26")! < NotamIdentifier("A0002/26")!)
        #expect(NotamIdentifier("B0001/25")! < NotamIdentifier("A0001/26")!)
    }

    @Test func replacementAndCancellation() throws {
        let c = try #require(NotamParser.parse(NotamSamples.antwerpCancel))
        #expect(c.kind == .cancel)
        #expect(c.referencedIdentifier?.description == "A2345/26")
        #expect(c.validUntil == nil)
        #expect(!c.parseIssues.contains { $0.kind == .missingEnd })
        let original = NotamSamples.parse(NotamSamples.antwerpRunway)
        #expect(c.references(original))
        #expect(!original.references(c))

        let r = try #require(NotamParser.parse("""
        (A2401/26 NOTAMR A2345/26
        Q) EBBU/QMRLC/IV/NBO/A/000/999/5111N00428E005
        A) EBAW B) 2612161000 C) 2612161800
        E) RWY 11/29 CLSD DUE WIP. CLOSURE EXTENDED.)
        """))
        #expect(r.kind == .replace)
        #expect(r.referencedIdentifier == NotamIdentifier("A2345/26"))
        #expect(r.references(original))
        #expect(r.headerText == "A2401/26 NOTAMR A2345/26")
        // Same number but from another FIR is not the same NOTAM.
        var foreign = original
        foreign.qLine?.fir = "EHAA"
        #expect(!r.references(foreign))
    }

    @Test func splitsSeveralNotamsWithJunkBetween() {
        let text = "EBAW NOTAMS\n" + NotamSamples.antwerpRunway + "\n\nEBBR\n" + NotamSamples.brusselsCrane + "\n---\n" + NotamSamples.schaffenPJE
        let report = NotamParser.parseReport(text)
        #expect(report.notams.count == 3)
        #expect(report.failures.isEmpty)
        #expect(report.notams.map(\.identifierText) == ["A2345/26", "A3001/26", "B0456/26"])
        // Junk between NOTAMs must not leak into item E.
        #expect(report.notams[0].text == "RWY 11/29 CLSD DUE WIP.")
        #expect(report.notams[1].text.hasSuffix("LGTD."))
        #expect(NotamParser.parseAll(NotamSamples.all).count == 9)
    }

    @Test func oneLineLowercaseWithoutParentheses() throws {
        let n = try #require(NotamParser.parse(
            "a2345/26 notamn q) ebbu/qmrlc/iv/nbo/a/000/999/5111n00428e005 a) ebaw b) 2612160600 c) 2612161400 e) rwy 11/29 clsd due wip"))
        #expect(n.identifierText == "A2345/26")
        #expect(n.locations == ["EBAW"])
        #expect(n.qLine?.code == "QMRLC")
        #expect(n.validUntil == NotamSamples.date(2026, 12, 16, 14))
        #expect(n.text == "RWY 11/29 CLSD DUE WIP")
        #expect(n.parseIssues.isEmpty)
    }

    @Test func extraSpacesAndOddLineBreaks() throws {
        let n = try #require(NotamParser.parse("""
          (  A2345/26   NOTAMN
        Q)   EBBU / QMRLC / IV / NBO / A / 000 / 999 / 5111N00428E005
        A)EBAW
        B)   2612160600
        C) 2612161400
        E)   RWY 11/29
             CLSD   DUE   WIP. )
        """))
        #expect(n.identifierText == "A2345/26")
        #expect(n.qLine?.fir == "EBBU" && n.qLine?.radiusNM == 5)
        #expect(n.locations == ["EBAW"])
        #expect(n.text == "RWY 11/29\nCLSD DUE WIP.")
    }

    @Test func missingOptionalItemsAndHeader() throws {
        let n = try #require(NotamParser.parse("Q) EBBU/QFALC/IV/NBO/A/000/999/5040N00530E005 A) EBLG B) 2612150600 E) AD CLSD"))
        #expect(n.identifier == nil)
        #expect(n.kind == .new)
        #expect(n.locations == ["EBLG"])
        #expect(n.validUntil == nil && !n.isPermanent)
        #expect(n.parseIssues.contains { $0.kind == .missingHeader })
        #expect(n.parseIssues.contains { $0.kind == .missingEnd })
        #expect(n.id.hasPrefix("NOTAM-"))
        // Deterministic id.
        #expect(n.id == NotamParser.parse("Q) EBBU/QFALC/IV/NBO/A/000/999/5040N00530E005 A) EBLG B) 2612150600 E) AD CLSD")?.id)
    }

    @Test func permanentAndEstimatedEnds() throws {
        let perm = try #require(NotamParser.parse(NotamSamples.firWide))
        #expect(perm.isPermanent)
        #expect(perm.validUntil == nil)
        let est = try #require(NotamParser.parse(NotamSamples.brusselsCrane))
        #expect(est.isEndEstimated)
        #expect(est.validUntil == NotamSamples.date(2027, 1, 31, 23, 59))
        let glued = try #require(NotamParser.parse("(A0001/26 NOTAMN A) EBCI B) 2612150600 C) 2612151800EST E) TWY B CLSD)"))
        #expect(glued.isEndEstimated && glued.validUntil == NotamSamples.date(2026, 12, 15, 18))
        let midnight = try #require(NotamParser.parse("(A0002/26 NOTAMN A) EBCI B) 2612150000 C) 2612152400 E) TWY B CLSD)"))
        #expect(midnight.validUntil == NotamSamples.date(2026, 12, 16, 0))
    }

    @Test func dateTimeParsing() {
        #expect(NotamParser.parseDateTime("2612150800") == NotamSamples.date(2026, 12, 15, 8))
        #expect(NotamParser.parseDateTime("202612150800") == NotamSamples.date(2026, 12, 15, 8))
        #expect(NotamParser.parseDateTime(" 2701312359 EST") == NotamSamples.date(2027, 1, 31, 23, 59))
        #expect(NotamParser.parseDateTime("2613010000") == nil)   // month 13
        #expect(NotamParser.parseDateTime("2602300000") == nil)   // 30 Feb
        #expect(NotamParser.parseDateTime("2612152500") == nil)   // 25:00
        #expect(NotamParser.parseDateTime("2612151260") == nil)   // minute 60
        #expect(NotamParser.parseDateTime("PERM") == nil)
        #expect(NotamParser.parseDateTime("") == nil)
        #expect(NotamParser.parseDateTime("26121508") == nil)
    }

    @Test func invalidDatesAreReported() throws {
        let n = try #require(NotamParser.parse("(A0003/26 NOTAMN Q) EBBU/QMXLC/IV/M/A/000/999/5112N00428E005 A) EBAW B) 2613350000 C) WHENEVER E) TWY A CLSD)"))
        #expect(n.validFrom == nil && n.validUntil == nil)
        #expect(n.parseIssues.contains { $0.kind == .invalidStart })
        #expect(n.parseIssues.contains { $0.kind == .invalidEnd })
        let backwards = try #require(NotamParser.parse("(A0004/26 NOTAMN A) EBAW B) 2612160000 C) 2612150000 E) TWY A CLSD)"))
        #expect(backwards.parseIssues.contains { $0.kind == .endBeforeStart })
    }

    @Test func qLineVariants() throws {
        let full = try #require(NotamParser.parseQLine("EBBU/QRTCA/IV/BO/W/000/045/5054N00429E005"))
        #expect(full.code == "QRTCA" && full.radiusNM == 5 && full.upperFL == 45)
        let withPrefix = try #require(NotamParser.parseQLine("Q) EBBU/QRTCA/IV/BO/W/000/045/5054N00429E005"))
        #expect(withPrefix.fir == "EBBU")
        let noTraffic = try #require(NotamParser.parseQLine("EBBU/QRTCA/BO/W/000/045/5054N00429E005"))
        #expect(noTraffic.traffic == nil && noTraffic.purpose == [.bulletin, .operational] && noTraffic.scope == [.navigationWarning])
        #expect(noTraffic.lowerFL == 0 && noTraffic.upperFL == 45)
        let empties = try #require(NotamParser.parseQLine("EBBU/QRTCA////000/045/5054N00429E005"))
        #expect(empties.traffic == nil && empties.purpose.isEmpty && empties.scope.isEmpty && empties.upperFL == 45)
        let noCoord = try #require(NotamParser.parseQLine("EBBU/QFAXX/IV/NBO/A/000/999"))
        #expect(noCoord.center == nil && noCoord.isFIRWide)
        let separateRadius = try #require(NotamParser.parseQLine("EBBU/QRTCA/IV/BO/W/000/045/5054N00429E/005"))
        #expect(separateRadius.radiusNM == 5)
        let noRadius = try #require(NotamParser.parseQLine("EBBU/QRTCA/IV/BO/W/000/045/5054N00429E"))
        #expect(noRadius.center != nil && noRadius.radiusNM == nil && noRadius.isFIRWide)
        let vi = try #require(NotamParser.parseQLine("ELLX/QMRLC/VI/NBO/A/000/999/4937N00612E005"))
        #expect(vi.traffic == .ifrAndVfr && vi.fir == "ELLX")
        let fir999 = try #require(NotamParser.parseQLine("EBBU/QAFXX/IV/NBO/E/000/999/5030N00440E999"))
        #expect(fir999.isFIRWide)
        #expect(fir999.verticalBand == VerticalBand(lower: .ground, upper: .unlimited))
        #expect(NotamParser.parseQLine("") == nil)
        #expect(NotamParser.parseQLine("////") == nil)
        #expect(NotamParser.parseQLine("!!!/???") == nil)
        let tooMany = NotamParser.parseQLine("EBBU/QRTCA/IV/BO/W/000/045/5054N00429E005/XX/YY/ZZ/11/22")
        #expect(tooMany?.code == "QRTCA")
    }

    @Test func itemMarkersInsideTextAreNotItems() throws {
        let n = try #require(NotamParser.parse("""
        (A0005/26 NOTAMN
        Q) EBBU/QMXLC/IV/M/A/000/999/5054N00429E005
        A) EBBR B) 2612150600 C) 2612151800
        E) TWY B) BTN TWY A) AND C) CLSD (PPR) . SEE ALSO ITEM F) IN AIP AD 2 EBBR FOR DETAILS OF THE RESTRICTIONS IN PLACE.)
        """))
        #expect(n.text.hasPrefix("TWY B) BTN TWY A) AND C) CLSD (PPR)"))
        #expect(n.text.hasSuffix("RESTRICTIONS IN PLACE."))
        #expect(n.lowerLimitText == nil)
    }

    @Test func faaStyleTrailerIsDropped() throws {
        let n = try #require(NotamParser.parse(NotamSamples.antwerpRunway.dropLast() + "\nCREATED: 15 Dec 2026 07:00:00\nSOURCE: EUECYIYN)"))
        #expect(n.text == "RWY 11/29 CLSD DUE WIP.")
    }

    @Test func splitWithoutHeadersOnRepeatedQLines() {
        let text = """
        Q) EBBU/QMRLC/IV/NBO/A/000/999/5111N00428E005 A) EBAW B) 2612160600 C) 2612161400 E) RWY 11/29 CLSD
        Q) EBBU/QFALC/IV/NBO/A/000/999/5038N00527E005 A) EBLG B) 2612160600 C) 2612161400 E) AD CLSD
        """
        let all = NotamParser.parseAll(text)
        #expect(all.count == 2)
        #expect(all.map(\.locations) == [["EBAW"], ["EBLG"]])
    }

    @Test func multipleLocations() throws {
        let n = try #require(NotamParser.parse("(A0006/26 NOTAMN Q) EBBU/QFAXX/IV/NBO/A/000/999/5054N00429E025 A) EBBR EBAW, EBCI B) 2612150000 C) 2612152359 E) SEE TEXT)"))
        #expect(n.locations == ["EBBR", "EBAW", "EBCI"])
        #expect(n.locationsText == "EBBR EBAW EBCI")
    }

    @Test func garbageNeverCrashes() {
        #expect(NotamParser.parseAll("").isEmpty)
        #expect(NotamParser.parseAll("   \n\n ").isEmpty)
        let report = NotamParser.parseReport("hello world, no notam here")
        #expect(report.notams.isEmpty && report.failures.count == 1)
        for junk in ["(", ")", "((((", "Q)", "A)", "E)", "A1234/26 NOTAMN", "(A1234/26 NOTAMR", "Q) /////////", "B) 99999999999999",
                     "Q) EBBU/QRTCA/IV/BO/W/000/045/9999N99999E999", "Ä) ß) Q) ÉBBU", "A1/26 NOTAMC A2/26 E)", "\u{0}\u{1}E) \u{7F}"] {
            _ = NotamParser.parseReport(junk)
        }
        // Every prefix and suffix of a real NOTAM parses without trapping.
        let sample = NotamSamples.florennesExercise
        for k in stride(from: 0, through: sample.count, by: 3) {
            _ = NotamParser.parseAll(String(sample.prefix(k)))
            _ = NotamParser.parseAll(String(sample.suffix(k)))
        }
        let n = NotamParser.parse("(A1234/26 NOTAMR")
        #expect(n?.parseIssues.contains { $0.kind == .invalidReference } == true)
    }

    @Test func formattedTextRoundTrips() throws {
        let n = NotamSamples.parse(NotamSamples.schaffenPJE)
        let again = try #require(NotamParser.parse(n.formattedText))
        #expect(again.identifier == n.identifier)
        #expect(again.qLine?.code == n.qLine?.code)
        #expect(again.validFrom == n.validFrom && again.validUntil == n.validUntil)
        #expect(again.schedule == n.schedule)
        #expect(again.text == n.text)
        #expect(again.upperLimitText == "FL095")
    }

    @Test func codableRoundTrip() throws {
        let n = NotamSamples.parse(NotamSamples.florennesExercise)
        let data = try JSONEncoder().encode(n)
        let back = try JSONDecoder().decode(Notam.self, from: data)
        #expect(back == n)
    }
}
