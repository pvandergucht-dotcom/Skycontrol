import Foundation
import Testing
import SkyCore
@testable import SkyFlightPlan

@Suite struct FPLRouteElementTests {
    @Test func classification() {
        #expect(FPLRouteElement(token: "DCT") == .direct)
        #expect(FPLRouteElement(token: "dct") == .direct)
        #expect(FPLRouteElement(token: "KOK") == .point(.designator("KOK")))
        #expect(FPLRouteElement(token: "ABUSO") == .point(.designator("ABUSO")))
        #expect(FPLRouteElement(token: "VFR") == .changeToVFR)
        #expect(FPLRouteElement(token: "IFR") == .changeToIFR)
        #expect(FPLRouteElement(token: "T") == .truncation)
        #expect(FPLRouteElement(token: "UL607") == .atsRoute("UL607"))
        #expect(FPLRouteElement(token: "Y863") == .atsRoute("Y863"))
        #expect(FPLRouteElement(token: "KOK2A") == .atsRoute("KOK2A"))
        #expect(FPLRouteElement(token: "C/48N050W/M082F290F350") == .cruiseClimb("C/48N050W/M082F290F350"))
        #expect(FPLRouteElement(token: "KOK180040") == .point(.bearingDistance(point: "KOK", magneticBearing: 180, distanceNM: 40)))
        #expect(FPLRouteElement(token: "HUL/N0105A035")
            == .pointWithSpeedAndLevel(.designator("HUL"), speed: .knots(105), level: .altitude(hundredsOfFeet: 35)))
        #expect(FPLRouteElement(token: "HUL/XX") == .unrecognized("HUL/XX"))
        #expect(FPLRouteElement(token: "12AB") == .unrecognized("12AB"))
        #expect(FPLRouteElement(token: "K") == .unrecognized("K"))
        #expect(FPLRouteElement(token: "5099N00429E") == .unrecognized("5099N00429E"))   // 99 minutes
        #expect(FPLRouteElement(token: "TOOLONGNAME") == .unrecognized("TOOLONGNAME"))
        #expect(!FPLRouteElement.unrecognized("X").isRecognized && FPLRouteElement.direct.isRecognized)
    }

    @Test func coordinates() throws {
        let c = try #require(FPLSignificantPoint.parseCoordinate("5054N00429E"))
        #expect(abs(c.latitude - (50 + 54.0 / 60)) < 1e-12 && abs(c.longitude - (4 + 29.0 / 60)) < 1e-12)
        let w = try #require(FPLSignificantPoint.parseCoordinate("5130S00015W"))
        #expect(abs(w.latitude + 51.5) < 1e-12 && abs(w.longitude + 0.25) < 1e-12)
        let d = try #require(FPLSignificantPoint.parseCoordinate("50N004E"))
        #expect(d == Coordinate(50, 4))
        #expect(FPLSignificantPoint.parseCoordinate("9100N00000E") == nil)
        #expect(FPLSignificantPoint.parseCoordinate("5000N18100E") == nil)
        #expect(FPLSignificantPoint.parseCoordinate("5060N00429E") == nil)
        #expect(FPLSignificantPoint.parseCoordinate("5054X00429E") == nil)
        #expect(FPLSignificantPoint.parseCoordinate("") == nil)
        // Builder notation rounds to whole minutes and round-trips.
        let p = FPLSignificantPoint(coordinate: Coordinate(50.9014, 4.4844))
        #expect(p.text == "5054N00429E")
        #expect(FPLSignificantPoint(text: p.text)?.text == p.text)
        #expect(FPLSignificantPoint(text: p.text)?.coordinate == Coordinate(50.9, 4 + 29.0 / 60))
        #expect(FPLSignificantPoint(text: "5054N00429E")?.coordinate != nil)
        #expect(FPLSignificantPoint(text: "KOK")?.designator == "KOK")
        #expect(FPLSignificantPoint(text: "KOK090020")?.designator == "KOK")
        #expect(FPLSignificantPoint(text: "K") == nil)
    }

    @Test func parseAndRegenerateRouteText() {
        let route = "DCT KOK DCT 5054N00429E DCT HUL/N0105A035 DCT KOK090020 VFR"
        let elements = FPLRouteElement.parse(route)
        #expect(elements.count == 9)
        #expect(FPLRouteElement.text(elements) == route)
        #expect(elements[3].significantPoint?.coordinate != nil)
        #expect(FPLRouteElement.parse("").isEmpty)
        #expect(FPLRouteElement.parse("  dct\n(kok)  ") == [.direct, .point(.designator("KOK"))])
    }
}

@Suite struct FPLItem19Tests {
    @Test func formatsInFormOrderAndParsesBack() {
        let s = FPLSupplementaryInformation(
            endurance: FPLDuration(hours: 3, minutes: 5), personsOnBoard: .count(4), emergencyRadios: [.elt, .uhf],
            survivalEquipment: [.jungle, .desert], lifeJackets: [.vhf, .light],
            dinghies: .init(number: 1, totalCapacity: 4, covered: false, colour: "orange"),
            aircraftColourAndMarkings: "white/red", remarks: "ELT 406", pilotInCommand: "Jansens")
        #expect(s.text == "E/0305 P/4 R/UE S/DJ J/LV D/1 4 ORANGE A/WHITE RED N/ELT 406 C/JANSENS")
        let back = FPLSupplementaryInformation.parse(s.text)
        #expect(back.text == s.text)
        #expect(back.dinghies == .init(number: 1, totalCapacity: 4, covered: false, colour: "ORANGE"))
        #expect(FPLSupplementaryInformation().isEmpty)
        #expect(FPLSupplementaryInformation(personsOnBoard: .toBeNotified).text == "P/TBN")
    }

    @Test func lenientParsing() {
        let s = FPLSupplementaryInformation.parse("junk E/0430 P/002 R/VQE A/WHITE BLUE TAIL C/DE SMET")
        #expect(s.endurance == FPLDuration(hours: 4, minutes: 30))
        #expect(s.personsOnBoard == .count(2))
        #expect(s.emergencyRadios == [.vhf, .elt])
        #expect(s.aircraftColourAndMarkings == "WHITE BLUE TAIL")
        #expect(s.pilotInCommand == "DE SMET")
        let bad = FPLSupplementaryInformation.parse("E/45 P/MANY D/X")
        #expect(bad.endurance == nil && bad.personsOnBoard == nil && bad.dinghies == nil)
        #expect(FPLSupplementaryInformation.PersonsOnBoard(text: "TBN") == .toBeNotified)
        #expect(FPLSupplementaryInformation.PersonsOnBoard.count(1500).text == "999")
    }
}

@Suite struct FPLEstimatedElapsedTimeTests {
    @Test func parsing() throws {
        #expect(FPLEstimatedElapsedTime(text: "EHAA0035") == FPLEstimatedElapsedTime(location: "EHAA", elapsed: FPLDuration(totalMinutes: 35)))
        #expect(FPLEstimatedElapsedTime(text: "KOK0012")?.location == "KOK")
        #expect(FPLEstimatedElapsedTime(text: "5130N00400E0020")?.location == "5130N00400E")
        #expect(FPLEstimatedElapsedTime(text: "EHAA35") == nil)
        #expect(FPLEstimatedElapsedTime(text: "EHAA0075") == nil)
        #expect(FPLEstimatedElapsedTime(text: "E0035") == nil)
        #expect(FPLEstimatedElapsedTime(text: "KOK0900200035") == nil)
        let list = try #require(FPLEstimatedElapsedTime.parseList("EHAA0035 LFFF0050"))
        #expect(FPLEstimatedElapsedTime.listText(list) == "EHAA0035 LFFF0050")
        #expect(FPLEstimatedElapsedTime.parseList("EHAA0035 BAD") == nil)
        var plan = FPLFixtures.examplePlan
        plan.estimatedElapsedTimes = list
        #expect(plan.otherInformation(.eet) == "EHAA0035 LFFF0050")
        #expect(plan.estimatedElapsedTimes == list)
        plan.estimatedElapsedTimes = []
        #expect(plan.otherInformation(.eet) == nil)
    }

    @Test func item18Accessors() {
        var plan = FPLFixtures.examplePlan
        plan.registration = "OO-XYZ"
        #expect(plan.registration == "OOXYZ")
        plan.setOtherInformation(.rmk, "  ppr   ok ")
        #expect(plan.remarks == "ppr ok")
        plan.setOtherInformation(.rmk, "   ")
        #expect(plan.remarks == nil)
        plan.otherInformation.append(FPLItem18Entry(.rmk, "A"))
        plan.otherInformation.append(FPLItem18Entry(.rmk, "B"))
        #expect(plan.otherInformation(.rmk) == "A B")
        plan.dateOfFlight = FPLDateOfFlight(year: 2027, month: 1, day: 2)
        #expect(plan.otherInformation(.dof) == "270102")
        #expect(plan.otherInformation.map(\.indicator) == [.dof, .reg, .rmk, .rmk])
    }
}

@Suite struct FPLEquipmentCodesTests {
    @Test func splitting() {
        #expect(FPLEquipmentCodes.splitComNav("SDFGY") == ["S", "D", "F", "G", "Y"])
        #expect(FPLEquipmentCodes.splitComNav("SE2E3J1M1P2RY") == ["S", "E2", "E3", "J1", "M1", "P2", "R", "Y"])
        #expect(FPLEquipmentCodes.splitComNav("s d") == ["S", "D"])
        #expect(FPLEquipmentCodes.splitSurveillance("EB1") == ["E", "B1"])
        #expect(FPLEquipmentCodes.splitSurveillance("SB2U1D1") == ["S", "B2", "U1", "D1"])
        #expect(FPLEquipmentCodes.splitPBN("B2D2S1") == ["B2", "D2", "S1"])
        #expect(FPLEquipmentCodes.splitPBN("B2D") == ["B2", "D"])
        #expect(FPLEquipmentCodes.describeComNav("SY").first == "S — Standard equipment: VHF RTF, VOR and ILS")
        #expect(FPLEquipmentCodes.describeSurveillance("Q").first == "Q — unknown designator")
        #expect(FPLEquipmentCodes.describePBN("B2").first == "B2 — RNAV 5 GNSS")
    }
}
