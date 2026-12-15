import Foundation
import Testing
import SkyCore
@testable import SkyFlightPlan

@Suite struct FPLFIRBoundaryTests {
    let calculator = FPLFIRBoundaryCalculator(boundaries: FPLFixtures.syntheticBoundaries)

    func route(_ points: [(Double, Double)]) -> Route {
        Route(waypoints: points.enumerated().map { FPLFixtures.point($0.element.0, $0.element.1, "P\($0.offset)") })
    }

    @Test func boundariesFromAirspaces() {
        let boundaries = FPLFixtures.syntheticBoundaries
        #expect(boundaries.map(\.identifier) == ["EBBU", "EHAA", "EDGG", "EDWW", "LFFF"])
        // Non-FIR airspaces and FIRs without geometry are ignored.
        var tma = FPLFixtures.fir("EBBR", "BRUSSELS TMA", FPLFixtures.rectangle(50, 4, 51, 5))
        tma.type = .tma
        let empty = Airspace(id: "EGTT", name: "LONDON FIR", type: .fir, airspaceClass: .g, lower: .ground,
                             upper: .flightLevel(245), polygons: [])
        #expect(FPLFIRBoundary.boundaries(from: [tma, empty]).isEmpty)
        #expect(calculator.fir(at: Coordinate(50.85, 4.35)) == "EBBU")
        #expect(calculator.fir(at: Coordinate(52.3, 4.8)) == "EHAA")
        #expect(calculator.fir(at: Coordinate(55, 4)) == nil)
    }

    @Test func icaoIdentifierDerivation() {
        func airspace(_ id: String, _ name: String) -> Airspace {
            FPLFixtures.fir(id, name, FPLFixtures.rectangle(50, 4, 51, 5))
        }
        #expect(FPLFIRBoundary.icaoIdentifier(for: airspace("EHAA", "anything")) == "EHAA")
        #expect(FPLFIRBoundary.icaoIdentifier(for: airspace("fir-1", "EHAA Amsterdam FIR")) == "EHAA")
        #expect(FPLFIRBoundary.icaoIdentifier(for: airspace("x12", "Langen FIR")) == "EDGG")
        #expect(FPLFIRBoundary.icaoIdentifier(for: airspace("123", "Bruxelles FIR")) == "EBBU")
        #expect(FPLFIRBoundary.icaoIdentifier(for: airspace("123", "FIR WEST")) == nil)
        #expect(FPLFIRBoundary(airspace: airspace("123", "Unknown region")) == nil)
        #expect(FPLFIRBoundary(airspace: airspace("lfff", "Paris"))?.identifier == "LFFF")
    }

    @Test func preferredFIRWhenOverlapping() {
        let a = FPLFIRBoundary(identifier: "EBBU", polygons: [FPLFixtures.rectangle(50, 2, 52, 6)])
        let b = FPLFIRBoundary(identifier: "EHAA", polygons: [FPLFixtures.rectangle(51, 2, 53, 6)])
        let calc = FPLFIRBoundaryCalculator(boundaries: [a, b])
        #expect(calc.fir(at: Coordinate(51.5, 4)) == "EBBU")
        #expect(calc.fir(at: Coordinate(51.5, 4), preferring: "EHAA") == "EHAA")
        #expect(calc.fir(at: Coordinate(51.5, 4), preferring: "LFFF") == "EBBU")
        // Flying north through the overlap: stay in EBBU until it ends at 52°N.
        let crossings = calc.crossings(route: route([(50.5, 4), (52.5, 4)]), totalEETSeconds: 4 * 3600)
        #expect(crossings.map(\.text) == ["EHAA0300"])
    }

    @Test func singleBoundaryOnMeridian() throws {
        let crossings = calculator.crossings(route: route([(51.0, 4.5), (52.0, 4.5)]), totalEETSeconds: 1800)
        #expect(crossings.count == 1)
        let c = try #require(crossings.first)
        #expect(c.firIdentifier == "EHAA" && c.previousFIRIdentifier == "EBBU")
        #expect(abs(c.elapsedSeconds - 900) < 2)
        #expect(abs(c.coordinate.latitude - 51.5) < 0.001)
        #expect(abs(c.distanceFromDepartureNM - 30) < 0.2)
        #expect(c.legIndex == 0)
        #expect(c.text == "EHAA0015")
        #expect(c.id.hasPrefix("EHAA@"))
    }

    @Test func threeFIRsWithWaypointTimes() {
        let r = route([(51, 5), (52, 5), (52, 7), (51, 7)])
        let crossings = calculator.crossings(route: r, elapsedSecondsAtWaypoints: [0, 1800, 3600, 5400])
        #expect(crossings.map(\.firIdentifier) == ["EHAA", "EDWW", "EDGG"])
        #expect(crossings.map(\.previousFIRIdentifier) == ["EBBU", "EHAA", "EDWW"])
        #expect(crossings.map(\.legIndex) == [0, 1, 2])
        #expect(FPLFIRBoundaryCalculator.item18Text(for: crossings) == "EHAA0015 EDWW0045 EDGG0115")
        // Times relative to the first waypoint.
        let shifted = calculator.crossings(route: r, elapsedSecondsAtWaypoints: [600, 2400, 4200, 6000])
        #expect(FPLFIRBoundaryCalculator.item18Text(for: shifted) == "EHAA0015 EDWW0045 EDGG0115")
    }

    @Test func constantGroundSpeed() throws {
        // EBAW → EHMZ with the border moved to 51.35°N: about halfway, ~10 min at 100 kt.
        let ebbu = FPLFIRBoundary(identifier: "EBBU", polygons: [FPLFixtures.rectangle(50, 2.5, 51.35, 6)])
        let ehaa = FPLFIRBoundary(identifier: "EHAA", polygons: [FPLFixtures.rectangle(51.35, 2.5, 53.5, 6)])
        let r = Route(waypoints: [.airport(FPLFixtures.ebaw), .airport(FPLFixtures.ehmz)])
        let crossings = FPLFIRBoundaryCalculator(boundaries: [ebbu, ehaa]).crossings(route: r, groundSpeedKt: 100)
        let c = try #require(crossings.first)
        #expect(crossings.count == 1)
        let fraction = (51.35 - FPLFixtures.ebaw.coordinate.latitude)
            / (FPLFixtures.ehmz.coordinate.latitude - FPLFixtures.ebaw.coordinate.latitude)
        let expected = fraction * r.totalDistanceNM / 100 * 3600
        #expect(abs(c.elapsedSeconds - expected) < 10)
        #expect(c.text == "EHAA0010")
    }

    @Test func shortExcursionsCanBeIgnored() {
        let r = route([(51.45, 4.0), (51.52, 4.1), (51.45, 4.2)])
        let all = calculator.crossings(route: r, groundSpeedKt: 100)
        #expect(all.map(\.firIdentifier) == ["EHAA", "EBBU"])
        let filtered = FPLFIRBoundaryCalculator(boundaries: FPLFixtures.syntheticBoundaries, minimumDwellSeconds: 300)
            .crossings(route: r, groundSpeedKt: 100)
        #expect(filtered.isEmpty)
    }

    @Test func stretchesWithoutFIRData() {
        // From EBBU out over the sea (no FIR data) and into EHAA: the gap does not end EBBU.
        let r = route([(51.2, 3.0), (51.2, 2.0), (51.8, 2.0), (51.8, 3.5)])
        let crossings = calculator.crossings(route: r, elapsedSecondsAtWaypoints: [0, 1200, 2400, 3600])
        #expect(crossings.map(\.firIdentifier) == ["EHAA"])
        #expect(crossings.first?.previousFIRIdentifier == "EBBU")
        #expect(crossings.first?.legIndex == 2)
        // Leaving EBBU into a data gap and coming back is not a FIR change.
        let back = calculator.crossings(route: route([(51.2, 3.0), (51.2, 2.0), (51.3, 3.0)]), groundSpeedKt: 100)
        #expect(back.isEmpty)
        // A route starting outside every known FIR reports the first FIR entered.
        let inbound = calculator.crossings(route: route([(51.2, 2.0), (51.2, 3.0)]), totalEETSeconds: 1200)
        #expect(inbound.map(\.firIdentifier) == ["EBBU"])
        #expect(inbound.first?.previousFIRIdentifier == nil)
    }

    @Test func degenerateInput() {
        #expect(calculator.crossings(route: Route(), groundSpeedKt: 100).isEmpty)
        #expect(calculator.crossings(route: route([(51, 4.5)]), totalEETSeconds: 600).isEmpty)
        #expect(calculator.crossings(route: route([(51, 4.5), (52, 4.5)]), groundSpeedKt: 0).isEmpty)
        #expect(calculator.crossings(route: route([(51, 4.5), (52, 4.5)]), groundSpeedKt: .nan).isEmpty)
        #expect(calculator.crossings(route: route([(51, 4.5), (52, 4.5)]), totalEETSeconds: -5).isEmpty)
        #expect(calculator.crossings(route: route([(51, 4.5), (52, 4.5)]), elapsedSecondsAtWaypoints: [0]).isEmpty)
        #expect(FPLFIRBoundaryCalculator(boundaries: []).crossings(route: route([(51, 4.5), (52, 4.5)]), groundSpeedKt: 100).isEmpty)
        // Non-monotonic or non-finite times are sanitised, not trusted.
        let weird = calculator.crossings(route: route([(51, 4.5), (52, 4.5)]), elapsedSecondsAtWaypoints: [0, .infinity])
        #expect(weird.allSatisfy { $0.elapsedSeconds.isFinite && $0.elapsedSeconds >= 0 })
        // Duplicate consecutive waypoints (zero-length leg).
        let dup = calculator.crossings(route: route([(51, 4.5), (51, 4.5), (52, 4.5)]), elapsedSecondsAtWaypoints: [0, 0, 1800])
        #expect(dup.map(\.text) == ["EHAA0015"])
        #expect(dup.first?.legIndex == 1)
        #expect(FPLFIRBoundaryCalculator.item18Text(for: []) == "")
    }
}
