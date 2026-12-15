import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

@Suite struct FuelPlanTests {
    /// 60 NM calm route: trip 18.0619 L / 35.52 min (see NavLogTests), with an alternate 20 NM south of the destination.
    func scenario(departure: Date = Fixtures.summerMorning, alternatesNM: [Double] = [20]) -> (Route, NavLog) {
        var route = Fixtures.eastRoute(legs: [60])
        let dest = route.waypoints[1].coordinate
        route.alternates = alternatesNM.enumerated().map { i, d in
            RouteWaypoint(name: "ALT\(i + 1)", identifier: "ALT\(i + 1)", kind: .airport, coordinate: Fixtures.point(dest, 180, d))
        }
        let log = NavLogCalculator(aircraft: Fixtures.c172, magneticModel: FixedMagneticModel(0))
            .calculate(route: route, departureTime: departure)
        return (route, log)
    }

    @Test func dayPlanWithAlternate() throws {
        let (route, log) = scenario()
        let plan = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100)
        #expect(approx(plan.taxiL, 4))
        #expect(approx(plan.tripL, 18.0619, 1e-3))
        #expect(approx(plan.contingencyL, 0.05 * 18.0619, 1e-4))         // 5 %
        let alt = try #require(plan.alternate)
        #expect(alt.ident == "ALT1")
        #expect(approx(alt.distanceNM, 20, 1e-6))
        #expect(approx(plan.alternateL, 20.0 / 105 * 30, 1e-6))          // 5.714 L
        #expect(!plan.isNight && plan.reserveBasis == .day)
        #expect(approx(plan.finalReserveMinutes, 30) && approx(plan.finalReserveL, 15))
        #expect(approx(plan.requiredL, 4 + 18.0619 + 0.90310 + 5.714286 + 15, 1e-3))  // 43.679 L
        #expect(plan.isSufficient && plan.shortfallL == 0)
        #expect(approx(plan.surplusL, 100 - plan.requiredL, 1e-9))
        #expect(approx(plan.landingFuelL, 100 - 4 - 18.0619, 1e-3))
        #expect(plan.landingFuelCoversFinalReserve)
        // Endurance: (100 − 4) / 30 = 3.2 h = 3 h 12 min.
        #expect(approx(plan.enduranceSeconds, 3.2 * 3600, 1e-6))
        #expect(plan.enduranceHHMM == "0312")
        #expect(plan.lines.count == 9)
        #expect(plan.lines.contains { $0.label == "Final reserve (30 min, day)" })
        #expect(plan.explanation.first?.hasPrefix("Fuel on board 100.0 L covers") == true)
        #expect(plan.lines.first { $0.item == .surplus }?.label == "Surplus")
    }

    @Test func nightArrivalUses45Minutes() {
        // 15 December 2026, 18:00 UTC in Flanders is well after civil dusk.
        let (route, log) = scenario(departure: Fixtures.date(2026, 12, 15, 18, 0))
        let plan = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100)
        #expect(plan.isNight && plan.reserveBasis == .night)
        #expect(approx(plan.finalReserveL, 22.5))
        #expect(plan.explanation.contains { $0.contains("45 min") })
    }

    @Test func reserveRulesAndContingencyMinimum() {
        let (route, log) = scenario()
        let local = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100,
                                     options: FuelPlanOptions(finalReserve: .localFlightDay, alternatePolicy: .none))
        #expect(approx(local.finalReserveL, 5) && local.alternateL == 0 && local.alternate == nil)
        let custom = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100,
                                      options: FuelPlanOptions(finalReserve: .customMinutes(20)))
        #expect(approx(custom.finalReserveL, 10) && custom.reserveBasis == .custom)
        let forcedNight = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100,
                                           options: FuelPlanOptions(finalReserve: .night))
        #expect(approx(forcedNight.finalReserveL, 22.5))
        // 5 % of 18.06 L = 0.90 L, but at least 10 min at 30 L/h = 5 L.
        let minimum = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100,
                                       options: FuelPlanOptions(contingencyMinimumMinutes: 10))
        #expect(approx(minimum.contingencyL, 5))
        // Extra: 6 L + 10 min (5 L).
        let extra = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100,
                                     options: FuelPlanOptions(extraL: 6, extraMinutes: 10))
        #expect(approx(extra.extraL, 11))
        #expect(approx(extra.requiredL - FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100).requiredL, 11, 1e-9))
        // Taxi override.
        let taxi = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100,
                                    options: FuelPlanOptions(taxiFuelL: 7))
        #expect(approx(taxi.taxiL, 7))
    }

    @Test func alternatePolicies() {
        let (route, log) = scenario(alternatesNM: [10, 25])
        let first = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100,
                                     options: FuelPlanOptions(alternatePolicy: .first))
        #expect(first.alternate?.ident == "ALT1" && approx(first.alternateL, 10.0 / 105 * 30, 1e-6))
        let farthest = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100)
        #expect(farthest.alternate?.ident == "ALT2" && approx(farthest.alternateL, 25.0 / 105 * 30, 1e-6))
        // Headwind on the alternate leg (alternate due south, wind from 180 at 15 kt → GS 90).
        let windy = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 100,
                                     options: FuelPlanOptions(alternatePolicy: .first),
                                     windProvider: ConstantWindProvider(Wind(directionTrue: 180, speedKt: 15)))
        #expect(approx(windy.alternate?.groundSpeedKt ?? 0, 90, 1e-3))
        #expect(approx(windy.alternateL, 10.0 / 90 * 30, 1e-4))
    }

    @Test func insufficientFuelIsFlaggedAndExplained() {
        let (route, log) = scenario()
        let plan = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 30)
        #expect(!plan.isSufficient)
        #expect(approx(plan.shortfallL, plan.requiredL - 30, 1e-9))
        #expect(plan.explanation.first?.hasPrefix("INSUFFICIENT FUEL") == true)
        #expect(!plan.landingFuelCoversFinalReserve)               // 30 − 4 − 18.06 = 7.9 L < 15 L
        #expect(plan.lines.first { $0.item == .surplus }?.label == "SHORTFALL")
        // Over-full tanks.
        let over = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 200)
        #expect(over.exceedsCapacity && over.explanation.contains { $0.contains("exceeds the usable capacity") })
    }

    @Test func explicitFiguresAndEdgeCases() {
        // Core API, no alternate: 4 + 20 + 1 + 15 = 40 L.
        let plan = FuelPlanner.plan(tripFuelL: 20, tripTimeSeconds: 2400, aircraft: Fixtures.c172, fuelOnBoardL: 40)
        #expect(approx(plan.requiredL, 40) && plan.isSufficient)
        #expect(approx(plan.minutes(forLiters: 15), 30))
        // Negative and non-finite input is sanitised.
        let weird = FuelPlanner.plan(tripFuelL: -5, tripTimeSeconds: .nan, aircraft: Fixtures.c172, fuelOnBoardL: .infinity,
                                     options: FuelPlanOptions(contingencyPercent: -10, extraL: .nan))
        #expect(weird.tripL == 0 && weird.contingencyL == 0 && weird.extraL == 0 && weird.requiredL.isFinite)
        // Zero consumption (e.g. unset profile): no division by zero.
        var glider = Fixtures.c172
        glider.performance.cruiseFuelLph = 0
        let zero = FuelPlanner.plan(tripFuelL: 0, tripTimeSeconds: 0, aircraft: glider, fuelOnBoardL: 10)
        #expect(zero.enduranceSeconds == 0 && zero.enduranceHHMM == "0000" && zero.finalReserveL == 0)
        #expect(zero.explanation.contains { $0.contains("Cruise consumption is not set") })
        // Formatting via SkyCore UnitFormatter.
        var prefs = UnitPreferences()
        prefs.fuel = .usGallons
        let line = FuelPlanLine(item: .trip, label: "Trip", liters: 37.85411784)
        #expect(line.formattedFuel(UnitFormatter(prefs)) == "10.0 USG")
        #expect(line.formattedFuel() == "37.9 L")
    }
}
