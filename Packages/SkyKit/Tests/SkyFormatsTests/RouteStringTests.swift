import Foundation
import Testing
@testable import SkyFormats
import SkyCore

/// A tiny Belgian "database" for route-string tests.
enum RouteDB {
    static let points: [String: RouteWaypoint] = [
        "EBAW": BE.airport("EBAW", "Antwerp", BE.ebaw, elevation: 39),
        "EBKT": BE.airport("EBKT", "Kortrijk-Wevelgem", BE.ebkt, elevation: 64),
        "EBCI": BE.airport("EBCI", "Charleroi", BE.ebci, elevation: 614),
        "EBOS": BE.airport("EBOS", "Ostend", BE.ebos, elevation: 13),
        "HUL": BE.navaid("HUL", "Huldenberg", BE.hul),
        "CIV": BE.navaid("CIV", "Chièvres", BE.civ),
    ]
    static func resolve(_ ident: String) -> RouteWaypoint? { points[ident] }
}


@Suite struct RouteStringParserTests {
    let parser = RouteStringParser(magneticModel: FixedMagneticModel(0), referenceDate: BE.t0)

    @Test func parsesSpecExample() throws {
        let r = parser.parse("EBAW DCT HUL DCT 5054N00429E DCT EBKT", resolver: RouteDB.resolve)
        #expect(r.isComplete && r.issues.isEmpty)
        #expect(r.route.waypoints.map(\.kind) == [.airport, .navaid, .coordinate, .airport])
        #expect(r.route.waypoints.map(\.label) == ["EBAW", "HUL", "50°54'N 004°29'E", "EBKT"])
        #expect(near(r.route.waypoints[2].coordinate, Coordinate(50.9, 4.4833), nm: 0.01))
        #expect(r.route.waypoints[0].referenceID == "EBAW")
        #expect(r.speedLevelGroups.isEmpty && r.cruiseSpeedKt == nil)
    }

    @Test func withoutDCTLowercaseAndPunctuation() {
        let r = parser.parse("  ebaw hul,  -civ (ebci) ", resolver: RouteDB.resolve)
        #expect(r.route.waypoints.map(\.label) == ["EBAW", "HUL", "CIV", "EBCI"])
        #expect(r.isComplete)
    }

    @Test func speedLevelGroupsAndLevelChanges() throws {
        let r = parser.parse("N0105A025 EBAW DCT HUL/N0105A035 DCT CIV DCT 5030N00400E/N0105A020 DCT EBCI",
                             resolver: RouteDB.resolve)
        #expect(r.isComplete)
        #expect(r.cruiseSpeedKt == 105)
        #expect(r.route.cruiseAltitudeFt == 2500)
        #expect(r.speedLevelGroups.map(\.waypointIndex) == [nil, 1, 3])
        // Leg altitudes: EBAW→HUL 2500, HUL→CIV 3500, CIV→point 3500, point→EBCI 2000.
        #expect(r.route.legs.map(\.altitudeFt) == [2500, 3500, 3500, 2000])
        #expect(r.route.waypoints[0].legAltitudeFt == nil)
        #expect(r.route.waypoints[4].legAltitudeFt == nil)
    }

    @Test func vfrGroupsAndFlightRules() {
        let r = parser.parse("N0100VFR EBOS DCT CIV IFR DCT EBCI", resolver: RouteDB.resolve)
        #expect(r.speedLevelGroups.count == 2)
        #expect(r.speedLevelGroups[0].isVFR && r.speedLevelGroups[0].speedKt == 100 && r.speedLevelGroups[0].altitudeFt == nil)
        #expect(r.speedLevelGroups[1].token == "IFR" && !r.speedLevelGroups[1].isVFR && r.speedLevelGroups[1].waypointIndex == 1)
        #expect(r.route.cruiseAltitudeFt == 2500) // unchanged default
        #expect(r.route.waypoints.count == 3)
    }

    @Test func unresolvedTokensAreReported() {
        let r = parser.parse("EBAW DCT XYZZY UL607 HUL 9954N00429E $$$ EBKT", resolver: RouteDB.resolve)
        #expect(!r.isComplete)
        #expect(r.route.waypoints.map(\.label) == ["EBAW", "HUL", "EBKT"])
        #expect(r.unresolvedTokens.map(\.token) == ["XYZZY", "UL607", "9954N00429E", "$$$"])
        #expect(r.unresolvedTokens.map(\.position) == [2, 3, 5, 6])
        #expect(r.unresolvedTokens[0].reason == "unknown identifier")
        #expect(r.unresolvedTokens[1].reason.hasPrefix("airway"))
        #expect(r.unresolvedTokens[2].reason == "invalid coordinate")
        #expect(r.issues.filter { $0.severity == .error }.count == 4)
    }

    @Test func coordinateNotations() throws {
        let r = parser.parse("50N004E 505405N0042904E 5130N00300W 5054S00429E", resolver: { _ in nil })
        #expect(r.isComplete)
        #expect(r.route.waypoints.count == 4)
        #expect(r.route.waypoints[0].coordinate == Coordinate(50, 4))
        #expect(near(r.route.waypoints[1].coordinate, BE.ebbr, nm: 0.02))
        #expect(near(r.route.waypoints[2].coordinate, Coordinate(51.5, -3)))
        #expect(near(r.route.waypoints[3].coordinate, Coordinate(-50.9, 4.4833)))
        #expect(RouteStringParser.parseCoordinateToken("EBBR") == nil)
        #expect(RouteStringParser.parseCoordinateToken("5054N0042E") == nil)
        #expect(RouteStringParser.looksLikeCoordinate("5054N00429E"))
        #expect(!RouteStringParser.looksLikeCoordinate("N0105A025"))
    }

    @Test func bearingDistancePoints() throws {
        let r = parser.parse("EBAW HUL180020 CIV090010 ZZZ090010 HUL400010", resolver: RouteDB.resolve)
        #expect(r.route.waypoints.count == 3)
        let p = r.route.waypoints[1]
        #expect(p.kind == .coordinate && p.identifier == "HUL180020")
        #expect(p.name == "HUL 180°/20 NM")
        #expect(near(p.coordinate, Geodesy.destination(from: BE.hul, bearing: 180, distanceNM: 20), nm: 0.001))
        #expect(approx(Geodesy.distanceNM(BE.hul, p.coordinate), 20, 0.01))
        #expect(near(r.route.waypoints[2].coordinate, Geodesy.destination(from: BE.civ, bearing: 90, distanceNM: 10), nm: 0.001))
        #expect(r.unresolvedTokens.map(\.reason) == ["unknown reference point 'ZZZ'", "invalid bearing"])

        // Magnetic radials are converted to true with the model.
        let m = RouteStringParser(magneticModel: FixedMagneticModel(2), referenceDate: BE.t0).parse("HUL360010", resolver: RouteDB.resolve)
        let c = try #require(m.route.waypoints.first?.coordinate)
        #expect(approx(Geodesy.initialBearing(BE.hul, c), 2, 0.01))
    }

    @Test func contextualResolverGetsPreviousPoint() {
        var seen: [Coordinate?] = []
        _ = parser.parse("EBAW HUL", contextualResolver: { lookup in
            seen.append(lookup.previousCoordinate)
            return RouteDB.resolve(lookup.identifier)
        })
        #expect(seen == [nil, BE.ebaw])
    }

    @Test func emptyAndSinglePoint() {
        let empty = parser.parse("   ", resolver: RouteDB.resolve)
        #expect(empty.route.waypoints.isEmpty && empty.issues.first?.message == "No route points found")
        let one = parser.parse("DCT EBAW DCT", resolver: RouteDB.resolve)
        #expect(one.route.waypoints.count == 1 && one.issues.first?.severity == .warning)
        let badGroup = parser.parse("EBAW/N01X5A025 HUL", resolver: RouteDB.resolve)
        #expect(badGroup.issues.contains { $0.message.contains("speed/level group") })
    }

    struct GroupCase: Sendable, CustomTestStringConvertible {
        var token: String
        var speed: Double?
        var altitude: Double?
        var flightLevel: Double?
        var vfr = false
        var testDescription: String { token }
    }

    @Test(arguments: [
        GroupCase(token: "N0105VFR", speed: 105, vfr: true),
        GroupCase(token: "N0105A025", speed: 105, altitude: 2500),
        GroupCase(token: "K0200F065", speed: 107.99, altitude: 6500, flightLevel: 65),
        GroupCase(token: "M082F350", altitude: 35000, flightLevel: 350),
        GroupCase(token: "N0110S0150", speed: 110, altitude: 4921.26),
        GroupCase(token: "N0110M0045", speed: 110, altitude: 1476.38),
    ])
    func speedLevelTable(_ c: GroupCase) throws {
        let g = try #require(RouteStringParser.parseSpeedLevel(c.token))
        #expect(g.isVFR == c.vfr)
        if let speed = c.speed { #expect(approx(g.speedKt, speed, 0.01)) } else { #expect(g.speedKt == nil) }
        if let altitude = c.altitude { #expect(approx(g.altitudeFt, altitude, 0.01)) } else { #expect(g.altitudeFt == nil) }
        #expect(g.flightLevel == c.flightLevel)
    }

    @Test(arguments: ["N105A025", "N0105", "N0105A25", "N0105F0650", "X0105A025", "NOVEMBER", "", "N0105AXYZ", "M08F350"])
    func rejectsNonGroups(token: String) {
        #expect(RouteStringParser.parseSpeedLevel(token) == nil)
    }
}

@Suite struct RouteStringWriterTests {
    @Test func writesIdentsAndCoordinates() {
        let route = BE.sampleRoute
        let ninove = CoordinateFormat.icaoMinutes(route.waypoints[2].coordinate)
        #expect(RouteStringWriter().write(route) == "EBAW DCT HUL DCT \(ninove) DCT 5054N00330E DCT EBKT")
        #expect(RouteStringWriter(includeAerodromes: false, useDCT: false).write(route) == "HUL \(ninove) 5054N00330E")
        #expect(RouteStringWriter(initialSpeedLevel: "n0105vfr").write(route).hasPrefix("N0105VFR EBAW DCT HUL/N0105A035 DCT "))
        #expect(RouteStringWriter().write(Route()) == "")
    }

    @Test func elements() {
        #expect(RouteStringWriter.element(for: BE.airport("ebbr", "Brussels", BE.ebbr)) == "EBBR")
        // A non-ICAO aerodrome identifier and an over-long navaid ident fall back to coordinates.
        #expect(RouteStringWriter.element(for: BE.airport("EB-ULM1", "Strip", BE.ebgb)) == CoordinateFormat.icaoMinutes(BE.ebgb))
        #expect(RouteStringWriter.element(for: BE.navaid("TOOLONG", "x", BE.hul)) == CoordinateFormat.icaoMinutes(BE.hul))
        #expect(RouteStringWriter.element(for: RouteWaypoint(name: "VRP N", identifier: "N", kind: .reportingPoint,
                                                             coordinate: Coordinate(51.27, 4.47))) == "5116N00428E")
    }

    @Test func speedLevelGroups() {
        #expect(RouteStringWriter.speedLevelGroup(speedKt: 105) == "N0105VFR")
        #expect(RouteStringWriter.speedLevelGroup(speedKt: 104.6, altitudeFt: 2500) == "N0105A025")
        #expect(RouteStringWriter.speedLevelGroup(speedKt: 120, altitudeFt: 6500) == "N0120F065")
        #expect(RouteStringWriter.speedLevelGroup(speedKt: 120, altitudeFt: 4500) == "N0120F045")
        #expect(RouteStringWriter.speedLevelGroup(speedKt: 120, altitudeFt: 4400) == "N0120A044")
        #expect(RouteStringWriter.speedLevelGroup(speedKt: 120, altitudeFt: 5000, transitionAltitudeFt: 6000) == "N0120A050")
        #expect(RouteStringWriter.speedLevelGroup(speedKt: -5, altitudeFt: -100) == "N0000A000")
    }

    @Test func roundTripKeepsLegAltitudes() throws {
        let route = BE.sampleRoute
        let text = RouteStringWriter(initialSpeedLevel: "N0105A025").write(route)
        let back = RouteStringParser(magneticModel: FixedMagneticModel(0), referenceDate: BE.t0).parse(text, resolver: RouteDB.resolve)
        #expect(back.isComplete)
        #expect(back.route.waypoints.map(\.kind) == [.airport, .navaid, .coordinate, .coordinate, .airport])
        #expect(back.route.cruiseAltitudeFt == 2500)
        #expect(back.route.legs.map(\.altitudeFt) == route.legs.map(\.altitudeFt))
        for (a, b) in zip(route.waypoints, back.route.waypoints) { #expect(near(a.coordinate, b.coordinate, nm: 0.6)) }
    }
}
