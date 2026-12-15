import Foundation

/// The interchange formats SkyControl reads and writes, with the metadata the app needs for the
/// share sheet, `fileImporter` and document-type declarations.
///
/// Uniform Type Identifiers: `public.*` types are declared by the system. `com.topografix.gpx` and
/// `com.google.earth.kml` are the identifiers commonly exported by other apps; the FPL, GeoJSON and
/// OpenAir identifiers are not system-declared and must be listed as *imported* types in the app's
/// Info.plist (identifiers as used across iOS apps — unverified for FPL/GeoJSON).
public enum InterchangeFileType: String, Codable, CaseIterable, Sendable, Identifiable {
    case gpx
    case kml
    case garminFPL = "fpl"
    case geoJSON = "geojson"
    /// openAIP API JSON (a downloaded or saved page).
    case openAIPJSON = "json"
    case waypointCSV = "csv"
    case openAir = "openair"
    case routeString = "routestring"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gpx: return "GPX"
        case .kml: return "KML (Google Earth)"
        case .garminFPL: return "Garmin flight plan (FPL)"
        case .geoJSON: return "GeoJSON"
        case .openAIPJSON: return "openAIP JSON"
        case .waypointCSV: return "Waypoints CSV"
        case .openAir: return "OpenAir airspace"
        case .routeString: return "ICAO route string"
        }
    }

    /// File-name extensions, preferred first.
    public var fileExtensions: [String] {
        switch self {
        case .gpx: return ["gpx"]
        case .kml: return ["kml"]
        case .garminFPL: return ["fpl"]
        case .geoJSON: return ["geojson", "json"]
        case .openAIPJSON: return ["json"]
        case .waypointCSV: return ["csv", "tsv"]
        case .openAir: return ["txt", "air", "openair"]
        case .routeString: return ["txt"]
        }
    }

    public var preferredExtension: String { fileExtensions.first ?? "txt" }

    public var mimeType: String {
        switch self {
        case .gpx: return "application/gpx+xml"
        case .kml: return "application/vnd.google-earth.kml+xml"
        case .garminFPL: return "application/xml"
        case .geoJSON: return "application/geo+json"
        case .openAIPJSON: return "application/json"
        case .waypointCSV: return "text/csv"
        case .openAir, .routeString: return "text/plain"
        }
    }

    /// Uniform Type Identifier of the format.
    public var typeIdentifier: String {
        switch self {
        case .gpx: return "com.topografix.gpx"
        case .kml: return "com.google.earth.kml"
        case .garminFPL: return "com.garmin.fpl"
        case .geoJSON: return "public.geojson"
        case .openAIPJSON: return "public.json"
        case .waypointCSV: return "public.comma-separated-values-text"
        case .openAir: return "be.skycontrol.openair"
        case .routeString: return "public.plain-text"
        }
    }

    /// The system type the format conforms to (for imported-type declarations).
    public var conformingTypeIdentifier: String {
        switch self {
        case .gpx, .kml, .garminFPL: return "public.xml"
        case .geoJSON, .openAIPJSON: return "public.json"
        case .waypointCSV: return "public.comma-separated-values-text"
        case .openAir, .routeString: return "public.plain-text"
        }
    }

    public var canImport: Bool { true }

    /// openAIP JSON is download-only.
    public var canExport: Bool { self != .openAIPJSON }

    /// What the format can carry, for "Export as…" menus.
    public var supportsRoutes: Bool { [.gpx, .kml, .garminFPL, .geoJSON, .routeString].contains(self) }
    public var supportsWaypoints: Bool { [.gpx, .kml, .geoJSON, .waypointCSV].contains(self) }
    public var supportsTracks: Bool { [.gpx, .kml, .geoJSON].contains(self) }
    public var supportsAirspaces: Bool { [.kml, .geoJSON, .openAir, .openAIPJSON].contains(self) }

    /// A file name with this format's extension: "EBAW – EBKT" → "EBAW-EBKT.gpx".
    public func suggestedFileName(for title: String) -> String {
        var base = title.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .map { $0.isLetter || $0.isNumber ? String($0) : ($0 == " " || $0 == "-" || $0 == "–" || $0 == "_" ? "-" : "") }
            .joined()
        while base.contains("--") { base = base.replacingOccurrences(of: "--", with: "-") }
        base = base.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if base.isEmpty { base = "SkyControl" }
        return base + "." + preferredExtension
    }

    // MARK: - Detection

    /// Detects the format from the content (first ~8 KB). The file name's extension decides only when
    /// the content is not conclusive (e.g. XML with an unknown root, or plain text that is neither
    /// OpenAir nor CSV). Returns nil when nothing matches.
    public static func detect(data: Data, filename: String? = nil) -> InterchangeFileType? {
        let ext = filename.map { ($0 as NSString).pathExtension.lowercased() } ?? ""
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            return ext == "kmz" ? .kml : nil // zipped; the KML reader explains that KMZ must be unzipped
        }
        let head = FormatText.decode(data.prefix(8192))
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("<") {
            let lower = trimmed.lowercased()
            if lower.contains("<gpx") { return .gpx }
            if lower.contains("<kml") || lower.contains("http://www.opengis.net/kml") { return .kml }
            if lower.contains("<flight-plan") { return .garminFPL }
            switch ext {
            case "gpx": return .gpx
            case "kml": return .kml
            case "fpl": return .garminFPL
            default: return nil
            }
        }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            let compact = trimmed.filter { !$0.isWhitespace }
            if compact.contains("\"items\":") && (compact.contains("\"totalCount\"") || compact.contains("\"totalPages\"")
                || compact.contains("\"_id\"")) {
                return .openAIPJSON
            }
            if compact.contains("\"FeatureCollection\"") || compact.contains("\"type\":\"Feature\"")
                || (compact.contains("\"coordinates\"") && compact.hasPrefix("{\"type\"")) {
                return .geoJSON
            }
            if compact.hasPrefix("[{"), compact.contains("\"_id\"") { return .openAIPJSON }
            if ext == "geojson" { return .geoJSON }
            return nil
        }
        let lines = FormatText.lines(trimmed).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("*") && !$0.hasPrefix("#") }
        if looksLikeOpenAir(lines) { return .openAir }
        if looksLikeCSV(trimmed) { return .waypointCSV }
        // The route-string heuristic is the weakest test, so a telling extension wins over it.
        switch ext {
        case "gpx": return .gpx
        case "kml", "kmz": return .kml
        case "fpl": return .garminFPL
        case "geojson": return .geoJSON
        case "csv", "tsv": return .waypointCSV
        case "air", "openair": return .openAir
        default: break
        }
        return looksLikeRouteString(lines) ? .routeString : nil
    }

    static func looksLikeOpenAir(_ lines: [String]) -> Bool {
        var hasAC = false, hasGeometry = false
        for line in lines.prefix(300) {
            let u = line.uppercased()
            if u.hasPrefix("AC ") || u == "AC" { hasAC = true }
            if u.hasPrefix("DP ") || u.hasPrefix("DC ") || u.hasPrefix("DB ") || u.hasPrefix("DA ") || u.hasPrefix("V X=")
                || u.hasPrefix("V X =") { hasGeometry = true }
            if hasAC && hasGeometry { return true }
        }
        return false
    }

    static func looksLikeCSV(_ text: String) -> Bool {
        let delimiter = WaypointCSVParser.detectDelimiter(text)
        let rows = WaypointCSVParser.rows(text, delimiter: delimiter.character).filter { $0.fields.count >= 2 }
        guard let first = rows.first else { return false }
        if WaypointCSVParser.columns(fromHeader: first.fields) != nil { return true }
        return first.fields.count >= 2 && WaypointCSVParser.defaultColumns(for: first.fields, delimiter: delimiter) != nil
    }

    static func looksLikeRouteString(_ lines: [String]) -> Bool {
        guard (1...3).contains(lines.count) else { return false }
        let tokens = lines.joined(separator: " ").uppercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard tokens.count >= 2, tokens.allSatisfy({ $0.allSatisfy { ($0.isLetter || $0.isNumber || $0 == "/" || $0 == "-") && $0.isASCII } })
        else { return false }
        func isStrong(_ t: String) -> Bool {
            t == "DCT" || t.contains("/") || RouteStringParser.parseCoordinateToken(t) != nil
                || RouteStringParser.parseSpeedLevel(t) != nil
        }
        let icaoLike = tokens.filter { $0.count == 4 && $0.allSatisfy(\.isLetter) }
        // Plain words are not a route: require DCT / a coordinate / a speed-level group, or ICAO codes only.
        guard tokens.contains(where: isStrong) || icaoLike.count == tokens.count else { return false }
        let recognisable = tokens.filter { isStrong($0) || ($0.count == 4 && $0.allSatisfy(\.isLetter)) }
        return recognisable.count * 2 >= tokens.count
    }
}

/// One-call import: detects the format and runs the matching reader.
public struct InterchangeImporter: Sendable {
    /// Creation date for imported objects without their own time.
    public var importDate: Date
    /// Country stored on airspaces read from OpenAir files (e.g. "BE").
    public var openAirCountry: String?

    public init(importDate: Date = Date(), openAirCountry: String? = nil) {
        self.importDate = importDate
        self.openAirCountry = openAirCountry
    }

    /// Detects the format of `data` and imports it. Unknown content yields an empty result with an error issue.
    public func importFile(data: Data, filename: String? = nil, resolver: InterchangeResolver? = nil) -> InterchangeImportResult {
        guard let type = InterchangeFileType.detect(data: data, filename: filename) else {
            var r = InterchangeImportResult(fileType: nil)
            r.issues.append(.error("Unrecognised file format"
                                   + (filename.map { " (\(($0 as NSString).lastPathComponent))" } ?? "")))
            return r
        }
        return importFile(data: data, as: type, resolver: resolver)
    }

    /// Imports `data` as the given format.
    public func importFile(data: Data, as type: InterchangeFileType, resolver: InterchangeResolver? = nil) -> InterchangeImportResult {
        switch type {
        case .gpx:
            return GPXParser(importDate: importDate).parse(data: data, resolver: resolver)
        case .kml:
            return KMLParser(importDate: importDate).parse(data: data, resolver: resolver)
        case .garminFPL:
            return GarminFPLParser(importDate: importDate).parse(data: data, resolver: resolver)
        case .geoJSON:
            return GeoJSONParser(importDate: importDate).parse(data: data, resolver: resolver)
        case .waypointCSV:
            return WaypointCSVParser(importDate: importDate).parse(data: data)
        case .openAir:
            return OpenAirParser(country: openAirCountry).parse(data: data)
        case .routeString:
            let text = FormatText.decode(data)
            let parsed = RouteStringParser(referenceDate: importDate)
                .parse(text, contextualResolver: { resolver?($0) })
            var r = InterchangeImportResult(fileType: .routeString, issues: parsed.issues)
            if !parsed.route.waypoints.isEmpty { r.routes = [parsed.route] }
            return r
        case .openAIPJSON:
            var r = InterchangeImportResult(fileType: .openAIPJSON)
            guard let resource = OpenAIPDecoder.guessResource(data) else {
                r.issues.append(.error("Could not tell which openAIP collection this file contains"))
                return r
            }
            do {
                let decoder = OpenAIPDecoder()
                let page = try decoder.decodePage(data, resource: resource)
                r.database = decoder.database(from: [page], generatedAt: importDate)
                r.issues = page.issues
                if page.nextPage != nil {
                    r.issues.append(.warning("This file is page \(page.page) of \(page.totalPages) — the other pages are missing"))
                }
            } catch {
                r.issues.append(.error(error.description))
            }
            return r
        }
    }
}

extension OpenAIPDecoder {
    /// Guesses the collection of a saved openAIP response from the fields of its first item.
    static func guessResource(_ data: Data) -> OpenAIPResource? {
        guard let json = try? FormatJSON.parse(data) else { return nil }
        guard let first = (json["items"]?.array ?? json.array)?.first(where: { $0.object != nil }) else { return nil }
        if first["icaoClass"] != nil || first["upperLimit"] != nil || first["lowerLimit"] != nil { return .airspaces }
        if first["runways"] != nil || first["icaoCode"] != nil || first["iataCode"] != nil { return .airports }
        if first["channel"] != nil || (first["identifier"] != nil && first["frequency"] != nil) { return .navaids }
        if first["compulsory"] != nil || first["airports"] != nil { return .reportingPoints }
        if first["height"] != nil { return .obstacles }
        return nil
    }
}
