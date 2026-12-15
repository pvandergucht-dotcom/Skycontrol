import Foundation
import Testing
@testable import SkyCore

@Suite struct ModelTests {
    @Test func atmosphere() {
        #expect(abs(Atmosphere.isaTemperatureC(pressureAltitudeFt: 5000) - 5.1) < 0.01)
        // QNH 1003 → pressure altitude ≈ elevation + 280 ft.
        let pa = Atmosphere.pressureAltitudeFt(elevationFt: 200, qnhHPa: 1003)
        #expect(abs(pa - 481) < 5)
        // ISA+20 at 2000 ft → DA ≈ 2000 + 118.8*20.
        let da = Atmosphere.densityAltitudeFt(pressureAltitudeFt: 2000, oatC: 31.04)
        #expect(abs(da - 4376) < 5)
        let tas = Atmosphere.trueAirspeedKt(calibratedKt: 100, pressureAltitudeFt: 5000, oatC: 5.1)
        #expect(abs(tas - 107.7) < 0.5)
    }

    @Test func georeferenceTwoAndThreePoints() {
        let a = Coordinate(51.0, 4.0), b = Coordinate(50.9, 4.2), c = Coordinate(50.95, 4.05)
        let two = PlateGeoreference(controlPoints: [
            .init(pageX: 0.1, pageY: 0.1, coordinate: a), .init(pageX: 0.9, pageY: 0.8, coordinate: b),
        ])
        let p = two.pagePoint(for: a)!
        #expect(abs(p.x - 0.1) < 1e-9 && abs(p.y - 0.1) < 1e-9)
        let back = two.coordinate(forPageX: 0.9, y: 0.8)!
        #expect(Geodesy.distanceNM(back, b) < 0.001)
        // North-up chart: a point due north of `a` must be higher on the page (smaller y).
        let north = two.pagePoint(for: Coordinate(51.05, 4.0))!
        #expect(north.y < 0.1)
        let three = PlateGeoreference(controlPoints: [
            .init(pageX: 0.1, pageY: 0.1, coordinate: a), .init(pageX: 0.9, pageY: 0.8, coordinate: b),
            .init(pageX: 0.2, pageY: 0.45, coordinate: c),
        ])
        let q = three.pagePoint(for: c)!
        #expect(abs(q.x - 0.2) < 1e-6 && abs(q.y - 0.45) < 1e-6)
        #expect(Geodesy.distanceNM(three.coordinate(forPageX: 0.2, y: 0.45)!, c) < 0.001)
    }

    @Test func verticalLimits() {
        #expect(VerticalLimit.flightLevel(65).altitudeFt() == 6500)
        #expect(VerticalLimit.feetAGL(1500).altitudeFt(groundElevationFt: 300) == 1800)
        #expect(VerticalLimit.flightLevel(45).description == "FL045")
        let band = VerticalBand(lower: .ground, upper: .feetMSL(2500))
        #expect(band.contains(altitudeFt: 2000))
        #expect(band.verticalDistanceFt(altitudeFt: 3000) == 500)
    }
}
