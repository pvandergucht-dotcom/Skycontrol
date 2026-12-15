import Foundation
@testable import SkyFormats
import SkyCore

/// Approximate Belgian reference positions for tests (not for navigation).
enum BE {
    static let ebbr = Coordinate(50.9014, 4.4844)
    static let ebaw = Coordinate(51.1894, 4.4603)
    static let ebci = Coordinate(50.4592, 4.4538)
    static let eblg = Coordinate(50.6374, 5.4432)
    static let ebos = Coordinate(51.1989, 2.8622)
    static let ebkt = Coordinate(50.8172, 3.2047)
    static let ebgb = Coordinate(50.9486, 4.3925)
    static let ebzh = Coordinate(50.9700, 5.3750)
    static let ebsp = Coordinate(50.4825, 5.9103)
    static let ellx = Coordinate(49.6233, 6.2044)
    static let hul = Coordinate(50.7503, 4.6378)
    static let civ = Coordinate(50.5747, 3.8317)

    static func airport(_ icao: String, _ name: String, _ c: Coordinate, elevation: Double = 50) -> RouteWaypoint {
        RouteWaypoint(name: name, identifier: icao, kind: .airport, coordinate: c, referenceID: icao, elevationFt: elevation)
    }

    static func navaid(_ ident: String, _ name: String, _ c: Coordinate) -> RouteWaypoint {
        RouteWaypoint(name: name, identifier: ident, kind: .navaid, coordinate: c, referenceID: "nav-\(ident)")
    }

    /// EBAW → HUL → a user point → a coordinate → EBKT.
    static var sampleRoute: Route {
        var r = Route(name: "Antwerp to Kortrijk", waypoints: [
            airport("EBAW", "Antwerp", ebaw, elevation: 39),
            navaid("HUL", "Huldenberg", hul),
            RouteWaypoint(name: "Ninove bridge", kind: .userWaypoint, coordinate: Coordinate(50.8333, 4.0167)),
            RouteWaypoint(name: FormatText.coordinateLabel(Coordinate(50.9, 3.5)), kind: .coordinate, coordinate: Coordinate(50.9, 3.5)),
            airport("EBKT", "Kortrijk-Wevelgem", ebkt, elevation: 64),
        ], cruiseAltitudeFt: 2500)
        r.waypoints[1].legAltitudeFt = 3500
        return r
    }

    static let t0 = Date(timeIntervalSince1970: 1_797_000_000) // 2026-12-11T14:40:00Z

    /// A short climb out of EBGB heading north-east, one fix every 10 s.
    static var sampleTrack: RecordedTrack {
        var fixes: [PositionFix] = []
        for i in 0..<12 {
            let c = Geodesy.destination(from: ebgb, bearing: 45, distanceNM: Double(i) * 0.25)
            fixes.append(PositionFix(timestamp: t0.addingTimeInterval(Double(i) * 10), coordinate: c,
                                     altitudeFt: 62 + Double(i) * 100, groundSpeedKt: 90, trackTrue: 45))
        }
        return RecordedTrack(name: "EBGB circuit", points: fixes)
    }

    static var sampleAirspaces: [Airspace] {
        [
            Airspace(id: "ebaw-ctr", name: "ANTWERPEN CTR", type: .ctr, airspaceClass: .d, lower: .ground, upper: .feetMSL(2000),
                     polygons: [Geodesy.circle(center: ebaw, radiusNM: 5, segments: 36)],
                     frequencies: [Frequency(mhz: 119.705, type: .tower, name: "Antwerpen Tower")], country: "BE"),
            Airspace(id: "ebd26", name: "EBD26", type: .danger, airspaceClass: .unclassified, lower: .ground, upper: .flightLevel(65),
                     polygons: [[Coordinate(50.9, 4.5), Coordinate(50.9, 4.6), Coordinate(50.8, 4.6), Coordinate(50.8, 4.5), Coordinate(50.9, 4.5)]],
                     activation: .unknown, country: "BE"),
            Airspace(id: "tma", name: "BRUSSELS TMA ONE", type: .tma, airspaceClass: .c, lower: .feetMSL(1500), upper: .flightLevel(45),
                     polygons: [[Coordinate(51.0, 4.2), Coordinate(51.0, 4.8), Coordinate(50.7, 4.8), Coordinate(50.7, 4.2), Coordinate(51.0, 4.2)]],
                     frequencies: [Frequency(mhz: 118.255, type: .approach, name: "Brussels Approach")]),
        ]
    }
}

func approx(_ a: Double?, _ b: Double, _ tolerance: Double = 1e-6) -> Bool {
    guard let a else { return false }
    return abs(a - b) <= tolerance
}

func near(_ a: Coordinate?, _ b: Coordinate, nm: Double = 0.01) -> Bool {
    guard let a else { return false }
    return Geodesy.distanceNM(a, b) <= nm
}

extension Data {
    init(latin1 string: String) {
        self = string.data(using: .isoLatin1) ?? Data(string.utf8)
    }
}
