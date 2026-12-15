import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SkyFormats
import SkyCore

/// openAIP-shaped test payloads. Values are realistic but made up — not real openAIP data.
enum OpenAIPSamples {
    static let airportsPage1 = """
    {"limit":5,"totalCount":7,"totalPages":2,"page":1,"items":[
      {"_id":"oaid-ebaw","name":"ANTWERP","icaoCode":"ebaw","iataCode":"anr","type":3,"country":"be",
       "geometry":{"type":"Point","coordinates":[4.4603,51.1894]},
       "elevation":{"value":12,"unit":0,"referenceDatum":1},
       "ppr":false,"private":false,
       "services":{"fuelTypes":[1,3,1,42]},
       "frequencies":[
         {"value":"121.875","unit":2,"type":9,"name":"Antwerpen Ground"},
         {"value":"119.705","unit":2,"type":14,"name":"Antwerpen Tower","primary":true},
         {"value":130800,"unit":1,"type":15,"name":"ATIS"}],
       "runways":[
         {"designator":"11","trueHeading":108,"mainRunway":true,
          "dimension":{"length":{"value":1510,"unit":0},"width":{"value":45,"unit":0}},
          "surface":{"mainComposite":0},"lightingSystem":[1,2],
          "thresholdLocation":{"geometry":{"type":"Point","coordinates":[4.4480,51.1910]},"elevation":{"value":10,"unit":0}},
          "declaredDistance":{"tora":{"value":1510,"unit":0},"lda":{"value":1400,"unit":0}}},
         {"designator":"29","trueHeading":288,"mainRunway":true,
          "dimension":{"length":{"value":1510,"unit":0},"width":{"value":45,"unit":0}},"surface":{"mainComposite":0}}]},
      {"_id":"oaid-ebzh","name":"KIEWIT","icaoCode":"EBZH","type":2,"private":true,"country":"BE",
       "geometry":{"type":"Point","coordinates":[5.375,50.97]},
       "elevation":{"value":135,"unit":1,"referenceDatum":1},
       "runways":[
         {"designator":"05/23","trueHeading":50,"dimension":{"length":{"value":2000,"unit":1}},"surface":{"mainComposite":2}},
         {"dimension":{"length":{"value":300,"unit":0}}}]},
      {"_id":"oaid-ulm","name":"Moorsele ULM","type":99,"geometry":{"type":"Point","coordinates":[3.15,50.85]}},
      42,
      {"_id":"oaid-nogeo","name":"Nowhere","icaoCode":"EBXX"}
    ]}
    """

    static let airportsPage2 = """
    {"limit":5,"totalCount":7,"totalPages":2,"page":2,"items":[
      {"_id":"oaid-ebbr","name":"BRUSSELS","icaoCode":"EBBR","type":3,"country":"BE",
       "geometry":{"type":"Point","coordinates":[4.4844,50.9014]},"elevation":{"value":184,"unit":1},
       "runways":[
         {"designator":"07L","trueHeading":65},{"designator":"25R","trueHeading":245},
         {"designator":"07R","trueHeading":65},{"designator":"25L","trueHeading":245},
         {"designator":"01","trueHeading":15},{"designator":"19","trueHeading":195}]},
      {"_id":"oaid-ebaw","name":"ANTWERP INTL","icaoCode":"EBAW","type":3,"country":"BE",
       "geometry":{"type":"Point","coordinates":[4.4603,51.1894]},"elevation":{"value":39,"unit":1}}
    ]}
    """

    static let airspaces = """
    {"limit":20,"totalCount":9,"totalPages":1,"page":1,"items":[
      {"_id":"as-ctr","name":"ANTWERPEN CTR","type":4,"icaoClass":3,"country":"BE",
       "geometry":{"type":"Polygon","coordinates":[[[4.3,51.1],[4.6,51.1],[4.6,51.3],[4.3,51.3],[4.3,51.1]]]},
       "lowerLimit":{"value":0,"unit":1,"referenceDatum":0},"upperLimit":{"value":2000,"unit":1,"referenceDatum":1},
       "frequencies":[{"value":"119.705","unit":2,"name":"Antwerpen Tower","primary":true}]},
      {"_id":"as-tma","name":"BRUSSELS TMA ONE","type":7,"icaoClass":2,
       "geometry":{"type":"Polygon","coordinates":[[[4.2,51.0],[4.8,51.0],[4.8,50.7],[4.2,50.7]]]},
       "lowerLimit":{"value":1500,"unit":1,"referenceDatum":1},"upperLimit":{"value":45,"unit":6,"referenceDatum":2}},
      {"_id":"as-r","name":"EBR02","type":1,"icaoClass":8,"byNotam":true,"remarks":"Activity by NOTAM",
       "geometry":{"type":"Polygon","coordinates":[[[4.0,50.5],[4.1,50.5],[4.1,50.6],[4.0,50.5]]]},
       "lowerLimit":{"value":0,"unit":1,"referenceDatum":0},"upperLimit":{"value":2000,"unit":0,"referenceDatum":1}},
      {"_id":"as-tra","name":"TRA EAST","type":8,"icaoClass":8,"onRequest":true,
       "geometry":{"type":"MultiPolygon","coordinates":[
         [[[5.0,50.0],[5.2,50.0],[5.2,50.2],[5.0,50.0]]],
         [[[5.5,50.0],[5.7,50.0],[5.7,50.2],[5.5,50.0]]],
         [[[6.0,50.0],[6.0,50.0]]]]},
       "lowerLimit":{"value":45,"unit":6,"referenceDatum":2},"upperLimit":{"value":999,"unit":6,"referenceDatum":2}},
      {"_id":"as-alert","name":"ALERT ONE","type":17,"icaoClass":8,
       "geometry":{"type":"Polygon","coordinates":[[[3.0,51.0],[3.1,51.0],[3.1,51.1],[3.0,51.0]]]},
       "lowerLimit":{"value":0,"unit":1,"referenceDatum":0},"upperLimit":{"value":1000,"unit":1,"referenceDatum":0}},
      {"_id":"as-mctr","name":"BEAUVECHAIN MIL CTR","type":4,"icaoClass":3,
       "geometry":{"type":"Polygon","coordinates":[[[4.7,50.7],[4.8,50.7],[4.8,50.8],[4.7,50.7]]]},
       "lowerLimit":{"value":0,"unit":1,"referenceDatum":0},"upperLimit":{"value":2500,"unit":1,"referenceDatum":1}},
      {"_id":"as-nolimits","name":"NO LIMITS","type":0,
       "geometry":{"type":"Polygon","coordinates":[[[3.0,50.0],[3.1,50.0],[3.1,50.1],[3.0,50.0]]]}},
      {"_id":"as-nogeo","name":"NO GEOMETRY","type":1},
      {"_id":"as-point","name":"POINTY","type":1,"geometry":{"type":"Point","coordinates":[4,50]}}
    ]}
    """

    static let navaids = """
    [
      {"_id":"nav-hul","name":"HULDENBERG","identifier":"hul","type":4,"frequency":{"value":"114.450","unit":2},
       "channel":"91X","geometry":{"type":"Point","coordinates":[4.6378,50.7503]},
       "elevation":{"value":100,"unit":0},"magneticDeclination":1.5,"country":"BE"},
      {"_id":"nav-ndb","name":"TEST NDB","identifier":"TN","type":2,"frequency":{"value":0.399,"unit":2},
       "geometry":{"type":"Point","coordinates":[2.65,51.09]}},
      {"_id":"nav-dme","name":"TEST DME","identifier":"TD","type":0,"channel":"60X",
       "geometry":{"type":"Point","coordinates":[3.0,51.0]}},
      {"_id":"nav-unknown","name":"MYSTERY","identifier":"MYS","type":99,"frequency":{"value":"112.200","unit":2},
       "geometry":{"type":"Point","coordinates":[3.5,50.5]}},
      {"_id":"nav-khz","name":"KHZ VOR","identifier":"KHZ","type":3,"frequency":{"value":114450,"unit":1},
       "geometry":{"type":"Point","coordinates":[4.0,50.0]}},
      {"_id":"nav-noident","name":"NO IDENT","type":3,"geometry":{"type":"Point","coordinates":[4.0,50.0]}}
    ]
    """

    static let reportingPoints = """
    {"page":1,"totalPages":1,"items":[
      {"_id":"rp-n","name":"NOVEMBER","identifier":"N","compulsory":true,"airports":["oaid-ebaw"],"country":"BE",
       "geometry":{"type":"Point","coordinates":[4.47,51.27]}},
      {"_id":"rp-zh","name":"ECHO","airports":[{"_id":"oaid-ebzh"}],"description":"Echo - Zonhoven",
       "geometry":{"type":"Point","coordinates":[5.35,50.99]}},
      {"_id":"rp-orphan","name":"ORPHAN","airports":["oaid-unknown"],"geometry":{"type":"Point","coordinates":[5.0,50.0]}},
      {"_id":"rp-noname","geometry":{"type":"Point","coordinates":[5.0,50.0]}}
    ]}
    """

    static let obstacles = """
    {"page":1,"totalPages":1,"items":[
      {"_id":"ob-1","name":"Windturbine Kallo","elevation":{"value":150,"unit":0},"height":{"value":140,"unit":0},
       "lighted":true,"geometry":{"type":"Point","coordinates":[4.27,51.25]}},
      {"_id":"ob-2","name":"Schoorsteen Langerlo","elevation":{"value":10,"unit":0},"height":{"value":120,"unit":0},
       "geometry":{"type":"Point","coordinates":[5.48,50.98]}},
      {"_id":"ob-3","name":"Kraan haven","height":{"value":300,"unit":1},"geometry":{"type":"Point","coordinates":[4.3,51.3]}},
      {"_id":"ob-4","name":"Nothing","geometry":{"type":"Point","coordinates":[4.3,51.3]}}
    ]}
    """
}

@Suite struct OpenAIPDecoderTests {
    let decoder = OpenAIPDecoder()

    func decode(_ text: String, _ resource: OpenAIPResource) throws -> OpenAIPPage {
        try decoder.decodePage(Data(text.utf8), resource: resource)
    }

    @Test func airportsPage() throws {
        let page = try decode(OpenAIPSamples.airportsPage1, .airports)
        #expect(page.page == 1 && page.totalPages == 2 && page.totalCount == 7 && page.limit == 5)
        #expect(page.nextPage == 2)
        #expect(page.itemCount == 5)
        #expect(page.decodedCount == 3)
        #expect(page.airports.map(\.id) == ["EBAW", "EBZH", "openaip-oaid-ulm"])
        #expect(page.airportICAOByOpenAIPID == ["oaid-ebaw": "EBAW", "oaid-ebzh": "EBZH"])

        let ebaw = page.airports[0]
        #expect(ebaw.icao == "EBAW" && ebaw.iata == "ANR" && ebaw.name == "ANTWERP" && ebaw.country == "BE")
        #expect(ebaw.type == .international)
        #expect(approx(ebaw.elevationFt, 39.37, 0.01))
        #expect(ebaw.fuel == [.avgas100LL, .jetA1])
        #expect(ebaw.source == "openAIP")
        // Primary frequency first; ATIS given in kHz.
        #expect(ebaw.frequencies.map(\.type) == [.tower, .ground, .atis])
        #expect(ebaw.frequencies[0] == Frequency(mhz: 119.705, type: .tower, name: "Antwerpen Tower"))
        #expect(approx(ebaw.frequencies[2].mhz, 130.8))
        // Two directions paired into one runway.
        let rwy = try #require(ebaw.runways.first)
        #expect(ebaw.runways.count == 1)
        #expect(rwy.designator == "11/29" && rwy.lengthM == 1510 && rwy.widthM == 45)
        #expect(rwy.surface == .asphalt && rwy.lighted)
        #expect(rwy.ends.map(\.ident) == ["11", "29"])
        #expect(rwy.ends[0].trueHeading == 108 && rwy.ends[1].trueHeading == 288)
        #expect(rwy.ends[0].toraM == 1510 && rwy.ends[0].ldaM == 1400 && rwy.ends[0].todaM == nil)
        #expect(near(rwy.ends[0].threshold, Coordinate(51.1910, 4.4480)))
        #expect(approx(rwy.ends[0].elevationFt, 32.81, 0.01))

        let ebzh = page.airports[1]
        #expect(ebzh.type == .privateStrip)
        #expect(ebzh.elevationFt == 135)
        #expect(ebzh.runways.count == 1)
        let grass = ebzh.runways[0]
        #expect(grass.designator == "05/23" && grass.surface == .grass && !grass.lighted)
        #expect(approx(grass.lengthM, 609.6, 0.01))
        #expect(grass.ends.map(\.trueHeading) == [50, 230])

        let ulm = page.airports[2]
        #expect(ulm.icao == nil && ulm.type == .airfield && ulm.elevationFt == 0 && ulm.country == "")

        #expect(page.issues.contains { $0.message.contains("runway without designator") })
        #expect(page.issues.contains { $0.message.contains("unknown type code 99") })
        #expect(page.issues.contains { $0.message.contains("no elevation") })
        #expect(page.issues.contains { $0.severity == .error && $0.message.contains("not an object") })
        #expect(page.issues.contains { $0.severity == .error && $0.message.contains("'Nowhere'") })
    }

    @Test func parallelRunwaysPairLeftWithRight() throws {
        let page = try decode(OpenAIPSamples.airportsPage2, .airports)
        #expect(page.nextPage == nil)
        let ebbr = try #require(page.airports.first)
        #expect(ebbr.runways.map(\.designator) == ["07L/25R", "07R/25L", "01/19"])
        #expect(ebbr.runways[0].ends.map(\.trueHeading) == [65, 245])
    }

    @Test func airspacesPage() throws {
        let page = try decode(OpenAIPSamples.airspaces, .airspaces)
        #expect(page.itemCount == 9)
        let byID = Dictionary(uniqueKeysWithValues: page.airspaces.map { ($0.id, $0) })
        #expect(page.airspaces.count == 7)

        let ctr = try #require(byID["openaip-as-ctr"])
        #expect(ctr.type == .ctr && ctr.airspaceClass == .d && ctr.country == "BE")
        #expect(ctr.lower == .ground && ctr.upper == .feetMSL(2000))
        #expect(ctr.frequencies == [Frequency(mhz: 119.705, type: .tower, name: "Antwerpen Tower")])
        #expect(ctr.activation.kind == .permanent)
        #expect(ctr.source == "openAIP")

        let tma = try #require(byID["openaip-as-tma"])
        #expect(tma.type == .tma && tma.airspaceClass == .c)
        #expect(tma.lower == .feetMSL(1500) && tma.upper == .flightLevel(45))
        #expect(tma.polygons[0].first == tma.polygons[0].last) // ring closed

        let r = try #require(byID["openaip-as-r"])
        #expect(r.type == .restricted && r.airspaceClass == .unclassified)
        #expect(r.activation.kind == .notam)
        #expect(r.remarks == "Activity by NOTAM")
        #expect(approx(r.upper.altitudeFt(), 6561.68, 0.01))

        let tra = try #require(byID["openaip-as-tra"])
        #expect(tra.type == .tra && tra.polygons.count == 2)
        #expect(tra.lower == .flightLevel(45) && tra.upper == .unlimited)
        #expect(tra.activation.kind == .aup)
        #expect(tra.remarks == "On request")

        let alert = try #require(byID["openaip-as-alert"])
        #expect(alert.type == .other && alert.remarks == "Alert area")
        #expect(alert.upper == .feetAGL(1000))

        #expect(byID["openaip-as-mctr"]?.type == .militaryCTR)
        #expect(byID["openaip-as-mctr"]?.activation.kind == .militaryHours)

        let none = try #require(byID["openaip-as-nolimits"])
        #expect(none.lower == .ground && none.upper == .unlimited)
        #expect(page.issues.contains { $0.message.contains("no lower limit") })
        #expect(page.issues.contains { $0.message.contains("no upper limit") })
        #expect(page.issues.contains { $0.severity == .error && $0.message.contains("NO GEOMETRY") })
        #expect(page.issues.contains { $0.severity == .error && $0.message.contains("unsupported geometry 'Point'") })
    }

    @Test func navaidsTopLevelArray() throws {
        let page = try decode(OpenAIPSamples.navaids, .navaids)
        #expect(page.page == 1 && page.totalPages == 1 && page.nextPage == nil && page.itemCount == 6)
        #expect(page.navaids.map(\.ident) == ["HUL", "TN", "TD", "MYS", "KHZ"])
        let hul = page.navaids[0]
        #expect(hul.id == "openaip-nav-hul" && hul.type == .vorDME && approx(hul.frequency, 114.45))
        #expect(hul.channel == "91X" && hul.magneticVariation == 1.5 && hul.country == "BE")
        #expect(approx(hul.elevationFt, 328.08, 0.01))
        #expect(page.navaids[1].type == .ndb && approx(page.navaids[1].frequency, 399, 1e-6))
        #expect(page.navaids[2].type == .dme && page.navaids[2].frequency == 0)
        #expect(page.navaids[3].type == .vor && approx(page.navaids[3].frequency, 112.2))
        #expect(approx(page.navaids[4].frequency, 114.45))
        #expect(page.issues.contains { $0.message.contains("MYSTERY") && $0.message.contains("VOR assumed") })
        #expect(page.issues.contains { $0.severity == .error && $0.message.contains("no identifier") })
        #expect(!page.issues.contains { $0.message.contains("TEST DME") }) // DMEs need no frequency
    }

    @Test func reportingPointsAndObstacles() throws {
        let rp = try decode(OpenAIPSamples.reportingPoints, .reportingPoints)
        #expect(rp.reportingPoints.map(\.ident) == ["N", "ECHO", "ORPHAN"])
        #expect(rp.reportingPoints[0].compulsory && rp.reportingPoints[0].name == "NOVEMBER")
        #expect(rp.reportingPoints[1].name == "Echo - Zonhoven")
        #expect(rp.reportingPointAirportIDs["openaip-rp-zh"] == ["oaid-ebzh"])
        #expect(rp.issues.contains { $0.message.contains("no name") })

        let ob = try decode(OpenAIPSamples.obstacles, .obstacles)
        #expect(ob.obstacles.count == 3)
        let turbine = ob.obstacles[0]
        #expect(turbine.type == .windTurbine && turbine.lighted)
        #expect(approx(turbine.elevationFt, 492.13, 0.01) && approx(turbine.heightAGLFt, 459.32, 0.01))
        let chimney = ob.obstacles[1]
        #expect(chimney.type == .chimney && approx(chimney.elevationFt, 426.51, 0.01))
        let crane = ob.obstacles[2]
        #expect(crane.type == .crane && crane.elevationFt == 300 && crane.heightAGLFt == 300)
        #expect(ob.issues.contains { $0.message.contains("read as ground elevation") })
        #expect(ob.issues.contains { $0.message.contains("height used as top AMSL") })
        #expect(ob.issues.contains { $0.severity == .error && $0.message.contains("'Nothing'") })
    }

    @Test func databaseMergesPages() throws {
        let pages = try [
            decode(OpenAIPSamples.airportsPage1, .airports),
            decode(OpenAIPSamples.airportsPage2, .airports),
            decode(OpenAIPSamples.airspaces, .airspaces),
            decode(OpenAIPSamples.navaids, .navaids),
            decode(OpenAIPSamples.reportingPoints, .reportingPoints),
            decode(OpenAIPSamples.obstacles, .obstacles),
        ]
        let db = decoder.database(from: pages, generatedAt: BE.t0, airacCycle: "2613")
        // EBAW appears on both pages: later page wins, original order kept.
        #expect(db.airports.map(\.id) == ["EBAW", "EBZH", "openaip-oaid-ulm", "EBBR"])
        #expect(db.airports[0].name == "ANTWERP INTL")
        #expect(db.airspaces.count == 7 && db.navaids.count == 5 && db.obstacles.count == 3)
        #expect(db.reportingPoints.map(\.airportICAO) == ["EBAW", "EBZH", nil])
        #expect(db.airacCycle == "2613" && db.generatedAt == BE.t0)
        #expect(db.provenance == "openAIP (openaip.net): 4 aerodromes, 7 airspaces, 5 navaids, 3 reporting points, 3 obstacles")
        #expect(decoder.database(from: []).provenance == "openAIP (openaip.net)")
    }

    func decodeError(_ text: String) -> OpenAIPDecodingError? {
        do {
            _ = try decoder.decodePage(Data(text.utf8), resource: .airports)
            return nil
        } catch {
            return (error as Any) as? OpenAIPDecodingError
        }
    }

    @Test func wholeResponseErrors() {
        #expect(decodeError("<html>502 Bad Gateway</html>") == .invalidJSON)
        #expect(decodeError(#"{"statusCode":401,"message":"Unauthorized"}"#) == .apiError(statusCode: 401, message: "Unauthorized"))
        #expect(decodeError(#"{"error":"rate limited"}"#) == .apiError(statusCode: nil, message: "rate limited"))
        #expect(decodeError(#"{"foo":1}"#) == .unexpectedShape("no \"items\" array"))
        #expect(decodeError("[") == .invalidJSON)
        #expect(OpenAIPDecodingError.apiError(statusCode: 401, message: "Unauthorized").description == "openAIP error 401: Unauthorized")
        let empty = try? decoder.decodePage(Data(#"{"items":[]}"#.utf8), resource: .navaids)
        #expect(empty?.itemCount == 0 && empty?.issues.isEmpty == true)
    }

    @Test func limitHelpers() throws {
        func limit(_ s: String) throws -> VerticalLimit? { OpenAIPDecoder.verticalLimit(try FormatJSON.parse(Data(s.utf8))) }
        #expect(try limit(#"{"value":0,"unit":1,"referenceDatum":0}"#) == .ground)
        #expect(try limit(#"{"value":500,"unit":1,"referenceDatum":0}"#) == .feetAGL(500))
        #expect(try limit(#"{"value":4500,"unit":1,"referenceDatum":1}"#) == .feetMSL(4500))
        #expect(try limit(#"{"value":65,"unit":6,"referenceDatum":2}"#) == .flightLevel(65))
        #expect(try limit(#"{"value":6500,"unit":"ft","referenceDatum":"STD"}"#) == .flightLevel(65))
        #expect(try limit(#"{"value":999,"unit":6,"referenceDatum":2}"#) == .unlimited)
        #expect(try limit(#"{"value":99999,"unit":1,"referenceDatum":1}"#) == .unlimited)
        #expect(try limit(#"{"value":300,"unit":"m","referenceDatum":"MSL"}"#).map { approx($0.altitudeFt(), 984.25, 0.01) } == true)
        #expect(try limit(#"{"unit":1}"#) == nil)
        #expect(OpenAIPDecoder.feet(.number(1200)) == 1200)
        #expect(OpenAIPDecoder.metres(try FormatJSON.parse(Data(#"{"value":1000,"unit":1}"#.utf8))).map { approx($0, 304.8) } == true)
        #expect(OpenAIPDecoder.obstacleType(name: "Éolienne Estinnes") == .windTurbine)
        #expect(OpenAIPDecoder.obstacleType(name: "TV mast Sint-Pieters-Leeuw") == .mast)
        #expect(OpenAIPDecoder.obstacleType(name: nil) == .other)
        #expect(OpenAIPDecoder.airspaceClass(code: 6) == .g && OpenAIPDecoder.airspaceClass(code: 42) == .unclassified)
        #expect(OpenAIPDecoder.airspaceType(code: 1234, name: "X") == .other)
    }
}

@Suite struct OpenAIPResourceTests {
    @Test func urlsAndRequests() throws {
        #expect(OpenAIPResource.airports.url()?.absoluteString == "https://api.core.openaip.net/api/airports?country=BE&page=1&limit=1000")
        #expect(OpenAIPResource.reportingPoints.url(country: "lu", page: 3, limit: 50)?.absoluteString
                == "https://api.core.openaip.net/api/reporting-points?country=LU&page=3&limit=50")
        #expect(OpenAIPResource.obstacles.url(page: -2, limit: 5000, baseURL: "https://example.test/api/")?.absoluteString
                == "https://example.test/api/obstacles?country=BE&page=1&limit=1000")
        let request = try #require(OpenAIPResource.airspaces.request(apiKey: "test-key", timeout: 12))
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "x-openaip-api-key") == "test-key")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(request.timeoutInterval == 12)
        #expect(OpenAIPResource.allCases.map(\.displayName) == ["Aerodromes", "Airspaces", "Navaids", "Reporting points", "Obstacles"])
    }
}
