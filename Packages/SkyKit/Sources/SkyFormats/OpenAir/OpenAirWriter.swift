import Foundation
import SkyCore

/// Writes airspaces as OpenAir text. Every polygon becomes one block of `DP`
/// points (rings are implicitly closed in OpenAir, so the closing point is omitted);
/// an airspace with several polygons is written as several blocks with the same name.
public struct OpenAirWriter: Sendable {
    /// Which OpenAir flavour to write.
    public enum Dialect: String, Codable, CaseIterable, Sendable {
        /// Classic Winpilot OpenAir: `AC` holds the type code (R, Q, P, CTR, TMZ, RMZ) or the class letter.
        /// Readable by virtually every application; loses the class of CTRs and all frequencies.
        case classic
        /// Extended OpenAir: `AC` holds the ICAO class (A–G, UNC), `AY` the type, `AF`/`AG` frequency and station.
        /// Lossless for SkyControl; older readers may ignore the extra records.
        case extended
    }

    public var dialect: Dialect
    /// Comment lines written at the top of the file (without the leading `*`).
    public var headerComments: [String]

    public init(dialect: Dialect = .classic,
                headerComments: [String] = ["Exported by SkyControl — not for navigation, check the official AIP"]) {
        self.dialect = dialect
        self.headerComments = headerComments
    }

    /// OpenAir text for `airspaces`.
    public func write(_ airspaces: [Airspace]) -> String {
        var out = ""
        for c in headerComments { out += "* " + Self.singleLine(c) + "\n" }
        if !headerComments.isEmpty { out += "\n" }
        for airspace in airspaces {
            for polygon in airspace.polygons {
                var ring = polygon
                if ring.count > 1, ring.first == ring.last { ring.removeLast() }
                guard ring.count >= 3 else { continue }
                out += block(airspace, ring: ring)
                out += "\n"
            }
        }
        return out
    }

    /// UTF-8 file bytes.
    public func data(_ airspaces: [Airspace]) -> Data { Data(write(airspaces).utf8) }

    private func block(_ a: Airspace, ring: [Coordinate]) -> String {
        var lines: [String] = []
        switch dialect {
        case .classic:
            lines.append("AC " + AirspaceCodes.openAirClassicCode(for: a))
        case .extended:
            lines.append("AC " + AirspaceCodes.openAirExtendedClassCode(for: a.airspaceClass))
            lines.append("AY " + AirspaceCodes.openAirExtendedTypeCode(for: a.type))
        }
        lines.append("AN " + Self.singleLine(a.name))
        if dialect == .extended {
            for f in a.frequencies {
                lines.append("AF " + f.formatted)
                if let n = f.name, !n.isEmpty { lines.append("AG " + Self.singleLine(n)) }
            }
            if a.activation.kind == .scheduled, let s = a.activation.schedule, !s.isEmpty {
                lines.append("AA " + Self.singleLine(s))
            }
        }
        lines.append("AL " + Self.formatAltitude(a.lower))
        lines.append("AH " + Self.formatAltitude(a.upper))
        for c in ring { lines.append("DP " + Self.formatCoordinate(c)) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// `GND`, `1500ft MSL`, `2000ft AGL`, `FL65`, `UNLTD`.
    public static func formatAltitude(_ limit: VerticalLimit) -> String {
        switch limit.reference {
        case .ground: return "GND"
        case .msl: return "\(Int(limit.value.rounded()))ft MSL"
        case .agl: return limit.value <= 0 ? "GND" : "\(Int(limit.value.rounded()))ft AGL"
        case .flightLevel: return "FL\(Int(limit.value.rounded()))"
        case .unlimited: return "UNLTD"
        }
    }

    /// `50:54:05 N 004:29:04 E` (whole seconds, ~15 m resolution).
    public static func formatCoordinate(_ c: Coordinate) -> String {
        func dms(_ v: Double, degreeWidth: Int) -> String {
            let total = Int((abs(v) * 3600).rounded())
            let d = total / 3600, m = (total % 3600) / 60, s = total % 60
            return FormatText.pad(d, degreeWidth) + ":" + FormatText.pad(m, 2) + ":" + FormatText.pad(s, 2)
        }
        return dms(c.latitude, degreeWidth: 2) + (c.latitude >= 0 ? " N " : " S ")
            + dms(c.longitude, degreeWidth: 3) + (c.longitude >= 0 ? " E" : " W")
    }

    static func singleLine(_ s: String) -> String {
        s.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}
