import Foundation
import SkyCore

/// Field separator of a waypoint CSV file.
public enum WaypointCSVDelimiter: String, Codable, CaseIterable, Sendable {
    case comma = ","
    case semicolon = ";"
    case tab = "\t"

    var character: Character {
        switch self {
        case .comma: return ","
        case .semicolon: return ";"
        case .tab: return "\t"
        }
    }
}

/// Reads waypoint lists from CSV.
///
/// * Comma, semicolon or tab separated (auto-detected), RFC 4180 quoting (`"a ""b"""`, embedded newlines).
/// * Header detection: `name`, `latitude`/`lat`, `longitude`/`lon`/`lng`, `elevation_ft`/`elevation`/`elev`
///   (feet), `elevation_m`/`ele` (metres), `notes`/`description`/`comment`, or a single `coordinate`/`position` column.
/// * Without a header the columns are `name, latitude, longitude[, elevation_ft[, notes]]`, or `name, coordinate`.
/// * Coordinates in any notation `CoordinateFormat.parse` understands: `50.9014`, `50°54'05"N`, `N50 54.08`,
///   `5054N`, … (latitude and longitude are parsed together). Decimal commas are accepted in `;`-files.
public struct WaypointCSVParser: Sendable {
    public var importDate: Date

    public init(importDate: Date = Date()) { self.importDate = importDate }

    public func parse(data: Data) -> InterchangeImportResult { parse(FormatText.decode(data)) }

    public func parse(_ text: String) -> InterchangeImportResult {
        var result = InterchangeImportResult(fileType: .waypointCSV)
        let delimiter = Self.detectDelimiter(text)
        let rows = Self.rows(text, delimiter: delimiter.character)
        guard let first = rows.first(where: { !$0.fields.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }) else {
            result.issues.append(.warning("The CSV file is empty"))
            return result
        }

        var columns = Self.columns(fromHeader: first.fields)
        let hasHeader = columns != nil
        if columns == nil {
            columns = Self.defaultColumns(for: first.fields, delimiter: delimiter)
        }
        guard let cols = columns else {
            result.issues.append(.error("Could not recognise the columns (expected name, latitude, longitude)", line: first.line))
            return result
        }

        for row in rows {
            if hasHeader, row.line == first.line { continue }
            if row.fields.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            if row.fields.first?.hasPrefix("#") == true { continue }
            func field(_ index: Int?) -> String? {
                guard let i = index, row.fields.indices.contains(i) else { return nil }
                return FormatText.nonEmpty(row.fields[i])
            }
            let coordinate: Coordinate?
            if let c = cols.coordinate {
                coordinate = field(c).flatMap { FormatText.parseCoordinate($0) ?? OpenAirParser.parseCoordinate($0) }
            } else {
                coordinate = Self.coordinate(latitude: field(cols.latitude), longitude: field(cols.longitude), delimiter: delimiter)
            }
            guard let coordinate else {
                result.issues.append(.error("Row without a valid position — skipped", line: row.line,
                                            excerpt: row.fields.joined(separator: String(delimiter.character))))
                continue
            }
            var elevationFt: Double?
            if let e = field(cols.elevation) {
                elevationFt = Self.elevationFeet(e, defaultMetres: cols.elevationInMetres, delimiter: delimiter)
                if elevationFt == nil {
                    result.issues.append(.warning("Unreadable elevation ignored", line: row.line, excerpt: e))
                }
            }
            let name = field(cols.name) ?? FormatText.coordinateLabel(coordinate)
            if field(cols.name) == nil {
                result.issues.append(.warning("Row without a name — position used as name", line: row.line))
            }
            result.waypoints.append(UserWaypoint(name: name, coordinate: coordinate, elevationFt: elevationFt,
                                                 notes: field(cols.notes), createdAt: importDate))
        }
        if result.waypoints.isEmpty && !result.hasErrors {
            result.issues.append(.warning("No waypoints found in the CSV file"))
        }
        return result
    }

    // MARK: - Columns

    struct Columns: Equatable {
        var name: Int?
        var latitude: Int?
        var longitude: Int?
        var coordinate: Int?
        var elevation: Int?
        var elevationInMetres = false
        var notes: Int?
    }

    static func columns(fromHeader fields: [String]) -> Columns? {
        var c = Columns()
        for (i, raw) in fields.enumerated() {
            let h = raw.trimmingCharacters(in: .whitespaces).lowercased()
                .replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
            switch h {
            case "name", "ident", "identifier", "waypoint", "wpt", "id", "naam", "nom", "title", "code":
                if c.name == nil { c.name = i }
            case "latitude", "lat", "lat_deg", "latitude_deg", "breedte", "breedtegraad":
                c.latitude = i
            case "longitude", "lon", "lng", "long", "lon_deg", "longitude_deg", "lengte", "lengtegraad":
                c.longitude = i
            case "coordinate", "coordinates", "position", "coord", "coords", "location":
                c.coordinate = i
            case "elevation_ft", "elev_ft", "elevation", "elev", "alt", "altitude", "altitude_ft", "height_ft":
                c.elevation = i
            case "elevation_m", "elev_m", "ele", "altitude_m", "height_m":
                c.elevation = i
                c.elevationInMetres = true
            case "notes", "note", "description", "desc", "comment", "comments", "remarks", "remark", "opmerking":
                c.notes = i
            default:
                continue
            }
        }
        let hasPosition = (c.latitude != nil && c.longitude != nil) || c.coordinate != nil
        return hasPosition ? c : nil
    }

    /// Layout of a header-less file, guessed from its first row. Optional trailing columns
    /// (elevation in feet, notes) are read from every row that has them.
    static func defaultColumns(for fields: [String], delimiter: WaypointCSVDelimiter) -> Columns? {
        // `name, "51°12'N 002°52'E"[, notes]` — a complete position in the second column.
        if fields.count >= 2, Double(fields[1].trimmingCharacters(in: .whitespaces)) == nil,
           FormatText.parseCoordinate(fields[1]) != nil || OpenAirParser.parseCoordinate(fields[1]) != nil {
            return Columns(name: 0, coordinate: 1, notes: 2)
        }
        if fields.count >= 3 {
            if coordinate(latitude: fields[1], longitude: fields[2], delimiter: delimiter) != nil {
                return Columns(name: 0, latitude: 1, longitude: 2, elevation: 3, notes: 4)
            }
            if coordinate(latitude: fields[0], longitude: fields[1], delimiter: delimiter) != nil {
                return Columns(name: 2, latitude: 0, longitude: 1, elevation: 3, notes: 4)
            }
        }
        return nil
    }

    static func coordinate(latitude: String?, longitude: String?, delimiter: WaypointCSVDelimiter) -> Coordinate? {
        guard var lat = latitude?.trimmingCharacters(in: .whitespaces), var lon = longitude?.trimmingCharacters(in: .whitespaces),
              !lat.isEmpty, !lon.isEmpty else { return nil }
        if delimiter != .comma {
            if lat.filter({ $0 == "," }).count == 1, !lat.contains(".") { lat = lat.replacingOccurrences(of: ",", with: ".") }
            if lon.filter({ $0 == "," }).count == 1, !lon.contains(".") { lon = lon.replacingOccurrences(of: ",", with: ".") }
        }
        if let la = Double(lat), let lo = Double(lon) {
            let c = Coordinate(latitude: la, longitude: lo)
            return c.isValid ? c : nil
        }
        if let c = FormatText.parseCoordinate(lat + " " + lon) { return c }
        return OpenAirParser.parseCoordinate(lat + " " + lon)
    }

    static func elevationFeet(_ text: String, defaultMetres: Bool, delimiter: WaypointCSVDelimiter) -> Double? {
        let s = text.lowercased().filter { !$0.isWhitespace }
        var numberPart = String(s.prefix { $0.isNumber || $0 == "." || $0 == "," || $0 == "-" || $0 == "+" })
        let unit = s.dropFirst(numberPart.count)
        if numberPart.contains(","), !numberPart.contains(".") { numberPart = numberPart.replacingOccurrences(of: ",", with: ".") }
        guard let v = FormatText.double(numberPart) else { return nil }
        if unit.hasPrefix("ft") || unit.hasPrefix("feet") || unit.hasPrefix("'") { return v }
        if unit.hasPrefix("m") { return UnitConversion.metersToFeet(v) }
        guard unit.isEmpty else { return nil }
        return defaultMetres ? UnitConversion.metersToFeet(v) : v
    }

    // MARK: - CSV tokenising

    struct Row {
        var line: Int
        var fields: [String]
    }

    /// The delimiter that occurs most often (outside quotes) in the first lines.
    static func detectDelimiter(_ text: String) -> WaypointCSVDelimiter {
        var counts: [WaypointCSVDelimiter: Int] = [:]
        var inQuotes = false
        var lines = 0
        for ch in text {
            if ch == "\"" { inQuotes.toggle(); continue }
            if inQuotes { continue }
            if ch == "\n" || ch == "\r\n" || ch == "\r" { lines += 1; if lines >= 5 { break } }
            for d in WaypointCSVDelimiter.allCases where d.character == ch { counts[d, default: 0] += 1 }
        }
        // Semicolon wins ties with comma (decimal commas in ;-files).
        let semicolons = counts[.semicolon] ?? 0, commas = counts[.comma] ?? 0, tabs = counts[.tab] ?? 0
        if tabs > semicolons && tabs > commas { return .tab }
        if semicolons > 0 && semicolons >= commas / 2 { return .semicolon }
        return commas > 0 ? .comma : (semicolons > 0 ? .semicolon : .comma)
    }

    /// RFC 4180 tokenising with quoted fields, doubled quotes and embedded newlines; line numbers are 1-based.
    static func rows(_ text: String, delimiter: Character) -> [Row] {
        var rows: [Row] = []
        var fields: [String] = []
        var field = ""
        var inQuotes = false
        var line = 1, rowStart = 1
        var chars = Array(text)
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        func endRow() {
            fields.append(field)
            rows.append(Row(line: rowStart, fields: fields))
            fields = []; field = ""
        }
        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { inQuotes = false }
                } else {
                    if ch == "\n" || ch == "\r\n" || ch == "\r" { line += 1 }
                    field.append(ch)
                }
            } else if ch == "\"" && field.trimmingCharacters(in: .whitespaces).isEmpty {
                field = ""
                inQuotes = true
            } else if ch == delimiter {
                fields.append(field); field = ""
            } else if ch == "\r" || ch == "\n" || ch == "\r\n" {
                endRow()
                line += 1
                if ch == "\r", i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
                rowStart = line
            } else {
                field.append(ch)
            }
            i += 1
        }
        if !field.isEmpty || !fields.isEmpty { endRow() }
        return rows
    }
}

/// Writes waypoints as CSV: `name,latitude,longitude,elevation_ft,notes` with decimal degrees.
public struct WaypointCSVWriter: Sendable {
    public var delimiter: WaypointCSVDelimiter
    /// Write decimal commas (`50,901400`) — for spreadsheet apps set to a Belgian/French/Dutch locale.
    /// Only honoured with a semicolon or tab delimiter.
    public var decimalComma: Bool
    public var includeHeader: Bool

    public init(delimiter: WaypointCSVDelimiter = .comma, decimalComma: Bool = false, includeHeader: Bool = true) {
        self.delimiter = delimiter
        self.decimalComma = decimalComma
        self.includeHeader = includeHeader
    }

    public static let header = ["name", "latitude", "longitude", "elevation_ft", "notes"]

    public func write(_ waypoints: [UserWaypoint]) -> String {
        let d = String(delimiter.character)
        var lines: [String] = []
        if includeHeader { lines.append(Self.header.joined(separator: d)) }
        for w in waypoints {
            let fields = [
                w.name,
                number(w.coordinate.latitude, 6),
                number(w.coordinate.longitude, 6),
                w.elevationFt.map { number($0, 0) } ?? "",
                w.notes ?? "",
            ]
            lines.append(fields.map(quote).joined(separator: d))
        }
        return lines.isEmpty ? "" : lines.joined(separator: "\r\n") + "\r\n"
    }

    public func data(_ waypoints: [UserWaypoint]) -> Data { Data(write(waypoints).utf8) }

    private func number(_ v: Double, _ decimals: Int) -> String {
        let s = String(format: "%.\(decimals)f", v)
        return decimalComma && delimiter != .comma ? s.replacingOccurrences(of: ".", with: ",") : s
    }

    private func quote(_ field: String) -> String {
        let needs = field.unicodeScalars.contains { $0 == "\"" || $0 == "\n" || $0 == "\r" }
            || field.contains(delimiter.character) || field.hasPrefix(" ") || field.hasSuffix(" ")
        return needs ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : field
    }
}
