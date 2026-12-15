import Foundation
import SkyCore

/// Builds `Airspace` values from loosely-specified property bags (GeoJSON `properties`,
/// KML `ExtendedData`). Limits may be OpenAir-style strings ("FL65", "1500ft MSL"),
/// numbers (feet AMSL, 0 = GND) or openAIP-style objects `{value, unit, referenceDatum}`.
enum AirspacePropertyMapper {
    static let classKeys = ["class", "airspaceClass", "airspace_class", "icaoClass", "icao_class", "AC"]
    static let typeKeys = ["type", "airspaceType", "airspace_type", "category", "AY"]
    static let lowerKeys = ["lower", "lowerLimit", "lower_limit", "floor", "bottom", "base", "AL", "lowerLimitText"]
    static let upperKeys = ["upper", "upperLimit", "upper_limit", "ceiling", "top", "AH", "upperLimitText"]

    /// True when the bag carries at least one airspace attribute.
    static func isAirspaceLike(_ p: [String: FormatJSON]) -> Bool {
        let obj = FormatJSON.object(p)
        for k in classKeys + lowerKeys + upperKeys where obj.first(k) != nil { return true }
        if let t = obj.first(typeKeys[0], typeKeys[1], typeKeys[2])?.text,
           AirspaceCodes.airspaceType(fromName: t) != nil || AirspaceCodes.openAirClassic(t) != nil {
            return true
        }
        return false
    }

    /// Lenient vertical limit from a JSON value.
    static func limit(_ value: FormatJSON?) -> VerticalLimit? {
        guard let value else { return nil }
        switch value {
        case .string(let s):
            return OpenAirParser.parseAltitude(s)
        case .number(let d):
            guard d.isFinite else { return nil }
            return d <= 0 ? .ground : .feetMSL(d)
        case .object:
            return OpenAIPDecoder.verticalLimit(value)
        default:
            return nil
        }
    }

    static func airspace(properties p: [String: FormatJSON], polygons: [[Coordinate]], index: Int, idPrefix: String,
                         source: String, line: Int?, issues: inout [InterchangeIssue]) -> Airspace {
        let obj = FormatJSON.object(p)
        let name = obj.first("name", "title", "NAME", "AN", "label")?.text ?? "Unnamed airspace \(index)"

        var type: AirspaceType?
        var cls: AirspaceClass?
        var remarks: [String] = []
        if let t = obj.first("type", "airspaceType", "airspace_type", "category", "AY") {
            if case .number = t, let code = t.int {
                type = OpenAIPDecoder.airspaceType(code: code, name: name)
            } else if let s = t.text {
                if let mapped = AirspaceCodes.airspaceType(fromName: s) {
                    type = mapped
                } else if let classic = AirspaceCodes.openAirClassic(s) {
                    type = classic.type
                    cls = classic.airspaceClass
                } else {
                    issues.append(.warning("'\(name)': unknown airspace type '\(s)'", line: line))
                }
            }
        }
        if let c = obj.first("class", "airspaceClass", "airspace_class", "icaoClass", "icao_class", "AC") {
            if case .number = c, let code = c.int {
                cls = OpenAIPDecoder.airspaceClass(code: code)
            } else if let s = c.text {
                if let mapped = AirspaceCodes.airspaceClass(fromCode: s) {
                    cls = mapped
                } else if let classic = AirspaceCodes.openAirClassic(s) {
                    if type == nil { type = classic.type }
                    cls = classic.airspaceClass ?? cls
                    if let r = classic.remark { remarks.append(r) }
                } else {
                    issues.append(.warning("'\(name)': unknown airspace class '\(s)'", line: line))
                }
            }
        }
        let inferred = AirspaceCodes.inferType(fromAirspaceName: name)
        if type == nil { type = inferred ?? .other }
        if type == .ctr, inferred == .militaryCTR { type = .militaryCTR }
        let finalType = type ?? .other
        let finalClass = cls ?? AirspaceCodes.defaultClass(for: finalType)

        let lowerValue = obj.first("lower", "lowerLimit", "lower_limit", "floor", "bottom", "base", "AL", "lowerLimitText")
        let upperValue = obj.first("upper", "upperLimit", "upper_limit", "ceiling", "top", "AH", "upperLimitText")
        var lower = limit(lowerValue)
        var upper = limit(upperValue)
        if lower == nil {
            issues.append(.warning("'\(name)': \(lowerValue == nil ? "no" : "unreadable") lower limit — GND assumed", line: line))
            lower = .ground
        }
        if upper == nil {
            issues.append(.warning("'\(name)': \(upperValue == nil ? "no" : "unreadable") upper limit — UNL assumed", line: line))
            upper = .unlimited
        }
        var lo = lower ?? .ground, hi = upper ?? .unlimited
        if lo.altitudeFt() > hi.altitudeFt() {
            issues.append(.warning("'\(name)': lower limit above upper limit — limits swapped", line: line))
            swap(&lo, &hi)
        }

        var frequencies: [Frequency] = []
        if let list = obj.first("frequencies")?.array {
            for f in list {
                if let freq = frequency(f, airspaceType: finalType) { frequencies.append(freq) }
            }
        } else if let f = obj.first("frequency", "AF") {
            let station = obj.first("station", "callsign", "AG")?.text
            if let mhz = f.double ?? f.text.flatMap(AirspaceCodes.parseMHz) {
                frequencies.append(Frequency(mhz: mhz, type: AirspaceCodes.frequencyType(
                    fromStationName: station, fallback: AirspaceCodes.frequencyType(forAirspaceType: finalType)), name: station))
            }
        }

        var activation = AirspaceCodes.defaultActivation(for: finalType)
        if let a = obj.first("activation") {
            if let kindText = a.text, let kind = AirspaceActivation.Kind(rawValue: kindText) {
                activation = AirspaceActivation(kind: kind)
            } else if let kindText = a["kind"]?.text, let kind = AirspaceActivation.Kind(rawValue: kindText) {
                activation = AirspaceActivation(kind: kind, schedule: a["schedule"]?.text)
            }
        }
        if let schedule = obj.first("schedule", "activity", "hours")?.text {
            activation.schedule = schedule
            if activation.kind == .permanent || activation.kind == .unknown { activation.kind = .scheduled }
        }
        if let r = obj.first("remarks", "description", "notes", "remark")?.text { remarks.append(r) }

        let slug = FormatText.slug(name)
        let id = obj.first("id", "_id", "ID", "identifier")?.text ?? "\(idPrefix)-\(index)" + (slug.isEmpty ? "" : "-\(slug)")
        return Airspace(id: id, name: name, type: finalType, airspaceClass: finalClass, lower: lo, upper: hi,
                        polygons: polygons, frequencies: frequencies, activation: activation,
                        country: obj.first("country", "countryCode", "country_code")?.text,
                        remarks: remarks.isEmpty ? nil : remarks.joined(separator: "; "),
                        source: obj.first("source")?.text ?? source)
    }

    static func frequency(_ f: FormatJSON, airspaceType: AirspaceType) -> Frequency? {
        if let mhz = f.double { return Frequency(mhz: mhz, type: AirspaceCodes.frequencyType(forAirspaceType: airspaceType)) }
        if let s = f.text, let mhz = AirspaceCodes.parseMHz(s) {
            return Frequency(mhz: mhz, type: AirspaceCodes.frequencyType(forAirspaceType: airspaceType))
        }
        guard let mhz = f.first("mhz", "frequency", "value")?.double else { return nil }
        let name = f.first("name", "callsign", "station")?.text
        let type = f.first("type")?.text.flatMap { FrequencyType(rawValue: $0.uppercased()) }
            ?? AirspaceCodes.frequencyType(fromStationName: name, fallback: AirspaceCodes.frequencyType(forAirspaceType: airspaceType))
        return Frequency(mhz: mhz, type: type, name: name, remarks: f.first("remarks")?.text)
    }

    /// Property bag describing an airspace (used by the GeoJSON and KML writers).
    static func properties(of a: Airspace) -> [(String, FormatJSONOut)] {
        var p: [(String, FormatJSONOut)] = [
            ("id", .string(a.id)),
            ("name", .string(a.name)),
            ("class", .string(a.airspaceClass.rawValue)),
            ("type", .string(a.type.rawValue)),
            ("lower", .string(OpenAirWriter.formatAltitude(a.lower))),
            ("upper", .string(OpenAirWriter.formatAltitude(a.upper))),
            ("lowerFt", a.lower.reference == .unlimited ? .null : .num(a.lower.altitudeFt(), 0)),
            ("upperFt", a.upper.reference == .unlimited ? .null : .num(a.upper.altitudeFt(), 0)),
        ]
        if !a.frequencies.isEmpty {
            p.append(("frequencies", .array(a.frequencies.map { f in
                var o: [(String, FormatJSONOut)] = [("mhz", .num(f.mhz, 3)), ("type", .string(f.type.rawValue))]
                if let n = f.name { o.append(("name", .string(n))) }
                if let r = f.remarks { o.append(("remarks", .string(r))) }
                return .object(o)
            })))
        }
        var act: [(String, FormatJSONOut)] = [("kind", .string(a.activation.kind.rawValue))]
        if let s = a.activation.schedule { act.append(("schedule", .string(s))) }
        p.append(("activation", .object(act)))
        if let c = a.country { p.append(("country", .string(c))) }
        if let r = a.remarks { p.append(("remarks", .string(r))) }
        if let s = a.source { p.append(("source", .string(s))) }
        return p
    }
}
