import Foundation
import Testing
import SkyCore
@testable import SkyAircraft

@Suite struct AircraftTemplatesTests {
    @Test func libraryContents() {
        #expect(AircraftTemplates.all.count == 15)
        #expect(Set(AircraftTemplates.all.map(\.id)).count == 15)
        #expect(Set(AircraftTemplates.all.map(\.profile.id)).count == 15)
        let types = AircraftTemplates.all.map(\.icaoType)
        #expect(types == ["C152", "C172", "C182", "P28A", "P28A", "DR40", "DR40", "DV20", "DA40", "P208", "ZZZZ",
                          "SR20", "SR22", "C42", "J3"])
    }

    @Test(arguments: AircraftTemplates.all)
    func internallyConsistent(_ t: AircraftTemplates.Template) throws {
        let wb = t.profile.weightBalance
        let perf = t.profile.performance
        // Notes flag the values as typical.
        #expect(t.profile.notes?.hasPrefix(AircraftTemplates.disclaimer) == true)
        #expect(t.profile.notes?.contains("Typical values — replace with the aircraft's own POH / weighing report.") == true)
        #expect(!t.caveats.isEmpty)
        // ICAO designator: 2–4 upper-case letters/digits; ZZZZ needs a TYP/ remark.
        #expect((2...4).contains(t.icaoType.count))
        #expect(t.icaoType.allSatisfy { $0.isUppercase || $0.isNumber })
        #expect(t.icaoType != "ZZZZ" || t.fplTypeRemark?.isEmpty == false)
        #expect(t.profile.icaoType == t.icaoType)
        #expect(t.profile.model == t.displayName)
        // Masses.
        #expect(wb.emptyMass > 0 && wb.emptyMass < wb.maxTakeoffMass)
        #expect(wb.maxTakeoffMass - wb.emptyMass > 0.2 * wb.maxTakeoffMass * 0.5)   // a useful load exists
        if let mlm = wb.maxLandingMass { #expect(mlm <= wb.maxTakeoffMass) }
        if let ramp = wb.maxRampMass { #expect(ramp >= wb.maxTakeoffMass) }
        // Envelopes: non-degenerate, the first reaches MTOM, none above it, empty arm within the arm range.
        #expect(!wb.envelopes.isEmpty)
        for env in wb.envelopes {
            let shape = try #require(WeightBalanceEnvelopeShape(env))
            #expect(shape.maxY <= wb.maxTakeoffMass + 1e-9)
            #expect(shape.spanX > 0 && shape.spanY > 0)
        }
        let first = try #require(WeightBalanceEnvelopeShape(wb.envelopes[0]))
        #expect(near(first.maxY, wb.maxTakeoffMass, 1e-9))
        #expect(first.minY <= wb.emptyMass + 200)
        // Stations: unique ids, at least one seat, one fuel station; fuel capacities add up to usable fuel.
        #expect(Set(wb.stations.map(\.id)).count == wb.stations.count)
        #expect(wb.stations.contains { $0.kind == .seat })
        #expect(wb.stations.contains { $0.kind == .baggage })
        let tanks = wb.stations.filter { $0.kind == .fuel }
        #expect(!tanks.isEmpty)
        #expect(tanks.allSatisfy { ($0.fuelCapacityL ?? 0) > 0 })
        #expect(near(tanks.reduce(0) { $0 + ($1.fuelCapacityL ?? 0) }, t.profile.fuel.usableL, 0.5))
        #expect(wb.stations.allSatisfy { $0.arm.isFinite && !$0.name.isEmpty })
        // Combined limits refer to stations of the profile.
        let ids = Set(wb.stations.map(\.id))
        #expect(t.combinedLimits.allSatisfy { $0.stationIDs.allSatisfy(ids.contains) && $0.maxMass > 0 })
        // Performance sanity.
        #expect(perf.vsoKIAS < perf.vrKIAS && perf.vrKIAS <= perf.vxKIAS + 10)
        #expect(perf.vxKIAS < perf.vyKIAS || near(perf.vxKIAS, perf.vyKIAS))
        #expect(perf.vyKIAS < perf.vneKIAS && perf.bestGlideKIAS > perf.vsoKIAS)
        #expect(perf.takeoffGroundRollM < perf.takeoffDistance50ftM)
        #expect(perf.landingGroundRollM < perf.landingDistance50ftM)
        #expect(perf.cruiseTASKt > perf.climbTASKt * 0.9 && perf.cruiseFuelLph > 0)
        #expect(perf.glideRatio >= 6 && perf.maxCrosswindKt > 0)
        #expect(t.profile.fuel.usableL > 0 && t.profile.fuel.density > 0)
        #expect(t.profile.cruiseEnduranceHours > 2)
    }

    /// Pilot on the first seat (its default mass) and half fuel: every template must be legal.
    @Test(arguments: AircraftTemplates.all)
    func typicalLoadIsWithinLimits(_ t: AircraftTemplates.Template) {
        let wb = t.profile.weightBalance
        var sheet = WeightBalanceLoadSheet(profile: wb, taxiFuelL: t.profile.performance.taxiFuelL, tripFuelL: 10)
        for tank in wb.stations where tank.kind == .fuel { sheet.setFuel((tank.fuelCapacityL ?? 0) / 2, at: tank.id) }
        #expect(sheet.totalPayloadMass > 0)
        let r = t.weightBalanceCalculator().calculate(sheet)
        #expect(r.isWithinLimits, "\(t.id): \(r.findings.map(\.message))")
        #expect(r.takeoff.containingEnvelopes.contains(wb.envelopes[0].name))
        // And the maximum-fuel helper finds a legal value at least as large as half tanks.
        let max = t.weightBalanceCalculator().maximumFuel(for: sheet)
        #expect((max?.value ?? 0) >= (sheet.totalFuelL - 0.1))
    }

    @Test func lookupAndSearch() {
        #expect(AircraftTemplates.template(id: "c172s")?.model == "172S Skyhawk SP")
        #expect(AircraftTemplates.template(id: "nope") == nil)
        #expect(AircraftTemplates.templates(icaoType: " p28a ").count == 2)
        #expect(AircraftTemplates.templates(icaoType: "DR40").map(\.id) == ["dr400-140b", "dr400-180"])
        #expect(AircraftTemplates.search("dr400").count == 2)
        #expect(AircraftTemplates.search("cessna 172").map(\.id) == ["c172s"])
        #expect(AircraftTemplates.search("REGENT").map(\.id) == ["dr400-180"])     // accent-insensitive
        #expect(AircraftTemplates.search("aquila a211").map(\.id) == ["a211"])
        #expect(AircraftTemplates.search("").count == 15)
        #expect(AircraftTemplates.search("Boeing").isEmpty)
    }

    @Test func makeProfile() throws {
        let t = try #require(AircraftTemplates.template(id: "dr400-180"))
        let p = t.makeProfile(registration: "oo-gbr", homeBase: "EBGB", colourAndMarkings: "White/blue")
        #expect(p.registration == "OO-GBR")
        #expect(p.callsignForFPL == "OOGBR")
        #expect(p.homeBase == "EBGB")
        #expect(p.id != t.profile.id)
        #expect(p.weightBalance.stations.map(\.id) == t.profile.weightBalance.stations.map(\.id))
        let q = t.makeProfile(registration: "OO-GBS")
        #expect(q.id != p.id)
        // Three fuel stations (main + two wing tanks) and a calculator bound to the new profile.
        #expect(p.weightBalance.stations.filter { $0.kind == .fuel }.count == 3)
        #expect(t.weightBalanceCalculator(for: p).profile == p.weightBalance)
    }

    @Test func typeSpecificFacts() throws {
        let c42 = AircraftTemplates.ikarusC42
        #expect(c42.category == .ultralight)
        #expect(c42.profile.weightBalance.maxTakeoffMass == 472.5)
        #expect(c42.profile.weightBalance.units == .kilogramsMeters)
        let da40 = AircraftTemplates.diamondDA40D
        #expect(da40.profile.fuel.type == .jetA1)
        #expect(da40.profile.fuel.density == 0.84)
        let c172 = AircraftTemplates.cessna172S
        #expect(c172.profile.weightBalance.units == .poundsInches)
        #expect(c172.profile.weightBalance.envelopes.map(\.name) == ["Normal", "Utility"])
        #expect(c172.combinedLimits.first?.maxMass == 120)
        #expect(AircraftTemplates.cessna182T.profile.weightBalance.maxLandingMass == 2950)
        #expect(AircraftTemplates.aquilaA211.fplTypeRemark == "AQUILA A211")
        #expect(AircraftTemplates.all.filter { $0.dataConfidence == .typicalPublished }.map(\.id) == ["c152", "c172s"])
        #expect(AircraftTemplates.piperJ3Cub.profile.weightBalance.stations.first?.name.contains("solo") == true)
    }

    @Test func c172sCombinedBaggageLimitApplies() {
        let t = AircraftTemplates.cessna172S
        let st = t.profile.weightBalance.stations
        var s = WeightBalanceLoadSheet(profile: t.profile.weightBalance)
        s.setMass(100, at: st[5].id)
        s.setMass(40, at: st[6].id)
        let r = t.weightBalanceCalculator().calculate(s)
        #expect(r.findings.contains { $0.code == .combinedLimitExceeded })
    }

    @Test func j3CubFrontSeatSoloIsForwardOfLimits() {
        // A plausibility check of the approximate data: solo from the front seat with full fuel is out of CG.
        let t = AircraftTemplates.piperJ3Cub
        let st = t.profile.weightBalance.stations
        var s = WeightBalanceLoadSheet(profile: t.profile.weightBalance, fillTanks: true)
        s.setMass(0, at: st[0].id)
        s.setMass(176, at: st[1].id)
        let r = t.weightBalanceCalculator().calculate(s)
        #expect(r.findings.contains { $0.code == .outsideEnvelope && $0.message.contains("forward") })
    }
}

@Suite struct ChecklistTemplatesTests {
    @Test func normalProceduresCoverEveryPhaseInOrder() {
        let c = ChecklistTemplates.normalProcedures()
        #expect(c.name == ChecklistTemplates.normalProceduresName)
        #expect(c.name.contains("Generic"))
        #expect(c.aircraftID == nil)
        let phases = c.sections.map(\.phase)
        let required: [ChecklistPhase] = [.preflight, .beforeStart, .engineStart, .taxi, .runUp, .beforeTakeoff, .takeoff,
                                          .climb, .cruise, .descent, .approach, .landing, .afterLanding, .shutdown]
        // Every required phase present, in flight order.
        var cursor = 0
        for phase in phases where cursor < required.count && phase == required[cursor] { cursor += 1 }
        #expect(cursor == required.count)
        #expect(Set(phases).isSuperset(of: required))
        #expect(c.sections.first?.items.first?.response.contains("POH") == true)
        #expect(c.sections.first?.items.first?.isCritical == true)
    }

    @Test func emergencyProceduresContainTheRequiredDrills() {
        let c = ChecklistTemplates.emergencyProcedures()
        let titles = c.sections.map(\.title)
        for needed in ["Engine fire during start", "Engine failure after take-off", "Engine failure in flight / forced landing",
                       "Electrical fire / smoke", "Rough running / carburettor icing", "Radio failure", "Lost procedure"] {
            #expect(titles.contains(needed), "missing \(needed)")
        }
        #expect(c.sections.dropFirst().allSatisfy { $0.phase == .emergency })
        let radio = c.sections.first { $0.title == "Radio failure" }
        #expect(radio?.items.contains { $0.response.contains("7600") && $0.isCritical } == true)
        let forced = c.sections.first { $0.title.hasPrefix("Engine failure in flight") }
        #expect(forced?.items.contains { $0.response.contains("7700") } == true)
        #expect(forced?.items.contains { $0.challenge == "MAYDAY" } == true)
        #expect(forced?.items.first?.response.contains("see POH") == true)   // no aircraft → no speed
    }

    @Test func aircraftSpeedsAreInserted() {
        let p = AircraftTemplates.cessna172S.makeProfile(registration: "OO-ABC")
        let normal = ChecklistTemplates.normalProcedures(for: p)
        let emergency = ChecklistTemplates.emergencyProcedures(for: p)
        #expect(normal.name == "OO-ABC · \(ChecklistTemplates.normalProceduresName)")
        #expect(normal.aircraftID == p.id && emergency.aircraftID == p.id)
        let items = normal.sections.flatMap(\.items)
        #expect(items.contains { $0.challenge == "Rotate" && $0.response == "55 KIAS" })
        #expect(items.contains { $0.response.contains("52 KIAS") })   // 1.3 × Vso 40
        let glide = emergency.sections.first { $0.title == "Engine failure after take-off" }?.items.first
        #expect(glide?.response.contains("68 KIAS") == true)
        #expect(ChecklistTemplates.isGeneric(normal) && ChecklistTemplates.isGeneric(emergency))
        #expect(!ChecklistTemplates.isGeneric(Checklist(name: "My own")))
        // A template profile (registration "TEMPLATE") keeps the plain name.
        #expect(ChecklistTemplates.normalProcedures(for: AircraftTemplates.cessna152.profile).name
                == ChecklistTemplates.normalProceduresName)
    }

    @Test func itemsAreWellFormed() {
        for checklist in ChecklistTemplates.all() {
            let items = checklist.sections.flatMap(\.items)
            #expect(!items.isEmpty)
            #expect(items.allSatisfy { !$0.challenge.isEmpty && !$0.response.isEmpty })
            #expect(Set(items.map(\.id)).count == items.count)
            #expect(Set(checklist.sections.map(\.id)).count == checklist.sections.count)
            #expect(checklist.sections.allSatisfy { !$0.items.isEmpty && !$0.title.isEmpty })
        }
        #expect(ChecklistTemplates.all().count == 2)
    }

    @Test func checklistsRoundTripThroughJSON() throws {
        let c = ChecklistTemplates.emergencyProcedures(for: AircraftTemplates.diamondDA40D.profile)
        let data = try JSONEncoder().encode(c)
        let back = try JSONDecoder().decode(Checklist.self, from: data)
        #expect(back == c)
    }
}
