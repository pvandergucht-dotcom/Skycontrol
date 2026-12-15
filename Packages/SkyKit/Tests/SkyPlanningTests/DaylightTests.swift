import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

/// Times are taken relative to `SunCalculator` so the tests check the logic, not the ephemeris.
/// (Antwerp, 15 December: sunrise ≈ 07:40Z, sunset ≈ 15:38Z, civil dusk ≈ 16:20Z.)
@Suite struct DaylightTests {
    let antwerp = Fixtures.ebaw.coordinate
    let kortrijk = Fixtures.ebkt.coordinate
    let december = Fixtures.date(2026, 12, 15, 12, 0)

    var kortrijkSun: SunCalculator.SunTimes { SunCalculator.sunTimes(on: december, at: kortrijk) }
    var antwerpSun: SunCalculator.SunTimes { SunCalculator.sunTimes(on: december, at: antwerp) }

    func report(departure: Date, arrival: Date, margin: Double = 30) -> RouteDaylightReport {
        RouteDaylightReport.make(departure: antwerp, departureLabel: "EBAW", departureTime: departure,
                                 destination: kortrijk, destinationLabel: "EBKT", arrivalTime: arrival, marginMinutes: margin)
    }

    @Test func ephemerisIsPlausibleForBelgium() throws {
        let sunset = try #require(antwerpSun.sunset)
        let comps = Fixtures.utc.dateComponents([.hour, .minute], from: sunset)
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        #expect(minutes > 15 * 60 + 20 && minutes < 15 * 60 + 55) // ≈ 15:38Z
        let dusk = try #require(antwerpSun.civilDusk)
        #expect(dusk.timeIntervalSince(sunset) > 30 * 60 && dusk.timeIntervalSince(sunset) < 50 * 60)
    }

    @Test func summerMiddayHasNoFindings() {
        let r = report(departure: Fixtures.date(2026, 6, 15, 10, 0), arrival: Fixtures.date(2026, 6, 15, 10, 40))
        #expect(r.findings.isEmpty && !r.involvesNight)
        #expect(r.departure.label == "EBAW" && r.destination.label == "EBKT")
        #expect(r.departure.summary.hasPrefix("Civil dawn ") && r.departure.summary.contains("Sunset "))
        #expect(r.departure.summary.contains("Z"))
    }

    @Test func eveningArrivals() throws {
        let sunset = try #require(kortrijkSun.sunset)
        let dusk = try #require(kortrijkSun.civilDusk)
        let dep = sunset.addingTimeInterval(-3600)

        // 15 min before sunset: small margin (info).
        let small = report(departure: dep, arrival: sunset.addingTimeInterval(-15 * 60))
        #expect(small.findings.map(\.kind) == [.smallDaylightMargin])
        #expect(small.findings.first?.severity == .info)
        #expect(approx(small.findings.first?.minutes ?? 0, 15, 1e-6))
        #expect(small.findings.first?.message.contains("only 15 min before sunset") == true)
        // A 10-minute margin threshold silences it.
        #expect(report(departure: dep, arrival: sunset.addingTimeInterval(-15 * 60), margin: 10).findings.isEmpty)

        // 10 min after sunset, before civil dusk: civil twilight (caution), still legal day VFR.
        let twilight = report(departure: dep, arrival: sunset.addingTimeInterval(10 * 60))
        #expect(twilight.findings.map(\.kind) == [.arrivalAfterSunset])
        #expect(twilight.findings.first?.severity == .caution)
        #expect(approx(twilight.findings.first?.minutes ?? 0, 10, 1e-6))
        #expect(!twilight.involvesNight)

        // 10 min after civil dusk: EASA night (warning).
        let night = report(departure: dep, arrival: dusk.addingTimeInterval(10 * 60))
        #expect(night.findings.map(\.kind) == [.arrivalAfterCivilDusk])
        #expect(night.findings.first?.severity == .warning)
        #expect(approx(night.findings.first?.minutes ?? 0, 10, 1e-6))
        #expect(night.involvesNight && night.destination.isNight && !night.departure.isNight)
        #expect(night.findings.first?.message.contains("EASA night") == true)
    }

    @Test func morningDepartures() throws {
        let sunrise = try #require(antwerpSun.sunrise)
        let dawn = try #require(antwerpSun.civilDawn)

        let early = report(departure: sunrise.addingTimeInterval(-20 * 60), arrival: sunrise.addingTimeInterval(20 * 60))
        #expect(early.findings.map(\.kind) == [.departureBeforeSunrise])
        #expect(early.findings.first?.severity == .caution)
        #expect(approx(early.findings.first?.minutes ?? 0, 20, 1e-6))

        let dark = report(departure: dawn.addingTimeInterval(-20 * 60), arrival: dawn.addingTimeInterval(-5 * 60))
        // Both ends are before civil dawn (Kortrijk is 0.8° west: its dawn is ~3 min later).
        #expect(dark.findings.map(\.kind) == [.departureBeforeCivilDawn, .arrivalBeforeCivilDawn])
        #expect(dark.findings.allSatisfy { $0.severity == .warning })
        #expect(approx(dark.findings.first?.minutes ?? 0, 20, 1e-6))
    }

    @Test func eveningDepartures() throws {
        let sunset = try #require(antwerpSun.sunset)
        let dusk = try #require(antwerpSun.civilDusk)
        let afterSunset = report(departure: sunset.addingTimeInterval(5 * 60), arrival: sunset.addingTimeInterval(15 * 60))
        #expect(afterSunset.findings.first?.kind == .departureAfterSunset)
        #expect(afterSunset.findings.first?.severity == .caution)

        let afterDusk = report(departure: dusk.addingTimeInterval(5 * 60), arrival: dusk.addingTimeInterval(45 * 60))
        #expect(afterDusk.findings.map(\.kind) == [.departureAfterCivilDusk, .arrivalAfterCivilDusk])
        #expect(approx(afterDusk.findings.first?.minutes ?? 0, 5, 1e-6))
    }

    @Test func fromRouteAndNavLog() throws {
        let route = Route(name: "EBAW-EBKT", waypoints: [
            RouteWaypoint(name: "Antwerp", identifier: "EBAW", kind: .airport, coordinate: antwerp, elevationFt: 39),
            RouteWaypoint(name: "Kortrijk", identifier: "EBKT", kind: .airport, coordinate: kortrijk, elevationFt: 64),
        ], cruiseAltitudeFt: 2500)
        let sunset = try #require(kortrijkSun.sunset)
        let log = NavLogCalculator(aircraft: Fixtures.c172, magneticModel: FixedMagneticModel(1))
            .calculate(route: route, departureTime: sunset.addingTimeInterval(-20 * 60))
        // ≈ 52 NM takes ~31 min: arrival ≈ 11 min after sunset.
        let r = try #require(RouteDaylightReport.make(route: route, navLog: log))
        #expect(r.departure.time == log.departureTime && r.destination.time == log.arrivalTime)
        #expect(r.departure.label == "EBAW" && r.destination.label == "EBKT")
        #expect(r.findings.map(\.kind) == [.arrivalAfterSunset])

        #expect(RouteDaylightReport.make(route: Route(), navLog: log) == nil)
    }

    @Test func polarNightDoesNotCrash() {
        let svalbard = Coordinate(78.25, 15.5)
        let r = RouteDaylightReport.make(departure: svalbard, departureTime: december, destination: svalbard,
                                         arrivalTime: december.addingTimeInterval(1800))
        #expect(r.involvesNight)
        #expect(r.departure.sunrise == nil && r.departure.sunset == nil)
        #expect(r.findings.allSatisfy { $0.severity == .warning && $0.minutes >= 0 })
        #expect(r.departure.summary.contains("Sunrise —"))
    }
}
