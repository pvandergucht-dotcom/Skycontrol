import Foundation
import SkyCore

/// Reads OpenAir airspace files (classic Winpilot format plus the common
/// extended-OpenAir records `AY` type, `AF` frequency, `AG` station, `AA` activation, `AX` SSR code).
///
/// ```
/// AC D
/// AY CTR
/// AN ANTWERPEN CTR
/// AF 119.705
/// AG Antwerpen Tower
/// AL GND
/// AH 2000ft MSL
/// V X=51:11:22 N 004:27:37 E
/// DC 5
/// ```
///
/// Arcs (`DA`, `DB`) and circles (`DC`) are tessellated with `Geodesy.arc`/`Geodesy.circle`;
/// rings are closed. Nothing is dropped silently: every skipped record, unparsable
/// value or assumption is reported in `InterchangeImportResult.issues` with its line number.
public struct OpenAirParser: Sendable {
    /// Maximum angular step between tessellated arc points, degrees.
    public var arcStepDegrees: Double
    /// Number of points of a full circle (`DC`).
    public var circleSegments: Int
    /// Stored in `Airspace.source`.
    public var source: String
    /// Stored in `Airspace.country` (e.g. "BE"), when the file covers one country.
    public var country: String?
    /// Prefix of the generated airspace ids (`openair-12-antwerpen-ctr`).
    public var idPrefix: String

    public init(arcStepDegrees: Double = 3, circleSegments: Int = 72, source: String = "OpenAir import",
                country: String? = nil, idPrefix: String = "openair") {
        self.arcStepDegrees = arcStepDegrees
        self.circleSegments = circleSegments
        self.source = source
        self.country = country
        self.idPrefix = idPrefix
    }

    /// Parses file bytes (UTF-8, or Windows-1252/Latin-1 as often found in European files).
    public func parse(data: Data) -> InterchangeImportResult {
        parse(FormatText.decode(data))
    }

    /// Parses OpenAir text.
    public func parse(_ text: String) -> InterchangeImportResult {
        var state = ParseState(parser: self)
        for (index, rawLine) in FormatText.lines(text).enumerated() {
            state.handle(line: rawLine, number: index + 1)
        }
        state.finishBlock()
        if state.airspaces.isEmpty && state.issues.isEmpty {
            state.issues.append(.warning("No airspace found in the file"))
        }
        return InterchangeImportResult(fileType: .openAir, airspaces: state.airspaces, issues: state.issues)
    }

    // MARK: - Value parsers (public, reusable by other importers)

    /// Parses an OpenAir vertical limit: `SFC`, `GND`, `0`, `1500ft MSL`, `1500 FT AMSL`, `1500FT`,
    /// `2000ft AGL`, `2000 AGL`, `1000ft ASFC`, `FL65`, `FL 65`, `UNLTD`, `UNL`, `500M MSL`, `500 m AMSL`,
    /// `6500ft STD` (= FL65). A bare number is feet AMSL. Text in parentheses is ignored.
    public static func parseAltitude(_ text: String) -> VerticalLimit? {
        var s = text.uppercased()
        while let open = s.firstIndex(of: "("), let close = s[open...].firstIndex(of: ")") {
            s.removeSubrange(open...close)
        }
        if let star = s.firstIndex(of: "*") { s = String(s[..<star]) }
        let compact = s.filter { !$0.isWhitespace }
        guard !compact.isEmpty else { return nil }

        let groundWords: Set<String> = ["SFC", "GND", "GROUND", "SURFACE", "0", "0FT", "0M", "0AGL", "0FTAGL",
                                        "0FTGND", "0GND", "0SFC", "0FTSFC", "ASFC", "AGND", "0ASFC", "0FTASFC"]
        if groundWords.contains(compact) { return .ground }
        if compact.hasPrefix("UNL") || compact == "INF" || compact == "INFINITE" || compact == "NOLIMIT" { return .unlimited }
        if compact.hasPrefix("FL") {
            let digits = compact.dropFirst(2).prefix { $0.isNumber || $0 == "." }
            guard let fl = Double(digits), fl >= 0 else { return nil }
            return .flightLevel(fl)
        }

        let numberText = compact.prefix { $0.isNumber || $0 == "." }
        guard !numberText.isEmpty, let value = Double(numberText), value.isFinite, value >= 0 else { return nil }
        var rest = compact.dropFirst(numberText.count)
        var metres = false
        func dropPrefix(_ p: String) -> Bool {
            guard rest.hasPrefix(p) else { return false }
            rest = rest.dropFirst(p.count)
            return true
        }
        if dropPrefix("FEET") || dropPrefix("FT") || dropPrefix("'") {
            metres = false
        } else if dropPrefix("METERS") || dropPrefix("METRES") || dropPrefix("METER") || dropPrefix("METRE") {
            metres = true
        } else if rest.hasPrefix("M"), !rest.hasPrefix("MSL") {
            rest = rest.dropFirst()
            metres = true
        } else if rest.hasPrefix("F"), !rest.hasPrefix("FL") {
            rest = rest.dropFirst()
        }
        let feet = metres ? UnitConversion.metersToFeet(value) : value
        let remainder = String(rest)
        if remainder.contains("STD") { return .flightLevel(feet / 100) }
        if remainder.contains("AGL") || remainder.contains("GND") || remainder.contains("SFC") || remainder.contains("AGND") {
            return feet == 0 ? .ground : .feetAGL(feet)
        }
        if remainder.isEmpty || remainder.contains("MSL") || remainder.contains("ALT") || remainder.contains("QNH")
            || remainder.hasPrefix("A") {
            return .feetMSL(feet)
        }
        return nil
    }

    /// Parses an OpenAir coordinate: `50:54:05 N 004:29:04 E`, `50:54.08 N 4:29.07 E`,
    /// `50:54:05N 004:29:04E`, `N50:54:05 E004:29:04`, `50:54:05.5N 4:29:04.2E`; falls back to
    /// `CoordinateFormat.parse` for other notations. Validates minutes/seconds < 60.
    public static func parseCoordinate(_ text: String) -> Coordinate? {
        let s = text.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        var parts: [(value: String, hemisphere: Character)] = []
        var current = ""
        var prefixHemisphere: Character?
        var valid = true
        for ch in s {
            if "NSEW".contains(ch) {
                let trimmed = current.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    if prefixHemisphere != nil { valid = false }
                    prefixHemisphere = ch
                } else if let p = prefixHemisphere {
                    parts.append((trimmed, p))
                    prefixHemisphere = ch
                } else {
                    parts.append((trimmed, ch))
                }
                current = ""
            } else if ch.isNumber || ch == ":" || ch == "." || ch == " " || ch == "°" || ch == "'" || ch == "\"" {
                current.append(ch)
            } else if ch == "," || ch == "\t" {
                current.append(" ")
            } else {
                valid = false
            }
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if let p = prefixHemisphere {
            if !tail.isEmpty { parts.append((tail, p)) } else { valid = false }
        } else if !tail.isEmpty {
            valid = false
        }
        if valid, parts.count == 2 {
            var lat: Double?, lon: Double?
            for part in parts {
                let isLat = part.hemisphere == "N" || part.hemisphere == "S"
                guard let v = sexagesimal(part.value, maxDegrees: isLat ? 90 : 180) else { lat = nil; lon = nil; break }
                let signed = (part.hemisphere == "S" || part.hemisphere == "W") ? -v : v
                if isLat { if lat != nil { lat = nil; break }; lat = signed } else { if lon != nil { lon = nil; break }; lon = signed }
            }
            if let la = lat, let lo = lon {
                let c = Coordinate(latitude: la, longitude: lo)
                if c.isValid { return c }
            }
            // Structured D:M:S text that failed validation (minutes ≥ 60, …) must not be rescued
            // by the more permissive generic parser.
            let structured = parts.contains { p in p.value.contains { ":°' \"".contains($0) } }
            if structured { return nil }
        }
        return FormatText.parseCoordinate(s)
    }

    /// "50:54:05", "50:54.08", "50 54 05", "50°54'05\"", "50.9014" → degrees.
    static func sexagesimal(_ text: String, maxDegrees: Double) -> Double? {
        let fields = text.split(whereSeparator: { $0 == ":" || $0 == " " || $0 == "°" || $0 == "'" || $0 == "\"" })
            .map(String.init)
        guard (1...3).contains(fields.count) else { return nil }
        var values: [Double] = []
        for f in fields {
            guard let v = Double(f), v.isFinite, v >= 0 else { return nil }
            values.append(v)
        }
        let deg = values[0]
        let min = values.count > 1 ? values[1] : 0
        let sec = values.count > 2 ? values[2] : 0
        guard min < 60, sec < 60, deg <= maxDegrees else { return nil }
        if values.count > 1, deg != deg.rounded() { return nil }
        if values.count > 2, min != min.rounded() { return nil }
        let v = deg + min / 60 + sec / 3600
        return v <= maxDegrees ? v : nil
    }

    /// Leading number of a radius/angle field, with optional `NM`/`KM` unit. Returns NM for distances.
    static func distanceNM(_ text: String) -> Double? {
        let s = text.uppercased().filter { !$0.isWhitespace }
        let numberText = s.prefix { $0.isNumber || $0 == "." || $0 == "-" }
        guard let v = Double(numberText), v.isFinite else { return nil }
        let unit = s.dropFirst(numberText.count)
        if unit.hasPrefix("KM") { return UnitConversion.kmToNM(v) }
        if unit.isEmpty || unit.hasPrefix("NM") || unit.hasPrefix("N") { return v }
        return nil
    }

    static func angle(_ text: String) -> Double? {
        let s = text.filter { !$0.isWhitespace && $0 != "°" }
        guard let v = Double(s), v.isFinite else { return nil }
        return v
    }
}

// MARK: - Parsing state machine

private struct ParseState {
    let parser: OpenAirParser
    var airspaces: [Airspace] = []
    var issues: [InterchangeIssue] = []
    var block: Block?
    var blockCount = 0

    struct Block {
        var startLine: Int
        var classCode: String?
        var name: String?
        var upper: VerticalLimit?
        var lower: VerticalLimit?
        var typeFromAY: AirspaceType?
        var frequencies: [(value: String, line: Int)] = []
        var stations: [String] = []
        var activationText: String?
        var remarks: [String] = []
        var rings: [[Coordinate]] = []
        var current: [Coordinate] = []
        var center: Coordinate?
        var clockwise = true
        var hasGeometry: Bool { !rings.isEmpty || !current.isEmpty }
    }

    init(parser: OpenAirParser) { self.parser = parser }

    mutating func handle(line raw: String, number: Int) {
        let line = raw.trimmingCharacters(in: .whitespaces.union(.controlCharacters))
        guard !line.isEmpty, !line.hasPrefix("*"), !line.hasPrefix("#") else { return }

        // Record code = first token; "V X=…" style records have the code alone.
        let codeEnd = line.firstIndex(where: { $0 == " " || $0 == "\t" }) ?? line.endIndex
        let code = line[..<codeEnd].uppercased()
        let fullArgument = String(line[codeEnd...]).trimmingCharacters(in: .whitespaces)
        // Inline comments ("DP 50:00:00 N 004:00:00 E * corner") — not stripped from free-text records.
        let argument: String
        if ["AN", "AG", "AA"].contains(code) {
            argument = fullArgument
        } else if let star = fullArgument.firstIndex(of: "*") {
            argument = String(fullArgument[..<star]).trimmingCharacters(in: .whitespaces)
        } else {
            argument = fullArgument
        }

        switch code {
        case "AC":
            finishBlock()
            block = Block(startLine: number, classCode: argument.isEmpty ? nil : argument)
            if argument.isEmpty { issues.append(.warning("AC record without a class", line: number, excerpt: line)) }
        case "AN":
            if let b = block, b.name != nil, b.hasGeometry {
                issues.append(.warning("New airspace name without an AC record — treated as a new airspace", line: number, excerpt: line))
                finishBlock()
            }
            ensureBlock(line: number, excerpt: line)
            if block?.name != nil {
                issues.append(.warning("Second AN record in one airspace — the first name is kept", line: number, excerpt: line))
            } else {
                block?.name = argument.isEmpty ? nil : argument
            }
        case "AH", "AL":
            ensureBlock(line: number, excerpt: line)
            guard let limit = OpenAirParser.parseAltitude(argument) else {
                issues.append(.warning("Unreadable \(code == "AH" ? "upper" : "lower") limit", line: number, excerpt: line))
                return
            }
            if code == "AH" { block?.upper = limit } else { block?.lower = limit }
        case "AY":
            ensureBlock(line: number, excerpt: line)
            if let t = AirspaceCodes.airspaceType(fromName: argument) {
                block?.typeFromAY = t
            } else {
                issues.append(.warning("Unknown airspace type (AY) — type taken from AC/name", line: number, excerpt: line))
            }
        case "AF":
            ensureBlock(line: number, excerpt: line)
            block?.frequencies.append((argument, number))
        case "AG":
            ensureBlock(line: number, excerpt: line)
            if !argument.isEmpty { block?.stations.append(argument) }
        case "AA":
            ensureBlock(line: number, excerpt: line)
            if !argument.isEmpty {
                let previous = block?.activationText
                block?.activationText = [previous, argument].compactMap { $0 }.joined(separator: "; ")
            }
        case "AX":
            ensureBlock(line: number, excerpt: line)
            if !argument.isEmpty { block?.remarks.append("SSR code \(argument)") }
        case "AT", "SP", "SB", "AI":
            // Label positions, pen/brush styles, ids of the extended format: no navigation data.
            return
        case "V":
            ensureBlock(line: number, excerpt: line)
            handleVariable(argument, line: number, excerpt: line)
        case "DP":
            ensureBlock(line: number, excerpt: line)
            if let c = OpenAirParser.parseCoordinate(argument) {
                block?.current.append(c)
            } else {
                issues.append(.error("Unreadable polygon point skipped", line: number, excerpt: line))
            }
        case "DA":
            ensureBlock(line: number, excerpt: line)
            handleArcByAngles(argument, line: number, excerpt: line)
        case "DB":
            ensureBlock(line: number, excerpt: line)
            handleArcByPoints(argument, line: number, excerpt: line)
        case "DC":
            ensureBlock(line: number, excerpt: line)
            handleCircle(argument, line: number, excerpt: line)
        case "DY":
            ensureBlock(line: number, excerpt: line)
            issues.append(.error("Airway segments (DY) are not supported — point skipped", line: number, excerpt: line))
        default:
            issues.append(.warning("Unknown record '\(code)' ignored", line: number, excerpt: line))
        }
    }

    private mutating func ensureBlock(line: Int, excerpt: String) {
        if block == nil {
            issues.append(.warning("Record before any AC line — starting an airspace without class", line: line, excerpt: excerpt))
            block = Block(startLine: line)
        }
    }

    private mutating func handleVariable(_ argument: String, line: Int, excerpt: String) {
        guard let eq = argument.firstIndex(of: "=") else {
            issues.append(.warning("Malformed V record", line: line, excerpt: excerpt))
            return
        }
        let key = argument[..<eq].trimmingCharacters(in: .whitespaces).uppercased()
        let value = argument[argument.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        switch key {
        case "X":
            if let c = OpenAirParser.parseCoordinate(value) {
                block?.center = c
            } else {
                block?.center = nil
                issues.append(.error("Unreadable centre (V X=) — following arcs/circles are skipped", line: line, excerpt: excerpt))
            }
        case "D":
            if value.hasPrefix("-") { block?.clockwise = false } else if value.hasPrefix("+") { block?.clockwise = true } else {
                issues.append(.warning("Unknown arc direction — clockwise assumed", line: line, excerpt: excerpt))
                block?.clockwise = true
            }
        case "W", "Z", "T":
            return // airway width, zoom level, time: no geometry
        default:
            issues.append(.warning("Unknown variable '\(key)' ignored", line: line, excerpt: excerpt))
        }
    }

    private mutating func handleArcByAngles(_ argument: String, line: Int, excerpt: String) {
        let fields = argument.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count == 3, let radius = OpenAirParser.distanceNM(fields[0]), radius > 0,
              let start = OpenAirParser.angle(fields[1]), let end = OpenAirParser.angle(fields[2]) else {
            issues.append(.error("Unreadable arc (DA radius,start,end) skipped", line: line, excerpt: excerpt))
            return
        }
        guard let center = block?.center else {
            issues.append(.error("Arc without centre (V X=) skipped", line: line, excerpt: excerpt))
            return
        }
        let points = Geodesy.arc(center: center, radiusNM: radius, startBearing: start, endBearing: end,
                                 clockwise: block?.clockwise ?? true, stepDegrees: parser.arcStepDegrees)
        block?.current.append(contentsOf: points)
    }

    private mutating func handleArcByPoints(_ argument: String, line: Int, excerpt: String) {
        let fields = argument.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count == 2, let a = OpenAirParser.parseCoordinate(fields[0]),
              let b = OpenAirParser.parseCoordinate(fields[1]) else {
            issues.append(.error("Unreadable arc (DB point1,point2) skipped", line: line, excerpt: excerpt))
            return
        }
        guard let center = block?.center else {
            issues.append(.error("Arc without centre (V X=) skipped — end points kept", line: line, excerpt: excerpt))
            block?.current.append(contentsOf: [a, b])
            return
        }
        let radius = Geodesy.distanceNM(center, a)
        let radiusB = Geodesy.distanceNM(center, b)
        if abs(radius - radiusB) > max(0.1, 0.05 * radius) {
            issues.append(.warning(String(format: "Arc end points are not equidistant from the centre (%.2f vs %.2f NM)", radius, radiusB),
                                   line: line, excerpt: excerpt))
        }
        guard radius > 1e-6 else {
            block?.current.append(contentsOf: [a, b])
            return
        }
        var points = Geodesy.arc(center: center, radiusNM: radius,
                                 startBearing: Geodesy.initialBearing(center, a),
                                 endBearing: Geodesy.initialBearing(center, b),
                                 clockwise: block?.clockwise ?? true, stepDegrees: parser.arcStepDegrees)
        if !points.isEmpty {
            points[0] = a
            points[points.count - 1] = b
        }
        block?.current.append(contentsOf: points)
    }

    private mutating func handleCircle(_ argument: String, line: Int, excerpt: String) {
        guard let radius = OpenAirParser.distanceNM(argument), radius > 0 else {
            issues.append(.error("Unreadable circle radius (DC) skipped", line: line, excerpt: excerpt))
            return
        }
        guard let center = block?.center else {
            issues.append(.error("Circle without centre (V X=) skipped", line: line, excerpt: excerpt))
            return
        }
        if let current = block?.current, !current.isEmpty {
            block?.rings.append(current)
            block?.current = []
        }
        block?.rings.append(Geodesy.circle(center: center, radiusNM: radius, segments: parser.circleSegments))
    }

    mutating func finishBlock() {
        guard var b = block else { return }
        block = nil
        if !b.current.isEmpty { b.rings.append(b.current); b.current = [] }
        blockCount += 1
        let displayName = b.name ?? "Unnamed airspace (line \(b.startLine))"
        if b.name == nil {
            issues.append(.warning("Airspace without name (AN)", line: b.startLine))
        }

        var polygons: [[Coordinate]] = []
        for ring in b.rings {
            let closed = closedRing(ring)
            if distinctVertexCount(closed) < 3 {
                issues.append(.error("Polygon of '\(displayName)' has fewer than 3 points — skipped", line: b.startLine))
            } else {
                polygons.append(closed)
            }
        }
        guard !polygons.isEmpty else {
            issues.append(.error("Airspace '\(displayName)' has no usable geometry — skipped", line: b.startLine))
            return
        }

        // Type and class: classic AC code, extended AY type, then the name.
        var type: AirspaceType?
        var cls: AirspaceClass?
        var remarks = b.remarks
        if let code = b.classCode {
            if let mapped = AirspaceCodes.openAirClassic(code) {
                type = mapped.type
                cls = mapped.airspaceClass
                if let r = mapped.remark { remarks.insert(r, at: 0) }
            } else if let t = AirspaceCodes.airspaceType(fromName: code) {
                type = t
            } else {
                issues.append(.warning("Unknown airspace class '\(code)' for '\(displayName)' — imported as unclassified",
                                       line: b.startLine))
            }
        }
        if let ay = b.typeFromAY { type = ay }
        let inferred = AirspaceCodes.inferType(fromAirspaceName: displayName)
        if type == nil { type = inferred ?? .other }
        if type == .ctr, inferred == .militaryCTR { type = .militaryCTR }
        if type == .restricted, b.typeFromAY == nil, let i = inferred, [.tra, .tsa, .cba].contains(i) { type = i }
        let finalType = type ?? .other
        if cls == nil {
            cls = AirspaceCodes.defaultClass(for: finalType)
            if finalType == .ctr || finalType == .militaryCTR {
                issues.append(.info("'\(displayName)': OpenAir gives no ICAO class for a CTR — class D assumed",
                                    line: b.startLine))
            }
        }

        var lower = b.lower ?? .ground
        var upper = b.upper ?? .unlimited
        if b.lower == nil { issues.append(.warning("'\(displayName)': no lower limit (AL) — GND assumed", line: b.startLine)) }
        if b.upper == nil { issues.append(.warning("'\(displayName)': no upper limit (AH) — UNL assumed", line: b.startLine)) }
        if lower.altitudeFt() > upper.altitudeFt() {
            issues.append(.warning("'\(displayName)': lower limit above upper limit — limits swapped", line: b.startLine))
            swap(&lower, &upper)
        }

        var frequencies: [Frequency] = []
        for (i, f) in b.frequencies.enumerated() {
            guard let mhz = AirspaceCodes.parseMHz(f.value) else {
                issues.append(.warning("Unreadable frequency (AF) ignored", line: f.line, excerpt: f.value))
                continue
            }
            let station = b.stations.indices.contains(i) ? b.stations[i] : b.stations.first
            let fType = AirspaceCodes.frequencyType(fromStationName: station,
                                                    fallback: AirspaceCodes.frequencyType(forAirspaceType: finalType))
            frequencies.append(Frequency(mhz: mhz, type: fType, name: station))
        }
        if b.frequencies.isEmpty, !b.stations.isEmpty {
            remarks.append("Station: " + b.stations.joined(separator: ", "))
        }

        var activation = AirspaceCodes.defaultActivation(for: finalType)
        if let aa = b.activationText {
            activation = AirspaceActivation(kind: .scheduled, schedule: aa)
        }

        let slug = FormatText.slug(displayName)
        let id = "\(parser.idPrefix)-\(blockCount)" + (slug.isEmpty ? "" : "-\(slug)")
        airspaces.append(Airspace(id: id, name: displayName, type: finalType, airspaceClass: cls ?? .unclassified,
                                  lower: lower, upper: upper, polygons: polygons, frequencies: frequencies,
                                  activation: activation, country: parser.country,
                                  remarks: remarks.isEmpty ? nil : remarks.joined(separator: "; "),
                                  source: parser.source))
    }
}
