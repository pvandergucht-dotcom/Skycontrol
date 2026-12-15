import Foundation
import Testing
import SkyCore
@testable import SkyFlightPlan

@Suite struct FPLMessageFormattingTests {
    @Test func exampleMessageIsExact() {
        let plan = FPLFixtures.examplePlan
        #expect(plan.message() == FPLFixtures.exampleMessage)
        #expect(plan.item7Text == "OOABC")
        #expect(plan.item8Text == "VG")
        #expect(plan.item9Text == "C172/L")
        #expect(plan.item10Text == "SDFGY/S")
        #expect(plan.item13Text == "EBAW1000")
        #expect(plan.item15Text == "N0105VFR DCT KOK DCT")
        #expect(plan.item16Text == "EBKT0035 EBOS")
        #expect(plan.item18Text == "DOF/261215 REG/OOABC")
        #expect(plan.item19Text == "E/0430 P/2 R/VE A/WHITE BLUE C/DUPONT")
        #expect(plan.title == "OOABC EBAW–EBKT 1000Z")
    }

    @Test func singleLineAndCRLF() {
        let plan = FPLFixtures.examplePlan
        #expect(plan.message(format: .singleLine)
            == "(FPL-OOABC-VG-C172/L-SDFGY/S-EBAW1000-N0105VFR DCT KOK DCT-EBKT0035 EBOS-DOF/261215 REG/OOABC-E/0430 P/2 R/VE A/WHITE BLUE C/DUPONT)")
        let crlf = plan.message(format: ATSMessageFormat(lineSeparator: "\r\n"))
        #expect(crlf.components(separatedBy: "\r\n").count == 7)
        #expect(plan.message(includeSupplementaryInformation: false).hasSuffix("-DOF/261215 REG/OOABC)"))
    }

    @Test func singleLineWrappedAt69BreaksBeforeHyphensOrSpaces() throws {
        let text = FPLFixtures.examplePlan.message(format: ATSMessageFormat(lineBreaks: false, maxLineLength: 69))
        let lines = text.components(separatedBy: "\n")
        #expect(lines.count == 2)
        #expect(lines.allSatisfy { $0.count <= 69 })
        // 67 characters: "-EBKT0035" still fits, " EBOS" would not.
        #expect(lines[0] == "(FPL-OOABC-VG-C172/L-SDFGY/S-EBAW1000-N0105VFR DCT KOK DCT-EBKT0035")
        #expect(lines[1] == "EBOS-DOF/261215 REG/OOABC-E/0430 P/2 R/VE A/WHITE BLUE C/DUPONT)")
        #expect(try ICAOFlightPlan.parse(text) == FPLFixtures.examplePlan)
    }

    @Test func longRouteWrapsWithinAFTNLineLength() throws {
        var plan = FPLFixtures.examplePlan
        plan.route = (0..<12).map { i in "51\(10 + i)N00\(300 + i * 4)E" }.map { "DCT \($0)" }.joined(separator: " ") + " DCT"
        plan.setOtherInformation(.rmk, String(repeating: "TRAINING FLIGHT WITH STUDENT PILOT ", count: 4))
        let text = plan.message()
        let lines = text.components(separatedBy: "\n")
        #expect(lines.allSatisfy { $0.count <= 69 })
        #expect(lines.count > 7)
        // Continuation lines never start with a hyphen except at field starts; the text parses back.
        let parsed = try ICAOFlightPlan.parse(text)
        #expect(parsed.normalizedRoute == plan.normalizedRoute)
        #expect(parsed.remarks == FPLText.collapse(plan.remarks ?? ""))
        #expect(parsed == ICAOFlightPlan.parseOrNil(plan.message(format: .singleLine)))
    }

    @Test func wrapSplitsOverlongWords() {
        let lines = ATSMessageText.wrap(String(repeating: "A", count: 150), maxLength: 69)
        #expect(lines.map(\.count) == [69, 69, 12])
        #expect(ATSMessageText.wrap("SHORT", maxLength: 69) == ["SHORT"])
    }

    @Test func formationAndEmptyItem18() {
        var plan = FPLFixtures.examplePlan
        plan.numberOfAircraft = 2
        plan.otherInformation = []
        plan.supplementary = .init()
        #expect(plan.item9Text == "2C172/L")
        #expect(plan.item18Text == "0")
        #expect(plan.message() == """
        (FPL-OOABC-VG
        -2C172/L-SDFGY/S
        -EBAW1000
        -N0105VFR DCT KOK DCT
        -EBKT0035 EBOS
        -0)
        """)
    }

    @Test func fieldsAreNormalisedForTransmission() {
        var plan = FPLFixtures.examplePlan
        plan.aircraftIdentification = "oo-abc"
        plan.route = " dct  kok-dct "
        plan.alternateAerodromes = ["ebos", " "]
        plan.supplementary.pilotInCommand = "Dupont-Lefèvre"
        #expect(plan.item7Text == "OOABC")
        #expect(plan.item15Text == "N0105VFR DCT KOK DCT")
        #expect(plan.item16Text == "EBKT0035 EBOS")
        #expect(plan.item19Text.hasSuffix("C/DUPONT LEFEVRE"))
    }

    @Test func item18IsSortedInDoc4444Order() {
        var plan = FPLFixtures.examplePlan
        plan.otherInformation = [
            FPLItem18Entry(.rmk, "PPR OBTAINED"), FPLItem18Entry(FPLItem18Indicator("XYZ"), "TEST"),
            FPLItem18Entry(.reg, "OOABC"), FPLItem18Entry(.eet, "EHAA0010"), FPLItem18Entry(.dof, "261215"),
            FPLItem18Entry(.sts, "HOSP"), FPLItem18Entry(.typ, "SAVANNAH"), FPLItem18Entry(.dep, "MOORSELE 5053N00309E"),
            FPLItem18Entry(.pbn, "B2"), FPLItem18Entry(.altn, "X 5100N00300E"), FPLItem18Entry(.opr, "AEROCLUB"),
        ]
        #expect(plan.item18Text == "STS/HOSP PBN/B2 DEP/MOORSELE 5053N00309E DOF/261215 REG/OOABC EET/EHAA0010 TYP/SAVANNAH OPR/AEROCLUB ALTN/X 5100N00300E XYZ/TEST RMK/PPR OBTAINED")
    }
}

extension ICAOFlightPlan {
    /// Test helper: parse or nil.
    static func parseOrNil(_ text: String) -> ICAOFlightPlan? { try? parse(text) }
}

@Suite struct FPLParseTests {
    @Test func parsesTheExampleIntoTheTypedModel() throws {
        let plan = try ICAOFlightPlan.parse(FPLFixtures.exampleMessage)
        #expect(plan == FPLFixtures.examplePlan)
        #expect(plan.dateOfFlight == FPLDateOfFlight(year: 2026, month: 12, day: 15))
        #expect(plan.registration == "OOABC")
        #expect(plan.departureDate == FPLFixtures.eobt)
        #expect(plan.supplementary.endurance == FPLDuration(hours: 4, minutes: 30))
        #expect(plan.supplementary.personsOnBoard == .count(2))
        #expect(plan.supplementary.emergencyRadios == [.vhf, .elt])
    }

    @Test func roundTripsSingleLineAndWithAFTNHeader() throws {
        let plan = FPLFixtures.examplePlan
        #expect(try ICAOFlightPlan.parse(plan.message(format: .singleLine)) == plan)
        let telegram = """
        ZCZC ABC123
        FF TESTAAAA
        151000 TESTBBBB
        \(plan.message())

        NNNN
        """
        #expect(try ICAOFlightPlan.parse(telegram) == plan)
        #expect(try ICAOFlightPlan.parse(plan.message().lowercased()) == plan)
        let crlf = plan.message(format: ATSMessageFormat(lineSeparator: "\r\n"))
        #expect(try ICAOFlightPlan.parse(crlf) == plan)
    }

    @Test func roundTripsAFullyLoadedPlan() throws {
        var plan = FPLFixtures.examplePlan
        plan.flightRules = .vfrThenIFR
        plan.numberOfAircraft = 3
        plan.aircraftType = "ZZZZ"
        plan.wakeTurbulenceCategory = .medium
        plan.comNavEquipment = "SDE2FGJ3RYZ"
        plan.surveillanceEquipment = "EB1"
        plan.departureAerodrome = "ZZZZ"
        plan.cruisingSpeed = .kilometresPerHour(190)
        plan.cruisingLevel = .altitude(hundredsOfFeet: 25)
        plan.route = "DCT HUL/N0105A045 DCT 5054N00429E DCT KOK180040 IFR DCT"
        plan.destinationAerodrome = "ZZZZ"
        plan.totalEET = FPLDuration(hours: 1, minutes: 5)
        plan.alternateAerodromes = ["ZZZZ", "EBOS"]
        plan.otherInformation = FPLItem18Entry.sorted([
            FPLItem18Entry(.pbn, "B2D2"), FPLItem18Entry(.nav, "SBAS"), FPLItem18Entry(.dep, "BRASSCHAAT 5119N00431E"),
            FPLItem18Entry(.dest, "MOORSELE 5053N00309E"), FPLItem18Entry(.dof, "261215"), FPLItem18Entry(.reg, "OOABC OOABD OOABE"),
            FPLItem18Entry(.eet, "EHAA0010 EBBU0040"), FPLItem18Entry(.typ, "3 SAVANNAH"), FPLItem18Entry(.code, "44A1B2"),
            FPLItem18Entry(.altn, "KIEWIT 5057N00524E"), FPLItem18Entry(.rmk, "FORMATION FLIGHT"),
        ])
        plan.supplementary = FPLSupplementaryInformation(
            endurance: FPLDuration(hours: 3, minutes: 45), personsOnBoard: .toBeNotified, emergencyRadios: [.uhf, .vhf, .elt],
            survivalEquipment: [.maritime, .polar], lifeJackets: [.light, .fluorescein, .vhf],
            dinghies: .init(number: 2, totalCapacity: 8, covered: true, colour: "YELLOW"),
            aircraftColourAndMarkings: "RED WHITE STRIPES", remarks: "SAR INFO", pilotInCommand: "VAN DEN BERG")
        let text = plan.message()
        #expect(text.components(separatedBy: "\n").allSatisfy { $0.count <= 69 })
        #expect(text.contains("\n-K0190A025 DCT HUL/N0105A045 DCT 5054N00429E DCT KOK180040 IFR DCT\n"))
        let single = plan.message(format: .singleLine)
        #expect(single.contains("-3ZZZZ/M-SDE2FGJ3RYZ/EB1-ZZZZ1000-"))
        #expect(single.contains("-ZZZZ0105 ZZZZ EBOS-PBN/B2D2 NAV/SBAS DEP/BRASSCHAAT 5119N00431E DEST/MOORSELE 5053N00309E DOF/261215 REG/OOABC OOABD OOABE EET/EHAA0010 EBBU0040 TYP/3 SAVANNAH CODE/44A1B2 ALTN/KIEWIT 5057N00524E RMK/FORMATION FLIGHT-"))
        #expect(single.hasSuffix("-E/0345 P/TBN R/UVE S/PM J/LFV D/2 8 C YELLOW A/RED WHITE STRIPES N/SAR INFO C/VAN DEN BERG)"))
        let parsed = try ICAOFlightPlan.parse(text)
        #expect(parsed == plan)
        #expect(parsed.message() == text)
        #expect(try ICAOFlightPlan.parse(single) == plan)
    }

    @Test func lenientForms() throws {
        // Speed and level separated, destination and EET separated, no item 18/19, SSR code in item 7.
        let plan = try ICAOFlightPlan.parse("(FPL-OOABC/A7000-V-C172/L-S/C-EBGB 0900-N105 VFR DCT-EBSP 0045)")
        #expect(plan.aircraftIdentification == "OOABC")
        #expect(plan.flightType == .generalAviation)     // missing type of flight defaults to G
        #expect(plan.departureAerodrome == "EBGB" && plan.eobt == FPLTimeOfDay(hour: 9, minute: 0))
        #expect(plan.cruisingSpeed == .knots(105) && plan.cruisingLevel == .vfr && plan.route == "DCT")
        #expect(plan.destinationAerodrome == "EBSP" && plan.totalEET.totalMinutes == 45)
        #expect(plan.otherInformation.isEmpty && plan.supplementary.isEmpty)
    }

    @Test func hyphenInsideFreeTextIsRejoined() throws {
        let plan = try ICAOFlightPlan.parse("(FPL-OOABC-VG-C172/L-SDFGY/S-EBAW1000-N0105VFR DCT-EBKT0035-DOF/261215 RMK/CALL OO-ABC ON ARRIVAL-E/0430 C/DUPONT)")
        #expect(plan.remarks == "CALL OO ABC ON ARRIVAL")
        #expect(plan.supplementary.pilotInCommand == "DUPONT")
        // Item 19 directly after item 16 means item 18 is "0".
        let p2 = try ICAOFlightPlan.parse("(FPL-OOABC-VG-C172/L-SDFGY/S-EBAW1000-N0105VFR DCT-EBKT0035-E/0430 P/1)")
        #expect(p2.otherInformation.isEmpty && p2.supplementary.personsOnBoard == .count(1))
    }

    @Test func item18TextBeforeIndicatorsAndUnknownSlashTokens() {
        let entries = FPLItem18Entry.parse("CALL BEFORE DOF/261215 RMK/PPR OK/TEL VIA ANT/EBAW")
        #expect(entries == [FPLItem18Entry(.rmk, "CALL BEFORE"), FPLItem18Entry(.dof, "261215"),
                            FPLItem18Entry(.rmk, "PPR OK/TEL VIA ANT/EBAW")])
        #expect(FPLItem18Entry.parse("0").isEmpty)
        #expect(FPLItem18Entry.parse("").isEmpty)
        #expect(FPLItem18Entry.parse("RVR/075 DOF/261215").first?.indicator.rawValue == "RVR")
        let merged = FPLItem18Entry.merged(entries)
        #expect(merged == [FPLItem18Entry(.dof, "261215"), FPLItem18Entry(.rmk, "CALL BEFORE PPR OK/TEL VIA ANT/EBAW")])
    }

    @Test func errors() {
        #expect(throws: FPLParseError.noFlightPlanMessage) { try ICAOFlightPlan.parse("METAR EBAW 151020Z 24010KT") }
        #expect(throws: FPLParseError.noFlightPlanMessage) { try ICAOFlightPlan.parse("") }
        #expect(throws: FPLParseError.missingFields(found: 4)) { try ICAOFlightPlan.parse("(FPL-OOABC-VG-C172/L-SDFGY/S)") }
        #expect(throws: FPLParseError.self) { try ICAOFlightPlan.parse("(FPL-OOABC-QG-C172/L-S/C-EBAW1000-N0105VFR DCT-EBKT0035-0)") }
        #expect(throws: FPLParseError.self) { try ICAOFlightPlan.parse("(FPL-OOABC-VQ-C172/L-S/C-EBAW1000-N0105VFR DCT-EBKT0035-0)") }
        #expect(throws: FPLParseError.self) { try ICAOFlightPlan.parse("(FPL-OOABC-VG-C172-S/C-EBAW1000-N0105VFR DCT-EBKT0035-0)") }
        #expect(throws: FPLParseError.self) { try ICAOFlightPlan.parse("(FPL-OOABC-VG-C172/Q-S/C-EBAW1000-N0105VFR DCT-EBKT0035-0)") }
        #expect(throws: FPLParseError.self) { try ICAOFlightPlan.parse("(FPL-OOABC-VG-C172/L-S/C-EBAW10-N0105VFR DCT-EBKT0035-0)") }
        #expect(throws: FPLParseError.self) { try ICAOFlightPlan.parse("(FPL-OOABC-VG-C172/L-S/C-EBAW1000-FAST DCT-EBKT0035-0)") }
        #expect(throws: FPLParseError.self) { try ICAOFlightPlan.parse("(FPL-OOABC-VG-C172/L-S/C-EBAW1000-N0105VFR DCT-EBKT0075-0)") }
        #expect(throws: FPLParseError.self) { try ICAOFlightPlan.parse("(FPL-OOABC-VG-C172/L-S/C-EBAW1000--EBKT0035-0)") }
        #expect(FPLParseError.missingFields(found: 2).description.contains("2 of the 7"))
    }

    @Test func outOfRangeValuesAreKeptForTheValidator() throws {
        let plan = try ICAOFlightPlan.parse("(FPL-OOABC-VG-C172/L-S/C-EBAW2460-N0105VFR DCT-EBKT0035-DOF/261332)")
        #expect(!plan.eobt.isValid)
        #expect(plan.dateOfFlight?.isValid == false)
        let report = plan.validate()
        #expect(report.contains(.eobtInvalid) && report.contains(.dofInvalid))
    }
}

@Suite struct ATSMessageTests {
    let plan = FPLFixtures.examplePlan

    @Test func delay() {
        let dla = ATSMessage.delay(plan, newEOBT: FPLTimeOfDay(hour: 10, minute: 30))
        #expect(dla.text() == "(DLA-OOABC-EBAW1030-EBKT-DOF/261215)")
        #expect(ATSMessage.delay(plan, newEOBT: FPLFixtures.date(2026, 12, 15, 10, 45)).text() == "(DLA-OOABC-EBAW1045-EBKT-DOF/261215)")
        // Past midnight with a date: the new date is transmitted.
        #expect(ATSMessage.delay(plan, newEOBT: FPLFixtures.date(2026, 12, 16, 0, 15)).text() == "(DLA-OOABC-EBAW0015-EBKT-DOF/261216)")
        var noDOF = plan
        noDOF.dateOfFlight = nil
        #expect(ATSMessage.delay(noDOF, newEOBT: FPLFixtures.date(2026, 12, 15, 11, 0)).text() == "(DLA-OOABC-EBAW1100-EBKT-0)")
    }

    @Test func cancellationDepartureArrival() {
        #expect(ATSMessage.cancellation(plan).text() == "(CNL-OOABC-EBAW1000-EBKT-DOF/261215)")
        #expect(ATSMessage.departure(plan, actualDepartureTime: FPLTimeOfDay(hour: 10, minute: 12)).text()
            == "(DEP-OOABC-EBAW1012-EBKT-DOF/261215)")
        #expect(ATSMessage.departure(plan, actualDeparture: FPLFixtures.date(2026, 12, 15, 10, 7)).text()
            == "(DEP-OOABC-EBAW1007-EBKT-DOF/261215)")
        #expect(ATSMessage.arrival(plan, arrivalTime: FPLTimeOfDay(hour: 10, minute: 42)).text() == "(ARR-OOABC-EBAW-EBKT1042)")
        // Diversion to the alternate: the planned destination is field 16.
        #expect(ATSMessage.arrival(plan, arrivalTime: FPLTimeOfDay(hour: 10, minute: 58), arrivalAerodrome: "EBOS").text()
            == "(ARR-OOABC-EBAW-EBKT-EBOS1058)")
        // ZZZZ destination: field 17 carries the name.
        var zzzz = plan
        zzzz.destinationAerodrome = "ZZZZ"
        zzzz.setOtherInformation(.dest, "MOORSELE 5053N00309E")
        #expect(ATSMessage.arrival(zzzz, arrival: FPLFixtures.date(2026, 12, 15, 10, 40)).text()
            == "(ARR-OOABC-EBAW-ZZZZ1040 MOORSELE 5053N00309E)")
        #expect(ATSMessage.arrival(plan, arrivalTime: FPLTimeOfDay(hour: 11, minute: 2), arrivalAerodrome: "ZZZZ",
                                   arrivalAerodromeName: "Field near Ieper").text()
            == "(ARR-OOABC-EBAW-EBKT-ZZZZ1102 FIELD NEAR IEPER)")
    }

    @Test func changeFromDiff() throws {
        var amended = plan
        amended.cruisingLevel = .altitude(hundredsOfFeet: 25)
        let chg = try #require(ATSMessage.change(original: plan, amended: amended))
        #expect(chg.text(format: .singleLine) == "(CHG-OOABC-EBAW1000-EBKT-DOF/261215-15/N0105A025 DCT KOK DCT)")
        #expect(chg.text() == "(CHG-OOABC-EBAW1000-EBKT-DOF/261215\n-15/N0105A025 DCT KOK DCT)")
        #expect(chg.amendments.first?.amendedFieldType == 15)
        #expect(chg.amendments.first?.amendedContent == "N0105A025 DCT KOK DCT")

        amended.alternateAerodromes = ["EBBR"]
        amended.supplementary.personsOnBoard = .count(3)
        amended.aircraftType = "P28A"
        let multi = try #require(ATSMessage.change(original: plan, amended: amended))
        #expect(multi.amendments.compactMap(\.amendedFieldType) == [9, 15, 16, 19])
        #expect(multi.text(format: .singleLine) == "(CHG-OOABC-EBAW1000-EBKT-DOF/261215-9/P28A/L-15/N0105A025 DCT KOK DCT-16/EBKT0035 EBBR-19/E/0430 P/3 R/VE A/WHITE BLUE C/DUPONT)")
        #expect(ATSMessage.change(original: plan, amended: plan) == nil)
        // Item 19 differences can be excluded.
        var only19 = plan
        only19.supplementary.pilotInCommand = "MARTIN"
        #expect(ATSMessage.change(original: plan, amended: only19, includeSupplementaryInformation: false) == nil)
        // Explicit amendments.
        let explicit = ATSMessage.change(plan, amendments: [ATSMessageField(18, "DOF/261215 REG/OOABC RMK/NEW PIC")])
        #expect(explicit.text(format: .singleLine) == "(CHG-OOABC-EBAW1000-EBKT-DOF/261215-18/DOF/261215 REG/OOABC RMK/NEW PIC)")
    }

    @Test func genericParseOfAssociatedMessages() throws {
        let dla = try #require(ATSMessage.parse("FF TESTAAAA\n(DLA-OOABC-EBAW1030-EBKT-DOF/261215)"))
        #expect(dla.type == .delay)
        #expect(dla.fields == [ATSMessageField(7, "OOABC"), ATSMessageField(13, "EBAW1030"), ATSMessageField(16, "EBKT"),
                               ATSMessageField(18, "DOF/261215")])
        let chg = try #require(ATSMessage.parse("(CHG-OOABC-EBAW1000-EBKT-DOF/261215\n-15/N0105A025 DCT KOK DCT-16/EBKT0035 EBBR)"))
        #expect(chg.amendments.map(\.content) == ["15/N0105A025 DCT KOK DCT", "16/EBKT0035 EBBR"])
        let arr = try #require(ATSMessage.parse("(ARR-OOABC-EBAW-EBKT1042)"))
        #expect(arr.fields.map(\.fieldType) == [7, 13, 17])
        let div = try #require(ATSMessage.parse("(ARR-OOABC-EBAW-EBKT-EBOS1058)"))
        #expect(div.fields.map(\.fieldType) == [7, 13, 16, 17] && div.content(of: 16) == "EBKT")
        // Every builder output parses back to the same message.
        for m in [ATSMessage.cancellation(plan), .departure(plan, actualDepartureTime: FPLTimeOfDay(hour: 10, minute: 12)),
                  .delay(plan, newEOBT: FPLTimeOfDay(hour: 11, minute: 0)), .filedFlightPlan(plan)] {
            #expect(ATSMessage.parse(m.text()) == m)
        }
        #expect(ATSMessage.parse("no message here") == nil)
        #expect(ATSMessage.parse("(DLA-OOABC-EBAW1030-EBKT-0)", expecting: .flightPlan) == nil)
        #expect(ATSMessage.parse("CNL-OOABC-EBAW1000-EBKT-0")?.type == .cancellation)
        #expect(ATSMessage.parse("(FPL-OOABC)")?.aircraftIdentification == "OOABC")
    }

    @Test func aftnTelegram() {
        let text = ATSMessage.cancellation(plan).aftnTelegram(addressees: ["testaaaa", "TESTBBBB"], filingTime: FPLFixtures.date(2026, 12, 15, 9, 5),
                                                             originator: "TESTCCCC")
        #expect(text == "FF TESTAAAA TESTBBBB\n150905 TESTCCCC\n(CNL-OOABC-EBAW1000-EBKT-DOF/261215)")
        let many = ATSMessage.cancellation(plan).aftnTelegram(addressees: (0..<9).map { "TESTAAA\(Character(UnicodeScalar(UInt8(65 + $0))))" },
                                                             filingTime: FPLFixtures.eobt, originator: "")
        let lines = many.components(separatedBy: "\n")
        #expect(lines[0].split(separator: " ").count == 8)   // FF + 7 addressees
        #expect(lines[1].split(separator: " ").count == 2)
        #expect(lines[2] == "151000")
    }
}
