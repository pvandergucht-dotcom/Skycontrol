import Foundation
import Testing
@testable import SkyCore

@Suite struct GeodesyTests {
    let ebbr = Coordinate(50.9014, 4.4844)
    let ebaw = Coordinate(51.1894, 4.4603)
    let ebkt = Coordinate(50.8172, 3.2047)

    @Test func distanceAndBearing() {
        // EBBR → EBAW is ~17.3 NM almost due north.
        let d = Geodesy.distanceNM(ebbr, ebaw)
        #expect(abs(d - 17.29) < 0.2)
        let b = Geodesy.initialBearing(ebbr, ebaw)
        #expect(b > 355 || b < 2)
        // Destination round trip.
        let p = Geodesy.destination(from: ebbr, bearing: 270, distanceNM: 48.6)
        #expect(Geodesy.distanceNM(p, ebbr) - 48.6 < 0.01)
    }

    @Test func crossTrackSign() {
        // Flying west EBBR→EBKT, a point to the north is on the RIGHT.
        let north = Coordinate(51.0, 4.0)
        #expect(Geodesy.crossTrackNM(north, from: ebbr, to: ebkt) > 0)
        let south = Coordinate(50.7, 4.0)
        #expect(Geodesy.crossTrackNM(south, from: ebbr, to: ebkt) < 0)
    }

    @Test func polygonContainsAndCrossings() {
        let square = [Coordinate(50, 4), Coordinate(50, 5), Coordinate(51, 5), Coordinate(51, 4), Coordinate(50, 4)]
        #expect(PolygonMath.contains(Coordinate(50.5, 4.5), ring: square))
        #expect(!PolygonMath.contains(Coordinate(51.5, 4.5), ring: square))
        let intervals = PolygonMath.insideIntervals(ring: square, from: Coordinate(50.5, 3.5), to: Coordinate(50.5, 5.5))
        #expect(intervals.count == 1)
        #expect(abs(intervals[0].lowerBound - 0.25) < 0.01 && abs(intervals[0].upperBound - 0.75) < 0.01)
    }

    @Test func windComponents() {
        let w = Wind(directionTrue: 300, speedKt: 20)
        let c = w.components(relativeTo: 270)
        #expect(abs(c.headwind - 17.32) < 0.05)
        #expect(abs(c.crosswind - 10) < 0.05)   // from the right
        let back = Wind(east: w.vector.east, north: w.vector.north)
        #expect(abs(back.directionTrue - 300) < 0.01 && abs(back.speedKt - 20) < 0.01)
    }

    @Test func airacCycles() {
        let c = AIRACCycle.current(at: AIRACCycle.utcDate(year: 2026, month: 12, day: 25))
        #expect(c.ident == "2613")
        #expect(c.next.ident == "2701")
        #expect(AIRACCycle.cycle(ident: "2401")?.effectiveDate == AIRACCycle.reference)
        #expect(AIRACCycle.current(at: AIRACCycle.utcDate(year: 2020, month: 12, day: 31)).ident == "2014")
    }

    @Test func sunTimesBrussels() {
        // 21 June 2026 Brussels: sunrise ≈ 03:29 UTC, sunset ≈ 20:00 UTC.
        let day = AIRACCycle.utcDate(year: 2026, month: 6, day: 21)
        let t = SunCalculator.sunTimes(on: day, at: Coordinate(50.85, 4.35))
        let cal = AIRACCycle.utc
        let rise = cal.dateComponents([.hour, .minute], from: t.sunrise!)
        let set = cal.dateComponents([.hour, .minute], from: t.sunset!)
        #expect(rise.hour == 3 && abs(rise.minute! - 29) <= 3)
        #expect((set.hour == 19 && set.minute! >= 57) || (set.hour == 20 && set.minute! <= 3))
        #expect(t.civilDusk! > t.sunset!)
    }

    @Test func coordinateFormats() {
        #expect(CoordinateFormat.icaoMinutes(ebbr) == "5054N00429E")
        let p = CoordinateFormat.parse("505405N0042904E")!
        #expect(abs(p.latitude - 50.9014) < 0.0003 && abs(p.longitude - 4.4844) < 0.0003)
        #expect(CoordinateFormat.parse("5054N00429E") != nil)
        #expect(CoordinateFormat.parse("N50 54.08 E004 29.07") != nil)
        #expect(CoordinateFormat.parse("50.9014, 4.4844") == Coordinate(50.9014, 4.4844))
        #expect(CoordinateFormat.parse("hello") == nil)
    }

    @Test func routeInsertion() {
        var r = Route(waypoints: [
            RouteWaypoint(name: "A", kind: .coordinate, coordinate: ebbr),
            RouteWaypoint(name: "B", kind: .coordinate, coordinate: ebkt),
        ])
        let i = r.insertIntoNearestLeg(RouteWaypoint(name: "M", kind: .coordinate, coordinate: Coordinate(50.9, 3.9)))
        #expect(i == 1 && r.waypoints.count == 3)
        #expect(r.legs.count == 2)
    }
}
