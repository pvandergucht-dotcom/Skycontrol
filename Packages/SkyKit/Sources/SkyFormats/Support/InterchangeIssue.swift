import Foundation
import SkyCore

/// A problem met while importing (or exporting) an interchange file.
///
/// Importers in SkyFormats never drop data silently: every skipped record,
/// repaired value or assumption is reported as an issue so the app can show
/// "3 airspaces skipped — tap for details".
public struct InterchangeIssue: Hashable, Sendable, CustomStringConvertible {
    /// How serious the issue is.
    public enum Severity: String, Codable, CaseIterable, Sendable, Comparable {
        /// Something was ignored that carries no navigation data (styling, labels, …).
        case info
        /// Data was imported, but repaired or completed with an assumption.
        case warning
        /// A record could not be imported and was skipped.
        case error

        private var rank: Int { switch self { case .info: 0; case .warning: 1; case .error: 2 } }
        public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rank < rhs.rank }
    }

    public var severity: Severity
    /// 1-based line number in the source text, when known.
    public var line: Int?
    /// Human-readable explanation (English; the app may localise by pattern).
    public var message: String
    /// The offending piece of input, shortened to at most 120 characters.
    public var excerpt: String?

    public init(severity: Severity, line: Int? = nil, message: String, excerpt: String? = nil) {
        self.severity = severity
        self.line = line
        self.message = message
        self.excerpt = excerpt.map { $0.count > 120 ? String($0.prefix(117)) + "…" : $0 }
    }

    static func info(_ message: String, line: Int? = nil, excerpt: String? = nil) -> InterchangeIssue {
        InterchangeIssue(severity: .info, line: line, message: message, excerpt: excerpt)
    }

    static func warning(_ message: String, line: Int? = nil, excerpt: String? = nil) -> InterchangeIssue {
        InterchangeIssue(severity: .warning, line: line, message: message, excerpt: excerpt)
    }

    static func error(_ message: String, line: Int? = nil, excerpt: String? = nil) -> InterchangeIssue {
        InterchangeIssue(severity: .error, line: line, message: message, excerpt: excerpt)
    }

    /// "Line 12: Unknown record 'XY' — "XY 123"".
    public var description: String {
        var s = line.map { "Line \($0): " } ?? ""
        s += message
        if let e = excerpt, !e.isEmpty { s += " — \"\(e)\"" }
        return s
    }
}

/// What an importer asks the app's database when it meets a named point,
/// so that "EBAW" in a GPX route becomes the Antwerp airport rather than a
/// bare coordinate.
public struct InterchangeLookup: Hashable, Sendable {
    /// Identifier or name as written in the file, upper-cased and trimmed (e.g. "EBAW", "HUL").
    public var identifier: String
    /// Position given by the file for this point, when the format carries one (GPX, KML, FPL, GeoJSON).
    public var coordinate: Coordinate?
    /// Position of the previous route point, a hint to disambiguate duplicate idents (route strings).
    public var previousCoordinate: Coordinate?
    /// Type hint from the file, e.g. "AIRPORT", "VOR", "NDB" (Garmin FPL) or "airport" (GPX `<type>`).
    public var typeHint: String?

    public init(identifier: String, coordinate: Coordinate? = nil, previousCoordinate: Coordinate? = nil,
                typeHint: String? = nil) {
        self.identifier = identifier
        self.coordinate = coordinate
        self.previousCoordinate = previousCoordinate
        self.typeHint = typeHint
    }
}

/// Resolves a named point against the aviation database. Return `nil` to keep
/// the file's own point. When the lookup carries a coordinate, implementations
/// should only return a database object close to it (a few NM), so that a user
/// waypoint that happens to be called "HUL" is not moved to the Hasselt VOR.
public typealias InterchangeResolver = (InterchangeLookup) -> RouteWaypoint?

/// Everything an import produced, in one value the app can show and merge.
public struct InterchangeImportResult: Hashable, Sendable {
    /// The format that was read; nil when the content was not recognised.
    public var fileType: InterchangeFileType?
    /// Document title when the file has one (GPX metadata, KML Document name, FPL route name).
    public var documentName: String?
    public var waypoints: [UserWaypoint]
    public var routes: [Route]
    public var tracks: [RecordedTrack]
    public var airspaces: [Airspace]
    /// Aeronautical data (openAIP downloads).
    public var database: AviationDatabase?
    public var issues: [InterchangeIssue]

    public init(fileType: InterchangeFileType?, documentName: String? = nil, waypoints: [UserWaypoint] = [],
                routes: [Route] = [], tracks: [RecordedTrack] = [], airspaces: [Airspace] = [],
                database: AviationDatabase? = nil, issues: [InterchangeIssue] = []) {
        self.fileType = fileType
        self.documentName = documentName
        self.waypoints = waypoints
        self.routes = routes
        self.tracks = tracks
        self.airspaces = airspaces
        self.database = database
        self.issues = issues
    }

    /// True when nothing usable was imported.
    public var isEmpty: Bool {
        waypoints.isEmpty && routes.isEmpty && tracks.isEmpty && airspaces.isEmpty && (database.map(Self.isEmptyDatabase) ?? true)
    }

    /// True when at least one record was skipped.
    public var hasErrors: Bool { issues.contains { $0.severity == .error } }

    /// The most serious issue severity, nil when the import was clean.
    public var worstSeverity: InterchangeIssue.Severity? { issues.map(\.severity).max() }

    /// "2 routes · 14 waypoints · 1 track" — empty string when nothing was imported.
    public var summary: String {
        var parts: [String] = []
        func add(_ n: Int, _ singular: String, _ plural: String) {
            if n > 0 { parts.append("\(n) \(n == 1 ? singular : plural)") }
        }
        add(routes.count, "route", "routes")
        add(waypoints.count, "waypoint", "waypoints")
        add(tracks.count, "track", "tracks")
        add(airspaces.count, "airspace", "airspaces")
        if let db = database {
            add(db.airports.count, "aerodrome", "aerodromes")
            add(db.navaids.count, "navaid", "navaids")
            add(db.airspaces.count, "airspace", "airspaces")
            add(db.reportingPoints.count, "reporting point", "reporting points")
            add(db.obstacles.count, "obstacle", "obstacles")
        }
        return parts.joined(separator: " · ")
    }

    private static func isEmptyDatabase(_ db: AviationDatabase) -> Bool {
        db.airports.isEmpty && db.navaids.isEmpty && db.airspaces.isEmpty && db.reportingPoints.isEmpty && db.obstacles.isEmpty
    }
}
