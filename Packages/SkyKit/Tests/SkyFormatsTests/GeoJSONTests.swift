import Foundation
import Testing
@testable import SkyFormats
import SkyCore

@Suite struct GeoJSONWriterTests {
    func json(_ text: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    /// Number from a JSONSerialization value (Double, Int or NSNumber depending on platform).
    func number(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        return (any as? NSNumber)?.doubleValue
    }

    @Test func routeIsValidJSONWithLonLatOrder() throws {
        let text = GeoJSONWriter().route(BE.sampleRoute)
        let root = try json(text)
        #expect(root["type"] as? String == "FeatureCollection")
        let features = try #require(root["features"] as? [[String: Any]])
        #expect(features.count == 6) // line + 5 points
        let line = try #require(features.first?["geometry"] as? [String: Any])
        #expect(line["type"] as? String == "LineString")
        let coords = try #require(line["coordinates"] as? [Any])
        let first = try #require(coords.first as? [Any])
        #expect(first.compactMap(number) == [4.4603, 51.1894]) // [lon, lat]
        #expect(coords.count == 5)
        #expect(text.contains("[4.4603, 51.1894]"))
        let props = try #require(features.first?["properties"] as? [String: Any])
        #expect(props["role"] as? String == "route")
        #expect(number(props["cruiseAltitudeFt"]) == 2500)
    }

    @Test func routeRoundTrip() throws {
        let route = BE.sampleRoute
        let back = GeoJSONParser().parse(GeoJSONWriter().route(route))
        #expect(!back.hasErrors)
        #expect(back.waypoints.isEmpty)
        let r = try #require(back.routes.first)
        #expect(r.id == route.id)
        #expect(r.name == route.title)
        #expect(r.waypoints.map(\.kind) == route.waypoints.map(\.kind))
        #expect(r.waypoints.map(\.name) == route.waypoints.map(\.name))
        #expect(r.waypoints.map(\.identifier) == route.waypoints.map(\.identifier))
        #expect(r.waypoints.map(\.legAltitudeFt) == route.waypoints.map(\.legAltitudeFt))
        #expect(r.waypoints[0].elevationFt == 39)
        for (a, b) in zip(route.waypoints, r.waypoints) { #expect(a.coordinate == b.coordinate) }
    }

    @Test func trackRoundTrip() throws {
        let track = BE.sampleTrack
        let text = GeoJSONWriter(pretty: false).track(track)
        #expect(!text.contains("\n"))
        #expect(text.contains("\"coordTimes\":[\"2026-12-11T14:40:00Z\""))
        let back = GeoJSONParser().parse(text)
        let t = try #require(back.tracks.first)
        #expect(back.routes.isEmpty)
        #expect(t.id == track.id && t.name == track.name)
        for (a, b) in zip(track.points, t.points) {
            #expect(a.timestamp == b.timestamp)
            #expect(approx(a.altitudeFt, b.altitudeFt ?? -1, 0.2))
            #expect(a.groundSpeedKt == b.groundSpeedKt && a.trackTrue == b.trackTrue)
        }
        // A single-fix track is a Point.
        let single = RecordedTrack(name: "one", points: [track.points[0]])
        #expect(GeoJSONWriter().track(single).contains("\"type\": \"Point\""))
    }

    @Test func airspacesRoundTripAndAreCounterClockwise() throws {
        let text = GeoJSONWriter().airspaces(BE.sampleAirspaces)
        let back = GeoJSONParser().parse(text)
        #expect(!back.hasErrors)
        #expect(back.airspaces.count == 3)
        for (a, b) in zip(BE.sampleAirspaces, back.airspaces) {
            #expect(a.id == b.id && a.name == b.name && a.type == b.type && a.airspaceClass == b.airspaceClass)
            #expect(a.lower == b.lower && a.upper == b.upper)
            #expect(a.frequencies == b.frequencies)
            #expect(a.activation == b.activation)
            #expect(a.country == b.country)
            #expect(a.polygons[0].count == b.polygons[0].count)
            #expect(a.polygons[0].allSatisfy { p in b.polygons[0].contains { near($0, p, nm: 0.001) } })
        }
        // The EBD26 square was clockwise; it is written counter-clockwise.
        let ring = back.airspaces[1].polygons[0]
        var area = 0.0
        for i in 0..<(ring.count - 1) { area += ring[i].longitude * ring[i + 1].latitude - ring[i + 1].longitude * ring[i].latitude }
        #expect(area > 0)
        #expect(text.contains("\"lower\": \"GND\""))
        #expect(text.contains("\"upper\": \"FL65\""))
    }

    @Test func multiPolygonAndWaypoints() throws {
        var a = BE.sampleAirspaces[1]
        a.polygons.append([Coordinate(51, 5), Coordinate(51, 5.1), Coordinate(51.1, 5.1), Coordinate(51, 5)])
        a.polygons.append([Coordinate(52, 5)]) // degenerate, dropped
        let w = UserWaypoint(name: "Field \"Sint-Truiden\"", coordinate: Coordinate(50.79, 5.2), elevationFt: 246,
                             notes: "ULM\nPPR", createdAt: BE.t0)
        let text = GeoJSONWriter().featureCollection(name: "Mixed", waypoints: [w], airspaces: [a])
        #expect(text.contains("\"MultiPolygon\""))
        let back = GeoJSONParser().parse(text)
        #expect(back.documentName == "Mixed")
        #expect(back.airspaces.first?.polygons.count == 2)
        let wb = try #require(back.waypoints.first)
        #expect(wb.id == w.id && wb.name == w.name && wb.notes == w.notes && wb.elevationFt == 246 && wb.createdAt == BE.t0)
        #expect(GeoJSONWriter().data(waypoints: [w]).count > 50)
        #expect(GeoJSONWriter().featureCollection().contains("\"features\": []"))
    }
}

@Suite struct GeoJSONParserTests {
    @Test func foreignFeatures() throws {
        let text = """
        {"type":"FeatureCollection","features":[
          {"type":"Feature","properties":{"name":"Brecht","description":"VRP","elevation_m":20},
           "geometry":{"type":"Point","coordinates":[4.6,51.35]}},
          {"type":"Feature","properties":{"title":"3D point"},"geometry":{"type":"Point","coordinates":[4.7,51.3,100]}},
          {"type":"Feature","properties":{"name":"Pair"},"geometry":{"type":"MultiPoint","coordinates":[[4,50],[4.1,50.1],["x",1]]}},
          {"type":"Feature","properties":{"name":"Leg"},"geometry":{"type":"LineString","coordinates":[[4.6,51.35],[4.4603,51.1894]]}},
          {"type":"Feature","properties":{"name":"Two legs"},"geometry":{"type":"MultiLineString","coordinates":[[[4,50],[4.1,50]],[[5,50],[5.1,50]]]}},
          {"type":"Feature","properties":{"name":"EBR01","type":"R","lower":0,"upper":"FL95","class":"SUA"},
           "geometry":{"type":"Polygon","coordinates":[[[4,50],[4.1,50],[4.1,50.1],[4,50.1]],[[4.02,50.02],[4.03,50.02],[4.03,50.03],[4.02,50.02]]]}},
          {"type":"Feature","properties":{"name":"KOKSIJDE CTR","class":"D","type":"CTR",
             "lowerLimit":{"value":0,"unit":1,"referenceDatum":0},"upperLimit":{"value":2500,"unit":1,"referenceDatum":1},
             "frequency":"122.100","station":"Koksijde Tower"},
           "geometry":{"type":"MultiPolygon","coordinates":[[[[2.6,51.05],[2.75,51.05],[2.75,51.15],[2.6,51.05]]]]}},
          {"type":"Feature","properties":{"name":"Numbers","icaoClass":4,"type":7,"lower":1500,"upper":4500},
           "geometry":{"type":"Polygon","coordinates":[[[5,50],[5.1,50],[5.1,50.1],[5,50]]]}},
          {"type":"Feature","properties":{"name":"Just a field"},"geometry":{"type":"Polygon","coordinates":[[[6,50],[6.1,50],[6.1,50.1],[6,50]]]}},
          {"type":"Feature","properties":{"name":"No geometry"},"geometry":null},
          {"type":"Feature","properties":{"name":"Collection"},"geometry":{"type":"GeometryCollection","geometries":[
             {"type":"Point","coordinates":[3.0,50.5]}]}},
          {"type":"Feature","properties":{},"geometry":{"type":"Circle","coordinates":[3,50]}}
        ]}
        """
        let r = GeoJSONParser(importDate: BE.t0).parse(text)
        #expect(r.waypoints.map(\.name) == ["Brecht", "3D point", "Pair 1", "Pair 2", "Collection"])
        #expect(approx(r.waypoints[0].elevationFt, 65.62, 0.01))
        #expect(approx(r.waypoints[1].elevationFt, 328.08, 0.01))
        #expect(r.waypoints[0].notes == "VRP")
        #expect(r.routes.map(\.name) == ["Leg", "Two legs 1", "Two legs 2"])
        // The Brecht point names the first vertex of "Leg".
        #expect(r.routes[0].waypoints[0].name == "Brecht" && r.routes[0].waypoints[0].kind == .userWaypoint)
        #expect(r.routes[0].waypoints[1].kind == .coordinate)

        #expect(r.airspaces.count == 3)
        let ebr = r.airspaces[0]
        #expect(ebr.type == .restricted && ebr.airspaceClass == .unclassified)
        #expect(ebr.lower == .ground && ebr.upper == .flightLevel(95))
        #expect(ebr.polygons[0].first == ebr.polygons[0].last)
        let kok = r.airspaces[1]
        #expect(kok.type == .ctr && kok.airspaceClass == .d)
        #expect(kok.lower == .ground && kok.upper == .feetMSL(2500))
        #expect(kok.frequencies == [Frequency(mhz: 122.1, type: .tower, name: "Koksijde Tower")])
        let numbers = r.airspaces[2]
        #expect(numbers.airspaceClass == .e && numbers.type == .tma)
        #expect(numbers.lower == .feetMSL(1500) && numbers.upper == .feetMSL(4500))

        #expect(r.issues.contains { $0.message.contains("hole") })
        #expect(r.issues.contains { $0.message.contains("Just a field") && $0.severity == .warning })
        #expect(r.issues.contains { $0.message.contains("No geometry") && $0.severity == .error })
        #expect(r.issues.contains { $0.message.contains("invalid position") })
        #expect(r.issues.contains { $0.message.contains("Circle") })
    }

    @Test func bareGeometryAndSingleFeature() {
        let point = GeoJSONParser().parse(#"{"type":"Point","coordinates":[4.4844,50.9014]}"#)
        #expect(point.waypoints.first?.name == "50°54'N 004°29'E")
        let feature = GeoJSONParser().parse(#"{"type":"Feature","properties":{"name":"EBBR"},"geometry":{"type":"Point","coordinates":[4.4844,50.9014]}}"#)
        #expect(feature.waypoints.first?.name == "EBBR")
    }

    @Test func malformed() {
        #expect(GeoJSONParser().parse("{not json").issues.first?.message.contains("Invalid JSON") == true)
        #expect(GeoJSONParser().parse("[1,2,3]").issues.first?.message.contains("no \"type\"") == true)
        #expect(GeoJSONParser().parse(#"{"type":"Topology"}"#).issues.first?.message.contains("unknown type") == true)
        let noFeatures = GeoJSONParser().parse(#"{"type":"FeatureCollection"}"#)
        #expect(noFeatures.hasErrors)
        let empty = GeoJSONParser().parse(#"{"type":"FeatureCollection","features":[]}"#)
        #expect(empty.isEmpty && empty.issues.first?.severity == .warning)
        let badLat = GeoJSONParser().parse(#"{"type":"Point","coordinates":[4,95]}"#)
        #expect(badLat.waypoints.isEmpty && badLat.hasErrors)
        let shortLine = GeoJSONParser().parse(#"{"type":"LineString","coordinates":[[4,50]]}"#)
        #expect(shortLine.routes.isEmpty && shortLine.hasErrors)
        let emptyTrack = GeoJSONParser().parse(#"{"type":"Feature","properties":{"role":"track"},"geometry":{"type":"LineString","coordinates":[]}}"#)
        #expect(emptyTrack.tracks.isEmpty && emptyTrack.hasErrors)
        let mismatched = GeoJSONParser().parse(#"{"type":"Feature","properties":{"coordTimes":["2026-01-01T00:00:00Z"]},"geometry":{"type":"LineString","coordinates":[[4,50],[4.1,50]]}}"#)
        #expect(mismatched.tracks.first?.points.count == 2)
        #expect(mismatched.issues.contains { $0.message.contains("1 timestamps for 2 positions") })
    }
}
