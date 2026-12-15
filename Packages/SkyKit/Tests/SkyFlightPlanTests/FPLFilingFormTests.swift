import Foundation
import Testing
import SkyCore
@testable import SkyFlightPlan

@Suite struct FPLFilingTests {
    let plan = FPLFixtures.examplePlan

    @Test func defaultAddresseesAreEmptyPlaceholders() {
        let defaults = FPLFilingAddressee.defaultAddressees
        #expect(defaults.count == 2)
        #expect(defaults.allSatisfy { $0.address.isEmpty && $0.requiresVerification && !$0.isUsable })
        #expect(defaults.allSatisfy { $0.placeholder.contains("verify in AIP Belgium ENR 1.10 / GEN 3.3") })
        #expect(FPLFilingAddressee.brusselsARO.channel == .email && FPLFilingAddressee.brusselsARO.isEnabled)
        #expect(FPLFilingAddressee.brusselsAROAFTN.channel == .aftn && !FPLFilingAddressee.brusselsAROAFTN.isEnabled)

        let package = FPLFilingPackage.flightPlan(plan)
        #expect(package.emailRecipients.isEmpty && package.aftnAddressees.isEmpty && package.aftnText == nil)
        #expect(package.addresseeWarnings.count == 1)
        #expect(package.addresseeWarnings.first?.contains("AIP Belgium ENR 1.10") == true)
        #expect(package.mailtoURL?.absoluteString.hasPrefix("mailto:?subject=FPL%20OOABC") == true)
    }

    @Test func addresseeValidation() {
        #expect(FPLFilingAddressee(name: "A", address: " fpl@example.org ").isUsable)
        #expect(!FPLFilingAddressee(name: "A", address: "fpl@example").isUsable)
        #expect(!FPLFilingAddressee(name: "A", address: "f pl@example.org").isUsable)
        #expect(!FPLFilingAddressee(name: "A", address: "@example.org").isUsable)
        #expect(!FPLFilingAddressee(name: "A", address: "fpl@example.org", isEnabled: false).isUsable)
        #expect(FPLFilingAddressee(name: "A", channel: .aftn, address: "abcdefgh").isUsable)
        #expect(!FPLFilingAddressee(name: "A", channel: .aftn, address: "ABCDEFG1").isUsable)
        #expect(!FPLFilingAddressee(name: "A", channel: .aftn, address: "ABCDEFG").isUsable)
    }

    @Test func flightPlanPackage() throws {
        let addressees = [
            FPLFilingAddressee(name: "Test office", address: "fpl@example.org"),
            FPLFilingAddressee(name: "Second", address: "nonsense"),
            FPLFilingAddressee(name: "AFTN", channel: .aftn, address: "abcdefgh", requiresVerification: false),
        ]
        let package = FPLFilingPackage.flightPlan(plan, addressees: addressees, contactPhone: " +32 470 00 00 00 ",
                                                  originator: "xxxxxxxx", filingTime: FPLFixtures.date(2026, 12, 15, 8, 5))
        #expect(package.subject == "FPL OOABC EBAW-EBKT DOF 261215 EOBT 1000Z")
        #expect(package.messageText == FPLFixtures.exampleMessage)
        #expect(package.body.hasPrefix(FPLFixtures.exampleMessage + "\n\n"))
        #expect(package.body.hasSuffix(FPLFilingGuidance.generatedByNote))
        #expect(package.summaryText.contains("Route: DCT KOK DCT"))
        #expect(package.summaryText.contains("Contact phone: +32 470 00 00 00"))
        #expect(package.emailRecipients == ["fpl@example.org"])
        #expect(package.aftnAddressees == ["ABCDEFGH"])
        #expect(package.addresseeWarnings.count == 2)
        #expect(package.addresseeWarnings.contains { $0.hasPrefix("Second: \"nonsense\"") })
        #expect(package.addresseeWarnings.contains { $0.hasPrefix("Test office: verify") })
        let telegram = try #require(package.aftnText)
        #expect(telegram.hasPrefix("FF ABCDEFGH\n150805 XXXXXXXX\n(FPL-OOABC-VG\n"))
        let url = try #require(package.mailtoURL)
        #expect(url.absoluteString.hasPrefix("mailto:fpl@example.org?subject=FPL%20OOABC%20EBAW-EBKT"))
        #expect(url.absoluteString.contains("&body=(FPL-OOABC-VG%0A-C172/L-SDFGY/S%0A"))
        #expect(url.absoluteString.contains("%2B32%20470"))
        #expect(!url.absoluteString.contains(" "))
    }

    @Test func associatedMessageSubjects() {
        let dla = FPLFilingPackage(message: .delay(plan, newEOBT: FPLTimeOfDay(hour: 11, minute: 30)), plan: plan)
        #expect(dla.subject == "DLA OOABC EBAW-EBKT DOF 261215 NEW EOBT 1130Z")
        #expect(dla.summaryText.hasPrefix("Delay"))
        let dep = FPLFilingPackage(message: .departure(plan, actualDepartureTime: FPLTimeOfDay(hour: 10, minute: 12)), plan: plan)
        #expect(dep.subject == "DEP OOABC EBAW-EBKT DOF 261215 ATD 1012Z")
        let arr = FPLFilingPackage(message: .arrival(plan, arrivalTime: FPLTimeOfDay(hour: 10, minute: 49)), plan: plan)
        #expect(arr.subject == "ARR OOABC EBAW-EBKT DOF 261215 ATA 1049Z")
        let cnl = FPLFilingPackage(message: .cancellation(plan), plan: plan)
        #expect(cnl.subject == "CNL OOABC EBAW-EBKT DOF 261215 EOBT 1000Z")
    }

    @Test func summaryLines() {
        var p = plan
        p.aircraftType = "ZZZZ"
        p.setOtherInformation(.typ, "SAVANNAH S")
        p.departureAerodrome = "ZZZZ"
        p.setOtherInformation(.dep, "MOORSELE 5053N00309E")
        p.estimatedElapsedTimes = [FPLEstimatedElapsedTime(location: "EHAA", elapsed: FPLDuration(totalMinutes: 20))]
        p.remarks = "PPR OK"
        let lines = FPLFilingPackage.summary(for: p)
        #expect(lines.first == "Flight plan — summary (verify before filing)")
        #expect(lines.contains("Aircraft: OOABC — SAVANNAH S, wake L"))
        #expect(lines.contains("Departure: ZZZZ (MOORSELE 5053N00309E), EOBT 10:00 UTC on 15 DEC 2026"))
        #expect(lines.contains("FIR estimates: EHAA 0:20"))
        #expect(lines.contains("Remarks: PPR OK"))
        #expect(lines.contains("Persons on board: 2"))
        var r = plan
        r.registration = "OOXYZ"
        #expect(FPLFilingPackage.summary(for: r).contains("Aircraft: OOABC — C172, wake L, registration OOXYZ"))
    }

    @Test func guidance() {
        #expect(FPLFilingGuidance.whenRequired.count == 5)
        #expect(FPLFilingGuidance.whenRequiredIntroduction.contains("ENR 1.10"))
        #expect(FPLFilingGuidance.filingTimeNote.contains("60 minutes"))
        #expect(FPLFilingGuidance.closingNote.contains("SERA.4020"))
        let domestic = FPLFilingGuidance.contextualNotes(for: plan)
        #expect(domestic == [FPLFilingGuidance.closingNote])
        var abroad = plan
        abroad.destinationAerodrome = "EHMZ"
        #expect(FPLFilingGuidance.contextualNotes(for: abroad).first?.contains("international border (EBAW → EHMZ)") == true)
        var viaFIR = plan
        viaFIR.estimatedElapsedTimes = [FPLEstimatedElapsedTime(location: "EHAA", elapsed: FPLDuration(totalMinutes: 20))]
        #expect(FPLFilingGuidance.contextualNotes(for: viaFIR).first?.hasPrefix("The route enters another FIR") == true)
        var zzzz = plan
        zzzz.departureAerodrome = "ZZZZ"
        zzzz.flightRules = .vfrThenIFR
        let notes = FPLFilingGuidance.contextualNotes(for: zzzz)
        #expect(notes.count == 3 && notes[0].hasPrefix("ZZZZ") && notes[1].contains("IFR portion"))
        #expect(notes.last == FPLFilingGuidance.closingNote)
    }
}

@Suite struct FPLFormTests {
    @Test func exampleForm() throws {
        let form = ICAOFlightPlanForm(plan: FPLFixtures.examplePlan,
                                      validator: .init(options: .init(referenceDate: FPLFixtures.date(2026, 12, 14))))
        #expect(form.sections.map(\.id) == ["item7", "item8", "item9-10", "item13", "item15", "item16", "item18", "item19"])
        #expect(form.title == "OOABC EBAW–EBKT 1000Z")
        #expect(form.messagePreview == FPLFixtures.exampleMessage)
        #expect(form.canFile && form.errorCount == 0 && form.warningCount == 0)
        #expect(form.field(.aircraftIdentification)?.value == "OOABC")
        #expect(form.field(.flightRules)?.value == "VFR (V)")
        #expect(form.field(.wakeTurbulenceCategory)?.value == "Light (L)")
        #expect(form.field(.comNavEquipment)?.details.count == 5)
        #expect(form.field(.surveillanceEquipment)?.details.first?.hasPrefix("S — ") == true)
        #expect(form.field(.eobt)?.details == ["Date of flight 15 DEC 2026"])
        #expect(form.field(.cruisingLevel)?.value == "VFR")
        #expect(form.field(.totalEET)?.value == "0:35 (0035)")
        #expect(form.field(.alternateAerodromes)?.value == "EBOS")
        let item18 = try #require(form.sections.first { $0.id == "item18" })
        #expect(item18.fields.map(\.id) == [.otherInformation(.dof), .otherInformation(.reg)])
        #expect(form.field(.otherInformation(.dof))?.details == ["15 DEC 2026"])
        #expect(form.field(.endurance)?.value == "4:30 (0430)")
        #expect(form.field(.emergencyRadio)?.value == "VE")
        #expect(form.field(.emergencyRadio)?.details.count == 2)
        #expect(form.field(.survivalEquipment)?.value == "None")
        #expect(form.field(.pilotInCommand)?.value == "DUPONT")
        #expect(form.allFields.allSatisfy { !$0.help.isEmpty && !$0.label.isEmpty })
        #expect(form.allFields.allSatisfy { $0.worstSeverity == nil })
    }

    @Test func issuesAttachToRows() {
        var plan = FPLFixtures.examplePlan
        plan.aircraftIdentification = ""
        plan.route = "DCT 5054N00429E DCT KOK090010 DCT HUL/N0105A035 VFR"
        plan.setOtherInformation(.dof, "BAD")
        plan.supplementary.pilotInCommand = ""
        let form = ICAOFlightPlanForm(plan: plan)
        #expect(!form.canFile && form.errorCount >= 2)
        #expect(form.field(.aircraftIdentification)?.isEmpty == true)
        #expect(form.field(.aircraftIdentification)?.worstSeverity == .error)
        #expect(form.sections.first?.worstSeverity == .error)
        #expect(form.field(.otherInformation(.dof))?.issues.first?.code == .dofInvalid)
        #expect(form.field(.pilotInCommand)?.value == ICAOFlightPlanForm.emptyValue)
        let details = form.field(.route)?.details ?? []
        #expect(details.count == 4)
        #expect(details.last == "Change to VFR")
        #expect(details.first?.hasPrefix("5054N00429E = ") == true)
        #expect(details.contains("KOK radial 090° magnetic, 10 NM"))
        #expect(details.contains("At HUL: 105 kt, 3500 ft"))
    }

    @Test func emptyPlan() {
        let form = ICAOFlightPlanForm(plan: ICAOFlightPlan())
        #expect(!form.canFile)
        #expect(form.field(.departureAerodrome)?.value == ICAOFlightPlanForm.emptyValue)
        #expect(form.field(.endurance)?.value == ICAOFlightPlanForm.emptyValue)
        // Item 18 shows the missing DOF/ row because an issue refers to it.
        #expect(form.field(.otherInformation(.dof))?.issues.isEmpty == false)
        #expect(form.title == "FPL ????–???? 0000Z")
    }
}

@Suite struct FPLRouteResolverTests {
    let database = AviationDatabase(
        airports: [FPLFixtures.ebaw, FPLFixtures.ebkt, FPLFixtures.ebos, FPLFixtures.eblg],
        navaids: [FPLFixtures.kok, FPLFixtures.hul,
                  Navaid(id: "KOK-FAR", ident: "KOK", name: "Far away", type: .vor, frequency: 110, coordinate: Coordinate(-30, 140))],
        reportingPoints: [ReportingPoint(id: "EBAW-N", ident: "NOVEM", name: "November", coordinate: Coordinate(51.25, 4.45))])

    @Test func resolvesExample() throws {
        let resolver = FPLRouteResolver(database: database, magneticModel: FixedMagneticModel(0), date: FPLFixtures.eobt)
        let r = resolver.resolve(FPLFixtures.examplePlan)
        #expect(r.unresolved.isEmpty)
        #expect(r.route.waypoints.map(\.label) == ["EBAW", "KOK", "EBKT"])
        #expect(r.route.waypoints[1].coordinate == FPLFixtures.kok.coordinate)   // nearest KOK, not the far one
        #expect(r.route.alternates.map(\.label) == ["EBOS"])
        #expect(r.route.plannedDeparture == FPLFixtures.eobt)
    }

    @Test func coordinatesBearingsAndLevels() throws {
        var plan = FPLFixtures.examplePlan
        plan.route = "DCT NOVEM DCT 5054N00429E DCT KOK090010 DCT HUL/N0105A035 UL607 XYZ12 DCT"
        let resolver = FPLRouteResolver(database: database, magneticModel: FixedMagneticModel(0), date: FPLFixtures.eobt)
        let r = resolver.resolve(plan)
        #expect(r.unresolved == ["UL607", "XYZ12"])
        let wps = r.route.waypoints
        #expect(wps.map(\.kind) == [.airport, .reportingPoint, .coordinate, .coordinate, .navaid, .airport])
        #expect(abs(wps[2].coordinate.latitude - 50.9) < 1e-9)
        let expected = Geodesy.destination(from: FPLFixtures.kok.coordinate, bearing: 90, distanceNM: 10)
        #expect(Geodesy.distanceNM(wps[3].coordinate, expected) < 0.01)
        #expect(wps[4].legAltitudeFt == 3500)
        // With 2° E variation the true bearing is 092°.
        let east = FPLRouteResolver(database: database, magneticModel: FixedMagneticModel(2), date: FPLFixtures.eobt).resolve(plan)
        let rotated = Geodesy.destination(from: FPLFixtures.kok.coordinate, bearing: 92, distanceNM: 10)
        #expect(Geodesy.distanceNM(east.route.waypoints[3].coordinate, rotated) < 0.01)
    }

    @Test func zzzzAerodromesAndUnknowns() {
        var plan = FPLFixtures.examplePlan
        plan.departureAerodrome = "ZZZZ"
        plan.setOtherInformation(.dep, "MOORSELE 5053N00309E")
        plan.destinationAerodrome = "EBXX"
        plan.alternateAerodromes = ["ZZZZ", "EBLG"]
        plan.setOtherInformation(.altn, "FIELD 5057N00524E")
        let r = FPLRouteResolver(database: database).resolve(plan)
        #expect(r.route.waypoints.first?.name == "MOORSELE")
        #expect(r.route.waypoints.first?.kind == .coordinate)
        #expect(r.unresolved == ["EBXX"])
        #expect(r.route.alternates.map(\.kind) == [.coordinate, .airport])

        var missing = plan
        missing.setOtherInformation(.dep, nil)
        missing.setOtherInformation(.altn, nil)
        let m = FPLRouteResolver(database: database).resolve(missing)
        #expect(m.unresolved == ["ZZZZ", "EBXX", "ZZZZ"])
        #expect(m.route.waypoints.map(\.label) == ["KOK"])
    }
}
