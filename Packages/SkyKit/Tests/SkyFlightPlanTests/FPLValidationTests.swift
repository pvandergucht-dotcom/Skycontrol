import Foundation
import Testing
import SkyCore
@testable import SkyFlightPlan

@Suite struct FPLValidationTests {
    let base = FPLFixtures.examplePlan

    func codes(_ plan: ICAOFlightPlan, _ options: ICAOFlightPlanValidator.Options = .init()) -> Set<FPLValidationIssue.Code> {
        Set(ICAOFlightPlanValidator(options: options).validate(plan).issues.map(\.code))
    }

    @Test func exampleIsFileable() {
        let report = base.validate(options: .init(referenceDate: FPLFixtures.date(2026, 12, 14, 18, 0)))
        #expect(report.isFileable)
        #expect(report.errors.isEmpty && report.warnings.isEmpty)
        // S + Y: no 8.33 info; colour, pilot, persons all present.
        #expect(report.issues.isEmpty)
    }

    @Test func identification() {
        var p = base
        p.aircraftIdentification = "OO-ABC"
        #expect(codes(p).contains(.identificationInvalidCharacters))
        p.aircraftIdentification = "OOABCDEF"
        #expect(codes(p).contains(.identificationTooLong))
        p.aircraftIdentification = " "
        let report = p.validate()
        #expect(report.contains(.identificationMissing))
        #expect(report.issue(.identificationMissing)?.field == .aircraftIdentification)
        #expect(report.issue(.identificationMissing)?.severity == .error)
        #expect(!report.isFileable)
    }

    @Test func aircraftTypeAndZZZZ() {
        var p = base
        p.aircraftType = "ZZZZ"
        #expect(codes(p).contains(.aircraftTypeZZZZWithoutTYP))
        p.setOtherInformation(.typ, "SAVANNAH S")
        #expect(!codes(p).contains(.aircraftTypeZZZZWithoutTYP))
        p.aircraftType = "C172"
        #expect(codes(p).contains(.typWithoutZZZZ))
        p.aircraftType = "C1725"
        #expect(codes(p).contains(.aircraftTypeInvalid))
        p.aircraftType = "1C72"
        #expect(codes(p).contains(.aircraftTypeInvalid))
        p.aircraftType = ""
        #expect(codes(p).contains(.aircraftTypeMissing))
        p.aircraftType = "C172"
        p.numberOfAircraft = 0
        #expect(codes(p).contains(.numberOfAircraftInvalid))
    }

    @Test func comNavEquipment() {
        var p = base
        p.comNavEquipment = ""
        #expect(codes(p).contains(.comNavMissing))
        p.comNavEquipment = "SQ"
        #expect(codes(p).contains(.comNavInvalidDesignator))
        p.comNavEquipment = "SE"           // E alone is not a designator (E1–E3 are)
        #expect(codes(p).contains(.comNavInvalidDesignator))
        p.comNavEquipment = "NS"
        #expect(codes(p).contains(.comNavNoneCombined))
        p.comNavEquipment = "SDDY"
        #expect(codes(p).contains(.comNavDuplicate))
        p.comNavEquipment = "SVOY"
        #expect(codes(p).contains(.comNavRedundantWithStandard))
        p.comNavEquipment = "DFG"
        let c = codes(p)
        #expect(c.contains(.comNavNoVHF) && !c.contains(.comNavNo833))
        p.comNavEquipment = "SDFG"
        #expect(codes(p).contains(.comNavNo833))
        p.comNavEquipment = "N"
        #expect(!codes(p).contains(.comNavNoVHF))
        p.comNavEquipment = "SYW"
        #expect(codes(p).contains(.comNavIFROnly))
    }

    @Test func pbnAndRConsistency() {
        var p = base
        p.comNavEquipment = "SDGRY"
        #expect(codes(p).contains(.comNavRWithoutPBN))
        p.setOtherInformation(.pbn, "B2D2")
        var c = codes(p)
        #expect(!c.contains(.comNavRWithoutPBN) && !c.contains(.pbnSensorMismatch) && c.contains(.pbnOnVFR))
        p.comNavEquipment = "SDGY"
        #expect(codes(p).contains(.pbnWithoutR))
        p.comNavEquipment = "SRY"         // no G for B2/D2, no D
        p.setOtherInformation(.pbn, "B2D3")
        let report = p.validate()
        #expect(report.contains(.pbnSensorMismatch))
        #expect(report.issue(.pbnSensorMismatch)?.message.contains("G, D") == true)
        p.setOtherInformation(.pbn, "B4")  // VOR/DME: S covers O, D still missing
        #expect(p.validate().issue(.pbnSensorMismatch)?.message.hasSuffix(": D.") == true)
        p.setOtherInformation(.pbn, "B2X9")
        c = codes(p)
        #expect(c.contains(.pbnInvalidDescriptor))
        p.setOtherInformation(.pbn, "A1B1B2B3B4B5C1C2D1")
        #expect(codes(p).contains(.pbnTooManyDescriptors))
    }

    @Test func zRequiresDetails() {
        var p = base
        p.comNavEquipment = "SDFGYZ"
        #expect(codes(p).contains(.comNavZWithoutDetails))
        p.setOtherInformation(.nav, "SBAS")
        #expect(!codes(p).contains(.comNavZWithoutDetails))
        p.comNavEquipment = "SDFGY"
        #expect(codes(p).contains(.equipmentDetailsWithoutZ))
    }

    @Test func surveillanceEquipment() {
        var p = base
        p.surveillanceEquipment = ""
        #expect(codes(p).contains(.surveillanceMissing))
        p.surveillanceEquipment = "SQ"
        #expect(codes(p).contains(.surveillanceInvalidDesignator))
        p.surveillanceEquipment = "NS"
        #expect(codes(p).contains(.surveillanceNoneCombined))
        p.surveillanceEquipment = "CS"
        #expect(codes(p).contains(.surveillanceMultipleTransponders))
        p.surveillanceEquipment = "EB1B1"
        #expect(codes(p).contains(.surveillanceDuplicate))
        p.surveillanceEquipment = "N"
        #expect(codes(p).contains(.surveillanceNone))
        p.surveillanceEquipment = "ACEHILPSXB1B2U1U2V1V2D1G1"
        #expect(codes(p).contains(.surveillanceTooLong))
        p.surveillanceEquipment = "EB1"
        #expect(codes(p).isDisjoint(with: [.surveillanceInvalidDesignator, .surveillanceMultipleTransponders]))
    }

    @Test func departureAndDestinationZZZZ() {
        var p = base
        p.departureAerodrome = "ZZZZ"
        #expect(codes(p).contains(.departureZZZZWithoutDEP))
        p.setOtherInformation(.dep, "BRASSCHAAT 5119N00431E")
        #expect(!codes(p).contains(.departureZZZZWithoutDEP))
        p.departureAerodrome = "EBAW"
        #expect(codes(p).contains(.depWithoutZZZZ))
        p.departureAerodrome = "AFIL"
        p.setOtherInformation(.dep, nil)
        #expect(codes(p).contains(.departureAFILWithoutDEP))
        p.departureAerodrome = "EBA"
        #expect(codes(p).contains(.departureInvalid))
        p.departureAerodrome = ""
        #expect(codes(p).contains(.departureMissing))

        var d = base
        d.destinationAerodrome = "ZZZZ"
        #expect(codes(d).contains(.destinationZZZZWithoutDEST))
        d.setOtherInformation(.dest, "MOORSELE 5053N00309E")
        #expect(!codes(d).contains(.destinationZZZZWithoutDEST))
        d.destinationAerodrome = "EBKT"
        #expect(codes(d).contains(.destWithoutZZZZ))
        d.destinationAerodrome = "EB1T"
        #expect(codes(d).contains(.destinationInvalid))
        d.destinationAerodrome = ""
        #expect(codes(d).contains(.destinationMissing))
    }

    @Test func eobtAndEET() {
        var p = base
        p.eobt = FPLTimeOfDay(hour: 24, minute: 0)
        #expect(codes(p).contains(.eobtInvalid))
        p.eobt = FPLTimeOfDay(hour: 12, minute: 60)
        #expect(codes(p).contains(.eobtInvalid))
        p.eobt = FPLTimeOfDay(hour: 23, minute: 59)
        #expect(!codes(p).contains(.eobtInvalid))
        p.totalEET = .zero
        #expect(codes(p).contains(.totalEETZero))
        p.totalEET = FPLDuration(totalMinutes: 6000)
        #expect(codes(p).contains(.totalEETTooLong))
    }

    @Test func alternates() {
        var p = base
        p.alternateAerodromes = ["EBOS", "EBLG", "EBCI"]
        #expect(codes(p).contains(.tooManyAlternates))
        p.alternateAerodromes = ["EBKT"]
        #expect(codes(p).contains(.alternateSameAsDestination))
        p.alternateAerodromes = ["ZZZZ"]
        #expect(codes(p).contains(.alternateZZZZWithoutALTN))
        p.setOtherInformation(.altn, "KIEWIT 5057N00524E")
        #expect(!codes(p).contains(.alternateZZZZWithoutALTN))
        p.alternateAerodromes = ["EBOS"]
        #expect(codes(p).contains(.altnWithoutZZZZ))
        p.alternateAerodromes = ["EB-OS"]
        #expect(codes(p).contains(.alternateInvalid))
        p.alternateAerodromes = []
        #expect(!codes(p).contains(.alternateInvalid))
    }

    @Test func speedAndLevel() {
        var p = base
        p.cruisingSpeed = .knots(0)
        #expect(codes(p).contains(.speedInvalid))
        p.cruisingSpeed = .knots(260)
        #expect(codes(p).contains(.speedHighForVFR))
        p.cruisingSpeed = .knots(105)
        p.cruisingLevel = .altitude(hundredsOfFeet: 0)
        #expect(codes(p).contains(.levelInvalid))
        p.cruisingLevel = .flightLevel(205)
        #expect(codes(p).contains(.levelAboveVFRLimit))
        p.cruisingLevel = .flightLevel(60)
        #expect(codes(p).contains(.levelVFRNotSemicircular))
        p.cruisingLevel = .flightLevel(55)
        #expect(codes(p).isDisjoint(with: [.levelVFRNotSemicircular, .levelAboveVFRLimit]))
        p.cruisingLevel = .altitude(hundredsOfFeet: 25)
        #expect(!codes(p).contains(.levelVFRNotSemicircular))
        p.flightRules = .ifr
        p.cruisingLevel = .vfr
        #expect(codes(p).contains(.levelVFRForIFR))
    }

    @Test func routeTokens() {
        var p = base
        p.route = ""
        #expect(codes(p).contains(.routeMissing))
        p.route = "DCT KOK 12AB DCT"
        let report = p.validate()
        #expect(report.contains(.routeInvalidToken))
        #expect(report.issue(.routeInvalidToken)?.message.contains("12AB") == true)
        p.route = "DCT DCT KOK"
        #expect(codes(p).contains(.routeConsecutiveDCT))
        p.route = "DCT KOK UL607 HUL"
        #expect(codes(p).contains(.routeATSRouteOnVFR))
        p.route = "DCT KOK T DCT"
        #expect(codes(p).contains(.routeTruncationNotLast))
        p.route = "DCT KOK400010 DCT"
        #expect(codes(p).contains(.routeBearingInvalid))
        p.route = "DCT HUL/N0000A035 DCT"
        #expect(codes(p).contains(.speedInvalid))
        p.route = "DCT HUL/N0105F210 DCT"
        #expect(codes(p).contains(.levelAboveVFRLimit))
        p.route = "C/48N050W/M082F290F350"
        #expect(codes(p).contains(.routeCruiseClimbOnVFR))
    }

    @Test func flightRuleChanges() {
        var p = base
        p.flightRules = .vfrThenIFR
        p.route = "DCT HUL DCT"
        #expect(codes(p).contains(.flightRulesChangeMissing))
        p.route = "DCT HUL/N0105F070 IFR DCT"
        #expect(!codes(p).contains(.flightRulesChangeMissing))
        p.flightRules = .ifrThenVFR
        p.cruisingLevel = .flightLevel(70)
        #expect(codes(p).contains(.flightRulesChangeMissing))
        p.route = "DCT HUL VFR DCT"
        #expect(!codes(p).contains(.flightRulesChangeMissing))
        p.flightRules = .ifr
        #expect(codes(p).contains(.flightRulesChangeUnexpected))
        p.flightRules = .vfr
        p.cruisingLevel = .vfr
        p.route = "DCT HUL IFR DCT"
        #expect(codes(p).contains(.flightRulesChangeUnexpected))
    }

    @Test func item18Rules() {
        var p = base
        p.otherInformation.append(FPLItem18Entry(.rmk, "A"))
        p.otherInformation.append(FPLItem18Entry(.rmk, "B"))
        p.otherInformation.append(FPLItem18Entry(.sel, ""))
        p.otherInformation.append(FPLItem18Entry(FPLItem18Indicator("XYZ"), "TEST"))
        p.otherInformation.append(FPLItem18Entry(.opr, "AÉROCLUB (BRUSSELS)"))
        p.otherInformation.append(FPLItem18Entry(.per, "A"))
        let report = p.validate()
        let dups = report.issues.filter { $0.code == .item18DuplicateIndicator }
        #expect(dups.count == 1 && dups.first?.field == .otherInformation(.rmk))
        #expect(report.contains(.item18EmptyValue))
        #expect(report.contains(.item18NonStandardIndicator))
        #expect(report.issue(.item18TextWillChange)?.explanation.hasSuffix("AEROCLUB BRUSSELS.") == true)
        #expect(report.contains(.ifrOnlyIndicatorOnVFR))

        var q = base
        q.setOtherInformation(.dof, "261332")
        #expect(codes(q).contains(.dofInvalid))
        q.setOtherInformation(.dof, "2612")
        #expect(codes(q).contains(.dofInvalid))
        q.setOtherInformation(.dof, nil)
        #expect(codes(q).contains(.dofMissing))
        q.setOtherInformation(.dof, "261215")
        #expect(codes(q, .init(referenceDate: FPLFixtures.date(2026, 12, 16, 8, 0))).contains(.dofInPast))
        #expect(codes(q, .init(referenceDate: FPLFixtures.date(2026, 12, 8, 8, 0))).contains(.dofFarAhead))
        #expect(codes(q, .init(referenceDate: FPLFixtures.date(2026, 12, 10, 8, 0))).isDisjoint(with: [.dofFarAhead, .dofInPast]))

        q.setOtherInformation(.eet, "EHAA0035 LFFF")
        #expect(codes(q).contains(.eetInvalid))
        q.setOtherInformation(.eet, "EHAA0040")
        #expect(codes(q).contains(.eetExceedsTotal))
        q.setOtherInformation(.eet, "EHAA0020")
        #expect(codes(q).isDisjoint(with: [.eetInvalid, .eetExceedsTotal]))

        q.otherInformation = [FPLItem18Entry(.reg, "OO-ABC")]
        #expect(codes(q).contains(.regInvalid))
        q.otherInformation = [FPLItem18Entry(.reg, "OOXYZ")]
        #expect(codes(q).contains(.regDiffersFromIdentification))
        q.otherInformation = [FPLItem18Entry(.sel, "AB1D")]
        #expect(codes(q).contains(.selInvalid))
        q.otherInformation = [FPLItem18Entry(.code, "44A1BG")]
        #expect(codes(q).contains(.aircraftAddressInvalid))
        q.otherInformation = [FPLItem18Entry(.code, "44a1b2")]
        #expect(!codes(q).contains(.aircraftAddressInvalid))
        q.otherInformation = [FPLItem18Entry(.sts, "HOSP PRIVATE")]
        #expect(codes(q).contains(.stsUnknown))
        q.otherInformation = [FPLItem18Entry(.per, "F")]
        #expect(codes(q).contains(.perInvalid))
        q.otherInformation = [FPLItem18Entry(.dle, "KOK0030 HUL")]
        #expect(codes(q).contains(.dleInvalid))
        q.otherInformation = [FPLItem18Entry(.dle, "KOK0030")]
        #expect(!codes(q).contains(.dleInvalid))
    }

    @Test func item19Rules() {
        var p = base
        p.supplementary.endurance = FPLDuration(totalMinutes: 30)
        #expect(codes(p).contains(.enduranceLessThanEET))
        p.supplementary.endurance = FPLDuration(totalMinutes: 60)       // 35 + 30 = 65 > 60
        #expect(codes(p).contains(.enduranceBelowReserve))
        p.supplementary.endurance = FPLDuration(totalMinutes: 65)
        #expect(!codes(p).contains(.enduranceBelowReserve))
        #expect(codes(p, .init(minimumReserveMinutes: 45)).contains(.enduranceBelowReserve))
        p.supplementary.endurance = nil
        #expect(codes(p).contains(.enduranceMissing))

        p.supplementary.personsOnBoard = nil
        #expect(codes(p).contains(.personsMissing))
        #expect(!codes(p, .init(requirePersonsOnBoard: false)).contains(.personsMissing))
        p.supplementary.personsOnBoard = .count(0)
        #expect(codes(p).contains(.personsInvalid))
        p.supplementary.personsOnBoard = .count(-2)
        #expect(codes(p).contains(.personsInvalid))
        p.supplementary.personsOnBoard = .toBeNotified
        #expect(codes(p).isDisjoint(with: [.personsInvalid, .personsMissing]))

        p.supplementary.pilotInCommand = "--"
        #expect(codes(p).contains(.pilotMissing))
        p.supplementary.aircraftColourAndMarkings = ""
        #expect(codes(p).contains(.colourMissing))
        p.supplementary.dinghies = .init(number: 0, totalCapacity: 4, colour: "RED")
        #expect(codes(p).contains(.dinghiesInvalid))
        p.supplementary.dinghies = .init(number: 1, totalCapacity: 4, colour: "")
        #expect(codes(p).contains(.dinghiesInvalid))
        p.supplementary.dinghies = .init(number: 1, totalCapacity: 4, colour: "RED")
        #expect(!codes(p).contains(.dinghiesInvalid))
        p.supplementary.pilotInCommand = "Dupont-Lefèvre"
        #expect(codes(p).contains(.item19TextWillChange))
    }

    @Test func reportOrderingAndLookup() {
        var p = base
        p.aircraftIdentification = ""
        p.supplementary.pilotInCommand = ""
        p.supplementary.aircraftColourAndMarkings = ""
        let report = p.validate()
        #expect(report.issues.map(\.severity) == report.issues.map(\.severity).sorted(by: >))
        #expect(report.errors.count == 1 && report.warnings.count == 1 && report.infos.count == 1)
        #expect(report.issues(forItem: 19).count == 2)
        #expect(report.issues(for: .pilotInCommand).first?.code == .pilotMissing)
        #expect(Set(report.issues.map(\.id)).count == report.issues.count)
        #expect(FPLValidationIssue.Severity.error > .warning && FPLValidationIssue.Severity.warning > .info)
    }
}
