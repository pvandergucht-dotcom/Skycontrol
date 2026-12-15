import Foundation
import Testing
@testable import SkyFormats
import SkyCore

@Suite struct InterchangeFileTypeTests {
    @Test func metadataIsComplete() {
        for type in InterchangeFileType.allCases {
            #expect(!type.displayName.isEmpty)
            #expect(!type.fileExtensions.isEmpty && type.preferredExtension == type.fileExtensions[0])
            #expect(type.mimeType.contains("/"))
            #expect(type.typeIdentifier.contains("."))
            #expect(type.conformingTypeIdentifier.hasPrefix("public."))
            #expect(type.canImport)
            #expect(type.id == type.rawValue)
        }
        #expect(InterchangeFileType.allCases.filter { !$0.canExport } == [.openAIPJSON])
        #expect(InterchangeFileType.gpx.mimeType == "application/gpx+xml")
        #expect(InterchangeFileType.geoJSON.mimeType == "application/geo+json")
        #expect(InterchangeFileType.kml.typeIdentifier == "com.google.earth.kml")
        #expect(InterchangeFileType.allCases.filter(\.supportsTracks) == [.gpx, .kml, .geoJSON])
        #expect(InterchangeFileType.allCases.filter(\.supportsAirspaces) == [.kml, .geoJSON, .openAIPJSON, .openAir])
        #expect(InterchangeFileType.garminFPL.supportsRoutes && !InterchangeFileType.garminFPL.supportsWaypoints)
    }

    @Test func suggestedFileNames() {
        #expect(InterchangeFileType.gpx.suggestedFileName(for: "EBAW – EBKT") == "EBAW-EBKT.gpx")
        #expect(InterchangeFileType.kml.suggestedFileName(for: "Liège / Spa: VFR tour") == "Liege-Spa-VFR-tour.kml")
        #expect(InterchangeFileType.waypointCSV.suggestedFileName(for: "") == "SkyControl.csv")
        #expect(InterchangeFileType.openAir.suggestedFileName(for: " *** ") == "SkyControl.txt")
        #expect(InterchangeFileType.garminFPL.suggestedFileName(for: "EBOS_EBKT") == "EBOS-EBKT.fpl")
    }

    @Test func detectsEveryWriterOutput() {
        let route = BE.sampleRoute
        func detect(_ text: String, _ filename: String? = nil) -> InterchangeFileType? {
            InterchangeFileType.detect(data: Data(text.utf8), filename: filename)
        }
        #expect(detect(GPXWriter().route(route)) == .gpx)
        #expect(detect(KMLWriter().route(route)) == .kml)
        #expect(detect(GarminFPLWriter().write(route)) == .garminFPL)
        #expect(detect(GeoJSONWriter().route(route)) == .geoJSON)
        #expect(detect(GeoJSONWriter(pretty: false).airspaces(BE.sampleAirspaces)) == .geoJSON)
        #expect(detect(OpenAirWriter().write(BE.sampleAirspaces)) == .openAir)
        #expect(detect(OpenAirWriter(dialect: .extended).write(BE.sampleAirspaces)) == .openAir)
        #expect(detect(WaypointCSVWriter(delimiter: .semicolon, decimalComma: true).write([
            UserWaypoint(name: "Brecht", coordinate: Coordinate(51.35, 4.6)),
        ])) == .waypointCSV)
        #expect(detect(RouteStringWriter(initialSpeedLevel: "N0105VFR").write(route)) == .routeString)
        #expect(detect(OpenAIPSamples.airportsPage1) == .openAIPJSON)
        #expect(detect(OpenAIPSamples.navaids) == .openAIPJSON)
    }

    @Test func detectionFallbacksAndRejections() {
        func detect(_ text: String, _ filename: String? = nil) -> InterchangeFileType? {
            InterchangeFileType.detect(data: Data(text.utf8), filename: filename)
        }
        #expect(detect("") == nil)
        #expect(detect("   \n\t ") == nil)
        #expect(detect("hello world, how are you") == nil)
        #expect(detect("<html><body>404</body></html>") == nil)
        #expect(detect("<?xml version=\"1.0\"?><unknown/>", "plan.fpl") == .garminFPL)
        #expect(detect(#"{"foo": 1}"#) == nil)
        #expect(detect(#"{"foo": 1}"#, "export.geojson") == .geoJSON)
        #expect(detect("just some notes", "points.csv") == .waypointCSV)
        #expect(detect("random words here", "x.air") == .openAir)
        #expect(detect("\u{FEFF}<gpx version=\"1.1\"></gpx>") == .gpx)
        #expect(detect(#"{"type":"Point","coordinates":[4.48,50.9]}"#) == .geoJSON)
        let zip = Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0x00])
        #expect(InterchangeFileType.detect(data: zip, filename: "Map.KMZ") == .kml)
        #expect(InterchangeFileType.detect(data: zip, filename: "archive.zip") == nil)
        #expect(InterchangeFileType.detect(data: Data([0x00, 0xFF, 0x13, 0x37])) == nil)
    }
}

@Suite struct InterchangeImporterTests {
    let importer = InterchangeImporter(importDate: BE.t0, openAirCountry: "BE")

    @Test func importsEachFormat() throws {
        let route = BE.sampleRoute
        let gpx = importer.importFile(data: GPXWriter().data(routes: [route]), filename: "route.gpx")
        #expect(gpx.fileType == .gpx && gpx.routes.count == 1)

        let kml = importer.importFile(data: KMLWriter().data(airspaces: BE.sampleAirspaces))
        #expect(kml.fileType == .kml && kml.airspaces.count == 3)

        let fpl = importer.importFile(data: GarminFPLWriter().data(route))
        #expect(fpl.fileType == .garminFPL && fpl.routes.first?.waypoints.count == 5)

        let geo = importer.importFile(data: GeoJSONWriter().data(tracks: [BE.sampleTrack]))
        #expect(geo.fileType == .geoJSON && geo.tracks.first?.points.count == 12)

        let csv = importer.importFile(data: Data("name,lat,lon\nBrecht,51.35,4.6\n".utf8), filename: "vrp.csv")
        #expect(csv.fileType == .waypointCSV && csv.waypoints.first?.createdAt == BE.t0)

        let air = importer.importFile(data: OpenAirWriter().data(BE.sampleAirspaces), filename: "be.txt")
        #expect(air.fileType == .openAir && air.airspaces.count == 3)
        #expect(air.airspaces.allSatisfy { $0.country == "BE" })
        #expect(air.summary == "3 airspaces")
    }

    @Test func routeStringUsesResolver() throws {
        let r = importer.importFile(data: Data("EBAW DCT HUL DCT EBKT\n".utf8), filename: "route.txt",
                                    resolver: { RouteDB.resolve($0.identifier) })
        #expect(r.fileType == .routeString)
        let route = try #require(r.routes.first)
        #expect(route.waypoints.map(\.referenceID) == ["EBAW", "nav-HUL", "EBKT"])
        #expect(r.issues.isEmpty)

        let unresolved = importer.importFile(data: Data("EBAW DCT HUL".utf8), as: .routeString)
        #expect(unresolved.routes.isEmpty && unresolved.hasErrors)
    }

    @Test func openAIPFilesBecomeADatabase() throws {
        let page = importer.importFile(data: Data(OpenAIPSamples.airportsPage1.utf8), filename: "airports.json")
        #expect(page.fileType == .openAIPJSON)
        let db = try #require(page.database)
        #expect(db.airports.count == 3 && db.generatedAt == BE.t0)
        #expect(page.issues.contains { $0.message == "This file is page 1 of 2 — the other pages are missing" })
        #expect(page.summary == "3 aerodromes")
        #expect(!page.isEmpty)

        for (sample, resource) in [(OpenAIPSamples.airspaces, OpenAIPResource.airspaces), (OpenAIPSamples.navaids, .navaids),
                                   (OpenAIPSamples.reportingPoints, .reportingPoints), (OpenAIPSamples.obstacles, .obstacles),
                                   (OpenAIPSamples.airportsPage2, .airports)] {
            #expect(OpenAIPDecoder.guessResource(Data(sample.utf8)) == resource)
        }

        let unknown = importer.importFile(data: Data(#"{"items":[{"_id":"x","foo":1}],"totalCount":1}"#.utf8), filename: "x.json")
        #expect(unknown.fileType == .openAIPJSON && unknown.hasErrors && unknown.isEmpty)
        let apiError = importer.importFile(data: Data(#"{"statusCode":401,"message":"Unauthorized"}"#.utf8), as: .openAIPJSON)
        #expect(apiError.hasErrors)
        let notJSON = importer.importFile(data: Data("nope".utf8), as: .openAIPJSON)
        #expect(notJSON.hasErrors)
    }

    @Test func unknownContent() {
        let r = importer.importFile(data: Data("hello world, how are you".utf8), filename: "/tmp/notes.txt")
        #expect(r.fileType == nil)
        #expect(r.issues == [InterchangeIssue(severity: .error, message: "Unrecognised file format (notes.txt)")])
        #expect(r.isEmpty && r.summary.isEmpty && r.worstSeverity == .error)
    }

    @Test func forcedTypeOnWrongContentReportsErrors() {
        for type in InterchangeFileType.allCases {
            let r = importer.importFile(data: Data([0xFF, 0xFE, 0x00, 0x01, 0x02]), as: type)
            #expect(r.isEmpty, "\(type)")
            #expect(r.worstSeverity != nil, "\(type) should explain why nothing was imported")
        }
    }
}
