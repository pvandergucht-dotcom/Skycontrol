import Foundation
import SkyCore

/// One decoded page of an openAIP collection.
public struct OpenAIPPage: Hashable, Sendable {
    public var resource: OpenAIPResource
    /// 1-based page number.
    public var page: Int
    public var limit: Int
    public var totalCount: Int
    public var totalPages: Int
    /// Number of raw items in the page (decoded or not).
    public var itemCount: Int
    public var airports: [Airport]
    public var airspaces: [Airspace]
    public var navaids: [Navaid]
    public var reportingPoints: [ReportingPoint]
    public var obstacles: [Obstacle]
    /// Items that could not be mapped, and assumptions made.
    public var issues: [InterchangeIssue]
    /// `ReportingPoint.id` → openAIP `_id`s of the aerodromes it belongs to (resolved by `database(from:)`).
    public var reportingPointAirportIDs: [String: [String]]
    /// openAIP airport `_id` → ICAO code, for resolving reporting points of other pages.
    public var airportICAOByOpenAIPID: [String: String]

    public init(resource: OpenAIPResource, page: Int = 1, limit: Int = 0, totalCount: Int = 0, totalPages: Int = 1,
                itemCount: Int = 0, airports: [Airport] = [], airspaces: [Airspace] = [], navaids: [Navaid] = [],
                reportingPoints: [ReportingPoint] = [], obstacles: [Obstacle] = [], issues: [InterchangeIssue] = [],
                reportingPointAirportIDs: [String: [String]] = [:], airportICAOByOpenAIPID: [String: String] = [:]) {
        self.resource = resource
        self.page = page
        self.limit = limit
        self.totalCount = totalCount
        self.totalPages = totalPages
        self.itemCount = itemCount
        self.airports = airports
        self.airspaces = airspaces
        self.navaids = navaids
        self.reportingPoints = reportingPoints
        self.obstacles = obstacles
        self.issues = issues
        self.reportingPointAirportIDs = reportingPointAirportIDs
        self.airportICAOByOpenAIPID = airportICAOByOpenAIPID
    }

    /// The next page to request, nil when this was the last one.
    public var nextPage: Int? { page < totalPages ? page + 1 : nil }

    /// Number of successfully decoded objects.
    public var decodedCount: Int {
        airports.count + airspaces.count + navaids.count + reportingPoints.count + obstacles.count
    }
}

/// Why an openAIP response could not be decoded at all.
public enum OpenAIPDecodingError: Error, Hashable, Sendable, CustomStringConvertible {
    /// The body is not JSON.
    case invalidJSON
    /// The API returned an error object (e.g. 401 with a missing / wrong API key).
    case apiError(statusCode: Int?, message: String)
    /// JSON without an `items` array.
    case unexpectedShape(String)

    public var description: String {
        switch self {
        case .invalidJSON: return "The openAIP response is not valid JSON"
        case .apiError(let code, let message): return "openAIP error\(code.map { " \($0)" } ?? ""): \(message)"
        case .unexpectedShape(let s): return "Unexpected openAIP response: \(s)"
        }
    }
}

/// Decodes openAIP core API v1 JSON into SkyCore models.
///
/// Field names and numeric enum codes follow the openAIP schema as best known when this was written
/// and are **unverified** — every field is optional, unknown codes map to `.other`/`.unknown`, and
/// anything surprising is reported in `OpenAIPPage.issues` rather than guessed silently. Check the
/// mappings against https://docs.openaip.net when openAIP publishes schema changes.
public struct OpenAIPDecoder: Sendable {
    /// Stored in every object's `source`.
    public var source: String

    public init(source: String = "openAIP") { self.source = source }

    // MARK: - Pages

    /// Decodes one page of `resource`. Throws only when the response is unusable as a whole;
    /// individual bad items are skipped and reported in `issues`.
    public func decodePage(_ data: Data, resource: OpenAIPResource) throws(OpenAIPDecodingError) -> OpenAIPPage {
        let json: FormatJSON
        do { json = try FormatJSON.parse(data) } catch { throw .invalidJSON }

        let items: [FormatJSON]
        var page = OpenAIPPage(resource: resource)
        if let array = json.array {
            items = array
            page.limit = array.count
            page.totalCount = array.count
        } else if let list = json["items"]?.array {
            items = list
            page.page = max(1, json["page"]?.int ?? 1)
            page.limit = json["limit"]?.int ?? list.count
            page.totalCount = json["totalCount"]?.int ?? list.count
            page.totalPages = max(page.page, json["totalPages"]?.int ?? 1)
        } else if json.object != nil, json["message"] != nil || json["statusCode"] != nil || json["error"] != nil {
            let message = json["message"]?.text ?? json["error"]?.text ?? "unknown error"
            throw .apiError(statusCode: json["statusCode"]?.int, message: message)
        } else {
            throw .unexpectedShape("no \"items\" array")
        }
        page.itemCount = items.count

        for (index, item) in items.enumerated() {
            guard item.object != nil else {
                page.issues.append(.error("Item \(index + 1) of page \(page.page) is not an object — skipped"))
                continue
            }
            switch resource {
            case .airports:
                if let a = airport(item, index: index, page: &page) { page.airports.append(a) }
            case .airspaces:
                if let a = airspace(item, index: index, page: &page) { page.airspaces.append(a) }
            case .navaids:
                if let n = navaid(item, index: index, page: &page) { page.navaids.append(n) }
            case .reportingPoints:
                if let r = reportingPoint(item, index: index, page: &page) { page.reportingPoints.append(r) }
            case .obstacles:
                if let o = obstacle(item, index: index, page: &page) { page.obstacles.append(o) }
            }
        }
        return page
    }

    /// Merges decoded pages (any resources, any order) into one database. Later pages win on id clashes;
    /// reporting points are linked to their aerodrome's ICAO code.
    public func database(from pages: [OpenAIPPage], generatedAt: Date? = nil, airacCycle: String? = nil) -> AviationDatabase {
        var airports: [String: Airport] = [:], airportOrder: [String] = []
        var airspaces: [String: Airspace] = [:], airspaceOrder: [String] = []
        var navaids: [String: Navaid] = [:], navaidOrder: [String] = []
        var points: [String: ReportingPoint] = [:], pointOrder: [String] = []
        var obstacles: [String: Obstacle] = [:], obstacleOrder: [String] = []
        var icaoByOpenAIPID: [String: String] = [:]
        var pointAirports: [String: [String]] = [:]

        func put<T>(_ item: T, id: String, into dict: inout [String: T], order: inout [String]) {
            if dict[id] == nil { order.append(id) }
            dict[id] = item
        }
        for p in pages {
            for a in p.airports { put(a, id: a.id, into: &airports, order: &airportOrder) }
            for a in p.airspaces { put(a, id: a.id, into: &airspaces, order: &airspaceOrder) }
            for n in p.navaids { put(n, id: n.id, into: &navaids, order: &navaidOrder) }
            for r in p.reportingPoints { put(r, id: r.id, into: &points, order: &pointOrder) }
            for o in p.obstacles { put(o, id: o.id, into: &obstacles, order: &obstacleOrder) }
            icaoByOpenAIPID.merge(p.airportICAOByOpenAIPID) { _, new in new }
            pointAirports.merge(p.reportingPointAirportIDs) { _, new in new }
        }
        for (pointID, airportIDs) in pointAirports {
            guard var rp = points[pointID], rp.airportICAO == nil else { continue }
            rp.airportICAO = airportIDs.lazy.compactMap { icaoByOpenAIPID[$0] }.first
            points[pointID] = rp
        }
        let db = AviationDatabase(airports: airportOrder.compactMap { airports[$0] },
                                  navaids: navaidOrder.compactMap { navaids[$0] },
                                  airspaces: airspaceOrder.compactMap { airspaces[$0] },
                                  reportingPoints: pointOrder.compactMap { points[$0] },
                                  obstacles: obstacleOrder.compactMap { obstacles[$0] },
                                  airacCycle: airacCycle,
                                  provenance: nil, generatedAt: generatedAt)
        var counts: [String] = []
        if !db.airports.isEmpty { counts.append("\(db.airports.count) aerodromes") }
        if !db.airspaces.isEmpty { counts.append("\(db.airspaces.count) airspaces") }
        if !db.navaids.isEmpty { counts.append("\(db.navaids.count) navaids") }
        if !db.reportingPoints.isEmpty { counts.append("\(db.reportingPoints.count) reporting points") }
        if !db.obstacles.isEmpty { counts.append("\(db.obstacles.count) obstacles") }
        var result = db
        result.provenance = "\(source) (openaip.net)" + (counts.isEmpty ? "" : ": " + counts.joined(separator: ", "))
        return result
    }

    // MARK: - Common fields

    static func openAIPID(_ item: FormatJSON) -> String? { item.first("_id", "id")?.text }

    static func pointCoordinate(_ item: FormatJSON) -> Coordinate? {
        guard let g = item["geometry"], let coords = g["coordinates"], let pos = GeoJSONParser.position(coords) else { return nil }
        return pos.0
    }

    /// `{value, unit, referenceDatum}` (unit 0 = m, 1 = ft, 6 = FL) → feet; nil when missing.
    static func feet(_ v: FormatJSON?) -> Double? {
        guard let v else { return nil }
        if let d = v.double, v.object == nil { return d } // bare number: feet
        guard let value = v["value"]?.double else { return nil }
        switch unitCode(v["unit"]) {
        case 0: return UnitConversion.metersToFeet(value)
        case 6: return value * 100
        default: return value
        }
    }

    /// Unit codes; also accepts strings "m", "ft", "FL".
    static func unitCode(_ v: FormatJSON?) -> Int? {
        guard let v else { return nil }
        if case .number = v { return v.int }
        switch v.text?.uppercased() {
        case "M", "METER", "METERS", "METRE", "METRES": return 0
        case "FT", "FEET", "F": return 1
        case "FL": return 6
        default: return v.int
        }
    }

    /// Distance value `{value, unit}` → metres (unit 0 = m, 1 = ft).
    static func metres(_ v: FormatJSON?) -> Double? {
        guard let v else { return nil }
        if let d = v.double, v.object == nil { return d }
        guard let value = v["value"]?.double else { return nil }
        return unitCode(v["unit"]) == 1 ? UnitConversion.feetToMeters(value) : value
    }

    /// openAIP vertical limit `{value, unit (0 m, 1 ft, 6 FL), referenceDatum (0 GND, 1 MSL, 2 STD)}`.
    /// Limits of FL 999 and above (or ≥ 99 999 ft) are read as unlimited.
    static func verticalLimit(_ v: FormatJSON) -> VerticalLimit? {
        guard let value = v["value"]?.double, value.isFinite else { return nil }
        let unit = unitCode(v["unit"]) ?? 1
        var datum: Int?
        if let d = v["referenceDatum"] {
            if case .number = d { datum = d.int } else {
                switch d.text?.uppercased() {
                case "GND", "SFC", "AGL": datum = 0
                case "MSL", "AMSL": datum = 1
                case "STD": datum = 2
                default: datum = d.int
                }
            }
        }
        let feet = unit == 0 ? UnitConversion.metersToFeet(value) : value
        if unit == 6 || datum == 2 {
            let fl = unit == 6 ? value : feet / 100
            return fl >= 999 ? .unlimited : .flightLevel(fl)
        }
        if feet >= 99_999 { return .unlimited }
        switch datum {
        case 0: return feet <= 0 ? .ground : .feetAGL(feet)
        default: return .feetMSL(feet)
        }
    }

    // MARK: - Enum code tables (best known, unverified)

    /// openAIP `icaoClass`: 0 = A … 6 = G, 8 = unclassified (others → unclassified).
    static func airspaceClass(code: Int) -> AirspaceClass {
        switch code {
        case 0: return .a
        case 1: return .b
        case 2: return .c
        case 3: return .d
        case 4: return .e
        case 5: return .f
        case 6: return .g
        default: return .unclassified
        }
    }

    /// openAIP airspace `type` code → SkyCore type (list in the openAIP docs; unverified).
    static func airspaceType(code: Int, name: String) -> AirspaceType {
        switch code {
        case 1: return .restricted
        case 2: return .danger
        case 3: return .prohibited
        case 4: return AirspaceCodes.inferType(fromAirspaceName: name) == .militaryCTR ? .militaryCTR : .ctr
        case 5: return .tmz
        case 6: return .rmz
        case 7: return .tma
        case 8: return .tra
        case 9: return .tsa
        case 10: return .fir
        case 11: return .uir
        case 13: return .atz
        case 14: return .matz
        case 15: return .airway
        case 16: return .lowFlyingArea       // MTR (military training route)
        case 21: return .glidingSector
        case 26: return .cta
        case 28: return .parachuting         // aerial sporting / recreational
        case 0, 12, 17, 18, 19, 20, 22, 23, 24, 25, 27, 29: return .other
        default: return .other
        }
    }

    /// Readable name of an openAIP airspace type code kept in remarks for `.other` types.
    static func airspaceTypeName(code: Int) -> String? {
        let names: [Int: String] = [
            12: "ADIZ", 17: "Alert area", 18: "Warning area", 19: "Protected area", 20: "Helicopter traffic zone (HTZ)",
            22: "Transponder recommended zone (TRP)", 23: "Traffic information zone (TIZ)",
            24: "Traffic information area (TIA)", 25: "Military training area (MTA)", 27: "ACC sector",
            29: "Low altitude overflight restriction",
        ]
        return names[code]
    }

    /// openAIP airport `type` code (unverified table).
    static func airportType(code: Int?) -> AirportType? {
        switch code {
        case 0: return .regional            // airport (civil/military)
        case 1: return .glider
        case 2: return .airfield            // airfield civil
        case 3: return .international
        case 4: return .heliport            // military heliport
        case 5: return .military
        case 6: return .ulm
        case 7: return .heliport            // civil heliport
        case 8: return .closed
        case 9: return .regional            // airport/airfield IFR
        case 10: return .water
        case 11, 12: return .privateStrip   // landing strip, agricultural strip
        case 13: return .airfield           // altiport
        default: return nil
        }
    }

    /// openAIP navaid `type` code (unverified table).
    static func navaidType(code: Int?) -> NavaidType? {
        switch code {
        case 0: return .dme
        case 1: return .tacan
        case 2: return .ndb
        case 3: return .vor
        case 4: return .vorDME
        case 5: return .vortac
        case 6: return .dvor
        case 7: return .dvorDME
        case 8: return .vortac             // DVORTAC — closest SkyCore type
        default: return nil
        }
    }

    /// openAIP frequency `type` code (unverified table).
    static func frequencyType(code: Int?) -> FrequencyType {
        switch code {
        case 0, 2: return .approach
        case 1: return .apron
        case 3: return .center
        case 4, 11: return .multicom
        case 5: return .delivery
        case 6: return .departure
        case 7, 10: return .information
        case 8: return .gliding
        case 9: return .ground
        case 12: return .unicom
        case 13: return .radar
        case 14: return .tower
        case 15: return .atis
        case 16: return .radio
        case 21: return .volmet
        case 22: return .afis
        default: return .other
        }
    }

    /// openAIP runway `surface.mainComposite` code (unverified table).
    static func runwaySurface(code: Int?) -> RunwaySurface {
        switch code {
        case 0, 5, 7: return .asphalt   // asphalt, bitumen, tarmac/macadam
        case 1: return .concrete
        case 2: return .grass
        case 3: return .sand
        case 4: return .water
        case 12: return .gravel
        case 10, 11, 13: return .dirt   // clay, laterite, earth
        default: return .unknown
        }
    }

    /// openAIP `services.fuelTypes` code (unverified table).
    static func fuel(code: Int?) -> FuelAvailability? {
        switch code {
        case 0: return .mogas     // "Super Plus"
        case 1: return .avgas100LL
        case 3: return .jetA1
        case 6: return .ul91
        default: return nil
        }
    }

    /// Obstacle type from its name (openAIP's numeric obstacle type codes are not mapped — unverified).
    static func obstacleType(name: String?) -> ObstacleType {
        guard let n = name?.uppercased() else { return .other }
        let rules: [([String], ObstacleType)] = [
            (["WIND", "TURBINE", "EOLIEN", "ÉOLIEN", "WINDMOLEN", "WKA"], .windTurbine),
            (["CHIMNEY", "SCHOORSTEEN", "CHEMINEE", "CHEMINÉE", "STACK"], .chimney),
            (["CRANE", "KRAAN", "GRUE"], .crane),
            (["ANTENNA", "ANTENNE"], .antenna),
            (["MAST", "PYLON", "PYLONE"], .mast),
            (["POWER LINE", "POWERLINE", "HOOGSPANNING", "LIGNE HT", "CABLE"], .powerline),
            (["TOWER", "TOREN", "TOUR", "CHURCH", "KERK", "EGLISE", "ÉGLISE"], .tower),
            (["BUILDING", "GEBOUW", "BATIMENT", "BÂTIMENT"], .building),
        ]
        for (words, type) in rules where words.contains(where: n.contains) { return type }
        return .other
    }

    // MARK: - Items

    private func itemLabel(_ item: FormatJSON, index: Int, page: Int) -> String {
        let name = item["name"]?.text ?? item.first("icaoCode", "identifier")?.text ?? "?"
        return "item \(index + 1) of page \(page) ('\(name)')"
    }

    private func frequencies(_ list: FormatJSON?, fallbackType: FrequencyType) -> [Frequency] {
        var out: [(Frequency, Bool)] = []
        for f in list?.array ?? [] {
            guard var mhz = f["value"]?.double ?? f["frequency"]?.double else { continue }
            if Self.unitCode(f["unit"]) == 1 || mhz > 1000 { mhz /= 1000 } // kHz given
            let name = f["name"]?.text
            let byName = AirspaceCodes.frequencyType(fromStationName: name, fallback: .other)
            let byCode = f["type"].map { Self.frequencyType(code: $0.int) } ?? fallbackType
            let type = byName != .other ? byName : byCode
            let primary = f["primary"]?.bool ?? false
            out.append((Frequency(mhz: mhz, type: type, name: name, remarks: f["remarks"]?.text), primary))
        }
        return out.enumerated().sorted { a, b in
            a.element.1 != b.element.1 ? a.element.1 : a.offset < b.offset
        }.map(\.element.0)
    }

    private func airport(_ item: FormatJSON, index: Int, page: inout OpenAIPPage) -> Airport? {
        let label = itemLabel(item, index: index, page: page.page)
        guard let coordinate = Self.pointCoordinate(item) else {
            page.issues.append(.error("Aerodrome \(label) has no valid position — skipped"))
            return nil
        }
        let oaid = Self.openAIPID(item)
        let icao = item["icaoCode"]?.text?.uppercased()
        let name = item["name"]?.text ?? icao ?? "Unnamed aerodrome"
        guard let id = icao ?? oaid.map({ "openaip-\($0)" }) else {
            page.issues.append(.error("Aerodrome \(label) has neither ICAO code nor id — skipped"))
            return nil
        }
        if let oaid, let icao { page.airportICAOByOpenAIPID[oaid] = icao }
        let typeCode = item["type"]?.int
        var type = Self.airportType(code: typeCode) ?? .airfield
        if Self.airportType(code: typeCode) == nil {
            page.issues.append(.warning("Aerodrome \(label): unknown type code \(typeCode.map(String.init) ?? "–") — airfield assumed"))
        }
        if type == .airfield, item["private"]?.bool == true { type = .privateStrip }
        var elevationFt = Self.feet(item["elevation"])
        if elevationFt == nil {
            page.issues.append(.warning("Aerodrome \(label): no elevation — 0 ft assumed"))
            elevationFt = 0
        }
        let fuel = (item["services"]?["fuelTypes"]?.array ?? []).compactMap { Self.fuel(code: $0.int) }
        var uniqueFuel: [FuelAvailability] = []
        for f in fuel where !uniqueFuel.contains(f) { uniqueFuel.append(f) }
        return Airport(id: id, icao: icao, iata: item["iataCode"]?.text?.uppercased(), name: name,
                       country: item["country"]?.text?.uppercased() ?? "", type: type, coordinate: coordinate,
                       elevationFt: elevationFt ?? 0, runways: runways(item["runways"], label: label, page: &page),
                       frequencies: frequencies(item["frequencies"], fallbackType: .radio), fuel: uniqueFuel,
                       ppr: item["ppr"]?.bool ?? false, remarks: item.first("remarks", "remark")?.text, source: source)
    }

    /// One runway direction as openAIP lists it.
    private struct Direction {
        var designator: String
        var number: Int?
        var suffix: Character?
        var end: RunwayEnd
        var lengthM: Double?
        var widthM: Double?
        var surface: RunwaySurface
        var lighted: Bool
        var main: Bool
    }

    private func runways(_ list: FormatJSON?, label: String, page: inout OpenAIPPage) -> [Runway] {
        var directions: [Direction] = []
        for r in list?.array ?? [] {
            guard let designator = r["designator"]?.text?.uppercased() else {
                page.issues.append(.warning("Aerodrome \(label): runway without designator ignored"))
                continue
            }
            let dims = r["dimension"]
            let declared = r["declaredDistance"]
            let lighting = (r["lightingSystem"]?.array?.isEmpty == false) || (r["pilotCtrlLighting"]?.bool ?? false)
            var threshold: Coordinate?
            if let t = r["thresholdLocation"] {
                threshold = (t["geometry"]?["coordinates"] ?? t["coordinates"]).flatMap { GeoJSONParser.position($0)?.0 }
            }
            let parts = designator.split(separator: "/").map { String($0).trimmingCharacters(in: .whitespaces) }
            for (k, part) in parts.enumerated() {
                let digits = part.prefix { $0.isNumber }
                var heading = r["trueHeading"]?.double
                if k == 1, let h = heading { heading = Geodesy.normalize(h + 180) }
                let end = RunwayEnd(ident: part, trueHeading: heading, threshold: k == 0 ? threshold : nil,
                                    elevationFt: k == 0 ? Self.feet(r["thresholdLocation"]?["elevation"]) : nil,
                                    toraM: k == 0 ? Self.metres(declared?["tora"]) : nil,
                                    todaM: k == 0 ? Self.metres(declared?["toda"]) : nil,
                                    asdaM: k == 0 ? Self.metres(declared?["asda"]) : nil,
                                    ldaM: k == 0 ? Self.metres(declared?["lda"]) : nil)
                directions.append(Direction(designator: part, number: Int(digits),
                                            suffix: part.dropFirst(digits.count).first,
                                            end: end, lengthM: Self.metres(dims?["length"]), widthM: Self.metres(dims?["width"]),
                                            surface: Self.runwaySurface(code: r["surface"]?["mainComposite"]?.int),
                                            lighted: lighting, main: r["mainRunway"]?.bool ?? false))
            }
        }

        func reciprocal(_ a: Direction, _ b: Direction) -> Bool {
            guard let na = a.number, let nb = b.number, (1...36).contains(na) else { return false }
            let expected = (na + 17) % 36 + 1
            guard nb == expected else { return false }
            switch (a.suffix, b.suffix) {
            case (nil, nil), ("C", "C"), ("L", "R"), ("R", "L"): return true
            default: return false
            }
        }

        var remaining = directions
        var result: [(Runway, Bool)] = []
        while !remaining.isEmpty {
            let a = remaining.removeFirst()
            // Prefer a reciprocal with the same surface and length (parallel grass/paved strips share numbers).
            let candidates = remaining.indices.filter { reciprocal(a, remaining[$0]) }
            let j = candidates.first { remaining[$0].surface == a.surface && remaining[$0].lengthM == a.lengthM } ?? candidates.first
            if let j {
                let b = remaining.remove(at: j)
                let (first, second) = (a.number ?? 0) <= (b.number ?? 0) ? (a, b) : (b, a)
                result.append((Runway(designator: "\(first.designator)/\(second.designator)",
                                      lengthM: [a.lengthM, b.lengthM].compactMap { $0 }.max(),
                                      widthM: [a.widthM, b.widthM].compactMap { $0 }.max(),
                                      surface: a.surface != .unknown ? a.surface : b.surface,
                                      lighted: a.lighted || b.lighted, ends: [first.end, second.end]), a.main || b.main))
            } else {
                result.append((Runway(designator: a.designator, lengthM: a.lengthM, widthM: a.widthM, surface: a.surface,
                                      lighted: a.lighted, ends: [a.end]), a.main))
            }
        }
        return result.enumerated().sorted { x, y in
            x.element.1 != y.element.1 ? x.element.1 : x.offset < y.offset
        }.map(\.element.0)
    }

    private func airspace(_ item: FormatJSON, index: Int, page: inout OpenAIPPage) -> Airspace? {
        let label = itemLabel(item, index: index, page: page.page)
        let name = item["name"]?.text ?? "Unnamed airspace"
        guard let geometry = item["geometry"], let gType = geometry["type"]?.text else {
            page.issues.append(.error("Airspace \(label) has no geometry — skipped"))
            return nil
        }
        let polygonsJSON: [FormatJSON]
        switch gType {
        case "Polygon": polygonsJSON = [geometry["coordinates"] ?? .null]
        case "MultiPolygon": polygonsJSON = geometry["coordinates"]?.array ?? []
        default:
            page.issues.append(.error("Airspace \(label): unsupported geometry '\(gType)' — skipped"))
            return nil
        }
        var rings: [[Coordinate]] = []
        for p in polygonsJSON {
            guard let outer = p.array?.first?.array else { continue }
            let ring = closedRing(outer.compactMap { GeoJSONParser.position($0)?.0 })
            if distinctVertexCount(ring) >= 3 { rings.append(ring) }
        }
        guard !rings.isEmpty else {
            page.issues.append(.error("Airspace \(label) has no usable polygon — skipped"))
            return nil
        }
        let typeCode = item["type"]?.int ?? 0
        let type = Self.airspaceType(code: typeCode, name: name)
        let cls: AirspaceClass = item["icaoClass"]?.int.map(Self.airspaceClass(code:)) ?? .unclassified
        var lower = item["lowerLimit"].flatMap(Self.verticalLimit)
        var upper = item["upperLimit"].flatMap(Self.verticalLimit)
        if lower == nil { page.issues.append(.warning("Airspace \(label): no lower limit — GND assumed")); lower = .ground }
        if upper == nil { page.issues.append(.warning("Airspace \(label): no upper limit — UNL assumed")); upper = .unlimited }

        var activation = AirspaceCodes.defaultActivation(for: type)
        if item["byNotam"]?.bool == true { activation = AirspaceActivation(kind: .notam) }
        var remarks: [String] = []
        if type == .other, let typeName = Self.airspaceTypeName(code: typeCode) { remarks.append(typeName) }
        if item["onRequest"]?.bool == true { remarks.append("On request") }
        if item["onDemand"]?.bool == true { remarks.append("On demand") }
        if let r = item.first("remarks", "remark")?.text { remarks.append(r) }
        let id = Self.openAIPID(item).map { "openaip-\($0)" } ?? "openaip-airspace-\(page.page)-\(index + 1)"
        return Airspace(id: id, name: name, type: type, airspaceClass: cls, lower: lower ?? .ground, upper: upper ?? .unlimited,
                        polygons: rings,
                        frequencies: frequencies(item["frequencies"], fallbackType: AirspaceCodes.frequencyType(forAirspaceType: type)),
                        activation: activation, country: item["country"]?.text?.uppercased(),
                        remarks: remarks.isEmpty ? nil : remarks.joined(separator: "; "), source: source)
    }

    private func navaid(_ item: FormatJSON, index: Int, page: inout OpenAIPPage) -> Navaid? {
        let label = itemLabel(item, index: index, page: page.page)
        guard let coordinate = Self.pointCoordinate(item) else {
            page.issues.append(.error("Navaid \(label) has no valid position — skipped"))
            return nil
        }
        guard let ident = item.first("identifier", "ident")?.text?.uppercased() else {
            page.issues.append(.error("Navaid \(label) has no identifier — skipped"))
            return nil
        }
        let freq = item["frequency"]
        let unit = freq?["unit"]?.int // 1 = kHz, 2 = MHz
        var value = freq?["value"]?.double ?? freq?.double
        var type = Self.navaidType(code: item["type"]?.int)
        if type == nil {
            type = (unit == 1 || (value ?? 0) > 190) ? .ndb : .vor
            page.issues.append(.warning("Navaid \(label): unknown type code — \(type?.rawValue ?? "VOR") assumed from frequency"))
        }
        let navType = type ?? .vor
        if var v = value {
            if navType.usesKHz, unit == 2 || v < 100 { v *= 1000 }            // NDB given in MHz
            if !navType.usesKHz, unit == 1 || v > 1000 { v /= 1000 }          // VOR/DME given in kHz
            value = v
        } else if navType != .dme && navType != .tacan {
            page.issues.append(.warning("Navaid \(label): no frequency"))
        }
        let id = Self.openAIPID(item).map { "openaip-\($0)" } ?? "openaip-navaid-\(ident)-\(page.page)-\(index + 1)"
        return Navaid(id: id, ident: ident, name: item["name"]?.text ?? ident, type: navType, frequency: value ?? 0,
                      channel: item["channel"]?.text, coordinate: coordinate, elevationFt: Self.feet(item["elevation"]),
                      magneticVariation: item["magneticDeclination"]?.double, country: item["country"]?.text?.uppercased(),
                      source: source)
    }

    private func reportingPoint(_ item: FormatJSON, index: Int, page: inout OpenAIPPage) -> ReportingPoint? {
        let label = itemLabel(item, index: index, page: page.page)
        guard let coordinate = Self.pointCoordinate(item) else {
            page.issues.append(.error("Reporting point \(label) has no valid position — skipped"))
            return nil
        }
        guard let name = item["name"]?.text else {
            page.issues.append(.error("Reporting point \(label) has no name — skipped"))
            return nil
        }
        let id = Self.openAIPID(item).map { "openaip-\($0)" } ?? "openaip-rp-\(page.page)-\(index + 1)"
        let airportRefs = (item["airports"]?.array ?? []).compactMap { $0.text ?? $0["_id"]?.text }
        if !airportRefs.isEmpty { page.reportingPointAirportIDs[id] = airportRefs }
        return ReportingPoint(id: id, ident: item.first("identifier", "ident")?.text ?? name.uppercased(),
                              name: item.first("description")?.text ?? name, coordinate: coordinate,
                              compulsory: item["compulsory"]?.bool ?? false, airportICAO: nil,
                              country: item["country"]?.text?.uppercased(), source: source)
    }

    private func obstacle(_ item: FormatJSON, index: Int, page: inout OpenAIPPage) -> Obstacle? {
        let label = itemLabel(item, index: index, page: page.page)
        guard let coordinate = Self.pointCoordinate(item) else {
            page.issues.append(.error("Obstacle \(label) has no valid position — skipped"))
            return nil
        }
        let height = Self.feet(item["height"])
        var elevation = Self.feet(item["elevation"])
        // openAIP is assumed to follow the AIP convention: elevation = top of the obstacle AMSL.
        if let e = elevation, let h = height, e < h - 1 {
            page.issues.append(.warning("Obstacle \(label): elevation below its height — read as ground elevation, top = elevation + height"))
            elevation = e + h
        }
        guard let top = elevation ?? height else {
            page.issues.append(.error("Obstacle \(label) has neither elevation nor height — skipped"))
            return nil
        }
        if elevation == nil {
            page.issues.append(.warning("Obstacle \(label): no elevation — height used as top AMSL (underestimates above high ground)"))
        }
        let name = item["name"]?.text
        let id = Self.openAIPID(item).map { "openaip-\($0)" } ?? "openaip-obstacle-\(page.page)-\(index + 1)"
        let lighted = item.first("lighted", "lighting", "lit")?.bool ?? false
        return Obstacle(id: id, type: Self.obstacleType(name: name), coordinate: coordinate, elevationFt: top,
                        heightAGLFt: height ?? 0, lighted: lighted, name: name, source: source)
    }
}
