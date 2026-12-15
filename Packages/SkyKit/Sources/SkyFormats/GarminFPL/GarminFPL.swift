import Foundation
import SkyCore

/// Waypoint types of a Garmin `.fpl` flight plan (`<type>` / `<waypoint-type>`).
public enum GarminFPLWaypointType: String, Codable, CaseIterable, Sendable {
    case airport = "AIRPORT"
    case vor = "VOR"
    case ndb = "NDB"
    /// Named intersection / published fix.
    case intersection = "INT"
    case userWaypoint = "USER WAYPOINT"

    /// Lenient parse ("user waypoint", "USER", "INT-VRP" → intersection).
    public init?(fplText: String) {
        let t = fplText.trimmingCharacters(in: .whitespaces).uppercased()
        if let v = GarminFPLWaypointType(rawValue: t) { self = v; return }
        switch t {
        case "USER", "USERWAYPOINT", "USER-WAYPOINT", "USER_WAYPOINT": self = .userWaypoint
        case "INT-VRP", "VRP", "FIX", "INTERSECTION": self = .intersection
        case "APT": self = .airport
        default: return nil
        }
    }

    /// The `RouteWaypoint.Kind` an imported point of this type gets.
    public var routeWaypointKind: RouteWaypoint.Kind {
        switch self {
        case .airport: return .airport
        case .vor, .ndb: return .navaid
        case .intersection: return .reportingPoint
        case .userWaypoint: return .userWaypoint
        }
    }
}

enum GarminFPLNamespace {
    static let flightPlanV1 = "http://www8.garmin.com/xmlschemas/FlightPlan/v1"
}

/// Reads Garmin flight-plan XML (`.fpl`, namespace `http://www8.garmin.com/xmlschemas/FlightPlan/v1`),
/// as used by Garmin Pilot, G1000/GTN (via SD card / Flight Stream) and many EFBs.
///
/// The `<route>` becomes a `Route`; waypoint-table entries that the route does not use are returned as
/// `UserWaypoint`s so nothing is lost.
public struct GarminFPLParser: Sendable {
    public var importDate: Date

    public init(importDate: Date = Date()) { self.importDate = importDate }

    public func parse(_ text: String, resolver: InterchangeResolver? = nil) -> InterchangeImportResult {
        parse(data: Data(text.utf8), resolver: resolver)
    }

    public func parse(data: Data, resolver: InterchangeResolver? = nil) -> InterchangeImportResult {
        var result = InterchangeImportResult(fileType: .garminFPL)
        let doc = FormatXMLReader.parse(data)
        if let message = doc.errorMessage {
            result.issues.append(.error(message + " — data after this point is lost", line: doc.errorLine))
        }
        guard let root = doc.root else {
            if doc.errorMessage == nil { result.issues.append(.error("Empty file")) }
            return result
        }
        guard root.key == "flight-plan" else {
            result.issues.append(.error("Not a Garmin flight plan (root element <\(root.name)>)", line: root.line))
            return result
        }

        // Waypoint table.
        struct Entry {
            var identifier: String
            var type: GarminFPLWaypointType
            var country: String
            var coordinate: Coordinate
            var comment: String?
            var line: Int
            var used = false
        }
        var entries: [Entry] = []
        for (i, w) in (root.child("waypoint-table")?.children("waypoint") ?? []).enumerated() {
            guard let ident = w.childText("identifier") else {
                result.issues.append(.error("Waypoint \(i + 1) of the table has no identifier — skipped", line: w.line))
                continue
            }
            guard let lat = FormatText.double(w.childText("lat")), let lon = FormatText.double(w.childText("lon")),
                  Coordinate(latitude: lat, longitude: lon).isValid else {
                result.issues.append(.error("Waypoint '\(ident)' has no valid lat/lon — skipped", line: w.line))
                continue
            }
            var type = GarminFPLWaypointType.userWaypoint
            if let t = w.childText("type") {
                if let parsed = GarminFPLWaypointType(fplText: t) { type = parsed } else {
                    result.issues.append(.warning("Waypoint '\(ident)': unknown type '\(t)' — user waypoint assumed", line: w.line))
                }
            }
            entries.append(Entry(identifier: ident, type: type, country: w.childText("country-code") ?? "",
                                 coordinate: Coordinate(latitude: lat, longitude: lon), comment: w.childText("comment"),
                                 line: w.line))
        }

        func findEntry(ident: String, type: GarminFPLWaypointType?, country: String?) -> Int? {
            let up = ident.uppercased()
            if let t = type, let c = country,
               let i = entries.firstIndex(where: { $0.identifier.uppercased() == up && $0.type == t && $0.country.uppercased() == c.uppercased() }) {
                return i
            }
            if let t = type, let i = entries.firstIndex(where: { $0.identifier.uppercased() == up && $0.type == t }) { return i }
            return entries.firstIndex { $0.identifier.uppercased() == up }
        }

        // Route.
        if let routeElement = root.child("route") {
            var waypoints: [RouteWaypoint] = []
            for (i, rp) in routeElement.children("route-point").enumerated() {
                guard let ident = rp.childText("waypoint-identifier") else {
                    result.issues.append(.error("Route point \(i + 1) has no identifier — skipped", line: rp.line))
                    continue
                }
                let type = rp.childText("waypoint-type").flatMap(GarminFPLWaypointType.init(fplText:))
                guard let index = findEntry(ident: ident, type: type, country: rp.childText("waypoint-country-code")) else {
                    result.issues.append(.error("Route point '\(ident)' is not in the waypoint table — skipped", line: rp.line))
                    continue
                }
                entries[index].used = true
                let e = entries[index]
                if let resolver, e.type != .userWaypoint,
                   let resolved = resolver(InterchangeLookup(identifier: e.identifier.uppercased(), coordinate: e.coordinate,
                                                             previousCoordinate: waypoints.last?.coordinate,
                                                             typeHint: e.type.rawValue)) {
                    waypoints.append(resolved)
                    continue
                }
                switch e.type {
                case .userWaypoint:
                    waypoints.append(RouteWaypoint(name: e.comment.map(Self.titleCase) ?? e.identifier, kind: .userWaypoint,
                                                   coordinate: e.coordinate,
                                                   notes: e.comment == nil ? nil : "Garmin identifier \(e.identifier)"))
                default:
                    waypoints.append(RouteWaypoint(name: e.comment.map(Self.titleCase) ?? e.identifier, identifier: e.identifier,
                                                   kind: e.type.routeWaypointKind, coordinate: e.coordinate))
                }
            }
            let name = routeElement.childText("route-name") ?? ""
            result.documentName = name.isEmpty ? nil : name
            if waypoints.isEmpty {
                result.issues.append(.error("The flight plan route has no usable points", line: routeElement.line))
            } else {
                result.routes.append(Route(name: name, waypoints: waypoints, notes: routeElement.childText("route-description")))
            }
        } else {
            result.issues.append(.warning("The flight plan has no <route> — only its waypoints were imported"))
        }

        for e in entries where !e.used {
            result.waypoints.append(UserWaypoint(name: e.comment.map(Self.titleCase) ?? e.identifier, coordinate: e.coordinate,
                                                 notes: "Garmin \(e.type.rawValue.lowercased()) \(e.identifier)",
                                                 createdAt: importDate))
        }
        if result.isEmpty && !result.hasErrors {
            result.issues.append(.warning("The flight plan is empty"))
        }
        return result
    }

    /// "ANTWERP DEURNE" → "Antwerp Deurne" (Garmin comments are upper case).
    static func titleCase(_ s: String) -> String {
        s.lowercased().split(separator: " ", omittingEmptySubsequences: true)
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

/// Writes a `Route` as a Garmin `.fpl` flight plan.
///
/// Identifiers follow Garmin's limits: upper-case A–Z/0–9, at most 6 characters for user
/// waypoints (made unique with a numeric suffix), comments upper-case and at most 25 characters
/// (limits as commonly documented — unverified against every Garmin unit).
public struct GarminFPLWriter: Sendable {
    /// How one route point is written.
    public struct WaypointInfo: Hashable, Sendable {
        /// Identifier; nil lets the writer derive one from the waypoint.
        public var identifier: String?
        public var type: GarminFPLWaypointType
        /// ICAO region prefix, e.g. "EB" for Belgium. Empty for user waypoints.
        public var countryCode: String

        public init(identifier: String? = nil, type: GarminFPLWaypointType, countryCode: String = "") {
            self.identifier = identifier
            self.type = type
            self.countryCode = countryCode
        }
    }

    /// `<created>` timestamp; nil omits it.
    public var createdDate: Date?
    /// `<flight-plan-index>` (Garmin units store several numbered plans).
    public var flightPlanIndex: Int

    public init(createdDate: Date? = Date(), flightPlanIndex: Int = 1) {
        self.createdDate = createdDate
        self.flightPlanIndex = flightPlanIndex
    }

    /// FPL XML for `route`. `describe` may override type / identifier / country code per waypoint
    /// (e.g. to mark a navaid as NDB or give its ICAO region); return nil to use `defaultInfo(for:)`.
    public func write(_ route: Route, describe: ((RouteWaypoint) -> WaypointInfo?)? = nil) -> String {
        struct TableEntry { var identifier: String; var info: WaypointInfo; var coordinate: Coordinate; var comment: String }
        var table: [TableEntry] = []
        var routePoints: [(String, WaypointInfo)] = []
        var usedUserIdents: [String: Coordinate] = [:]
        var anonymousCount = 0

        for wp in route.waypoints {
            var info = describe?(wp) ?? Self.defaultInfo(for: wp)
            let maxLength = info.type == .userWaypoint ? 6 : (info.type == .airport ? 4 : 5)
            var ident: String
            if info.identifier == nil, wp.kind == .coordinate, info.type == .userWaypoint {
                // Anonymous map points: WPT01, WPT02… (the comment keeps the position text).
                anonymousCount += 1
                ident = "WPT" + FormatText.pad(anonymousCount, 2)
            } else {
                ident = Self.sanitizedIdentifier(info.identifier ?? wp.identifier ?? wp.name, maxLength: maxLength)
            }
            if info.type == .airport, ident.count != 4 {
                info = WaypointInfo(type: .userWaypoint)
                ident = Self.sanitizedIdentifier(wp.identifier ?? wp.name, maxLength: 6)
            }
            if info.type == .userWaypoint {
                info.countryCode = ""
                if ident.isEmpty { ident = "WPT" }
                // Unique identifier per distinct position.
                if let existing = usedUserIdents[ident], !FormatText.near(existing, wp.coordinate, toleranceNM: 0.01) {
                    var n = 1
                    var candidate = ident
                    repeat {
                        let suffix = String(n)
                        candidate = String(ident.prefix(6 - suffix.count)) + suffix
                        n += 1
                    } while usedUserIdents[candidate].map({ !FormatText.near($0, wp.coordinate, toleranceNM: 0.01) }) ?? false
                    ident = candidate
                }
                usedUserIdents[ident] = wp.coordinate
            }
            info.identifier = ident
            if !table.contains(where: { $0.identifier == ident && $0.info.type == info.type && $0.info.countryCode == info.countryCode }) {
                table.append(TableEntry(identifier: ident, info: info, coordinate: wp.coordinate,
                                        comment: Self.sanitizedComment(wp.name)))
            }
            routePoints.append((ident, info))
        }

        var x = FormatXMLWriter(declaration: false)
        var out = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
        x.open("flight-plan", [("xmlns", GarminFPLNamespace.flightPlanV1)])
        if let d = createdDate { x.leaf("created", FormatText.isoString(d)) }
        x.open("waypoint-table")
        for e in table {
            x.open("waypoint")
            x.leaf("identifier", e.identifier)
            x.leaf("type", e.info.type.rawValue)
            x.leaf("country-code", e.info.countryCode)
            x.leaf("lat", FormatText.number(e.coordinate.latitude, maxDecimals: 6))
            x.leaf("lon", FormatText.number(e.coordinate.longitude, maxDecimals: 6))
            x.leaf("comment", e.comment)
            x.close()
        }
        x.close()
        x.open("route")
        x.leaf("route-name", Self.sanitizedComment(route.title))
        x.leaf("flight-plan-index", String(flightPlanIndex))
        for (ident, info) in routePoints {
            x.open("route-point")
            x.leaf("waypoint-identifier", ident)
            x.leaf("waypoint-type", info.type.rawValue)
            x.leaf("waypoint-country-code", info.countryCode)
            x.close()
        }
        x.closeAll()
        out += x.output
        return out
    }

    /// UTF-8 bytes of `write(…)`.
    public func data(_ route: Route, describe: ((RouteWaypoint) -> WaypointInfo?)? = nil) -> Data {
        Data(write(route, describe: describe).utf8)
    }

    /// Default mapping: airports with a 4-letter ICAO code → AIRPORT (region = first two letters);
    /// navaids → VOR, or NDB when the name says so (region unknown → empty); everything else → USER WAYPOINT.
    public static func defaultInfo(for wp: RouteWaypoint) -> WaypointInfo {
        switch wp.kind {
        case .airport:
            if let icao = wp.identifier?.uppercased(), icao.count == 4, icao.allSatisfy({ $0.isLetter && $0.isASCII }) {
                return WaypointInfo(identifier: icao, type: .airport, countryCode: String(icao.prefix(2)))
            }
            return WaypointInfo(type: .userWaypoint)
        case .navaid:
            guard let ident = wp.identifier, !ident.isEmpty else { return WaypointInfo(type: .userWaypoint) }
            let isNDB = wp.name.uppercased().contains("NDB") || (wp.notes?.uppercased().contains("NDB") ?? false)
            return WaypointInfo(identifier: ident, type: isNDB ? .ndb : .vor, countryCode: "")
        case .reportingPoint, .userWaypoint, .coordinate:
            return WaypointInfo(type: .userWaypoint)
        }
    }

    /// Upper-case A–Z/0–9, accents folded, truncated to `maxLength`.
    public static func sanitizedIdentifier(_ text: String, maxLength: Int = 6) -> String {
        String(FormatText.alphanumericUppercase(text).prefix(max(1, maxLength)))
    }

    /// Upper-case A–Z/0–9/space, at most 25 characters.
    public static func sanitizedComment(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX")).uppercased()
        var out = ""
        for scalar in folded.unicodeScalars {
            if ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar) {
                out.unicodeScalars.append(scalar)
            } else if !out.isEmpty, out.last != " " {
                out.append(" ")
            }
        }
        return String(out.trimmingCharacters(in: .whitespaces).prefix(25)).trimmingCharacters(in: .whitespaces)
    }

    /// ICAO location-indicator prefix for an ISO country code (BE → EB, LU → EL, NL → EH, FR → LF, DE → ED, GB → EG).
    /// Covers Belgium's neighbours and nearby countries only; nil when unknown.
    public static func icaoRegionPrefix(forCountry iso: String) -> String? {
        let map: [String: String] = [
            "BE": "EB", "LU": "EL", "NL": "EH", "FR": "LF", "DE": "ED", "GB": "EG", "UK": "EG", "IE": "EI",
            "CH": "LS", "AT": "LO", "DK": "EK", "IT": "LI", "ES": "LE", "PT": "LP", "CZ": "LK", "PL": "EP",
        ]
        return map[iso.uppercased()]
    }
}
