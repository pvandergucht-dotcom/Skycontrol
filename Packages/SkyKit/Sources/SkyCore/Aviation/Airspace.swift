import Foundation

/// ICAO airspace classification.
public enum AirspaceClass: String, Codable, CaseIterable, Sendable {
    case a = "A", b = "B", c = "C", d = "D", e = "E", f = "F", g = "G"
    /// Special-use airspace without an ICAO class (danger, restricted, …).
    case unclassified = "SUA"

    /// Controlled airspace requires an ATC clearance for VFR (classes A–D).
    public var requiresClearanceForVFR: Bool { [.a, .b, .c, .d].contains(self) }
}

/// Airspace type, covering everything published in the Belgian/Luxembourg AIP
/// plus common European types.
public enum AirspaceType: String, Codable, CaseIterable, Sendable {
    case ctr = "CTR"               // Control zone (civil)
    case militaryCTR = "MCTR"      // Military control zone (Belgian "CTR … MIL")
    case tma = "TMA"
    case cta = "CTA"
    case atz = "ATZ"
    case matz = "MATZ"
    case rmz = "RMZ"               // Radio mandatory zone
    case tmz = "TMZ"               // Transponder mandatory zone
    case restricted = "R"          // EBR…
    case danger = "D"              // EBD…
    case prohibited = "P"          // EBP…
    case tra = "TRA"               // Temporary reserved area
    case tsa = "TSA"               // Temporary segregated area
    case cba = "CBA"               // Cross-border area
    case lowFlyingArea = "LFA"     // Military low-flying / low-level areas
    case glidingSector = "GLIDING"
    case parachuting = "PARA"      // Aerial sporting / drop zones
    case fisSector = "FIS"
    case fir = "FIR"
    case uir = "UIR"
    case airway = "AWY"
    case notam = "NOTAM"           // Temporary areas created from NOTAMs
    case other = "OTHER"

    /// Special-use airspace that needs an activation check before flying through.
    public var isSpecialUse: Bool {
        [.restricted, .danger, .prohibited, .tra, .tsa, .cba, .lowFlyingArea, .parachuting, .notam].contains(self)
    }

    /// Short label for map rendering and lists.
    public var shortLabel: String { rawValue }
}

/// When an airspace is active.
public struct AirspaceActivation: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Permanently active (H24).
        case permanent
        /// Active during published hours (see `schedule`).
        case scheduled
        /// Activated by NOTAM.
        case notam
        /// Activated by the Airspace Use Plan (AUP/UUP) — Belgian TRA/TSA/CBA and many EBR/EBD.
        case aup
        /// Military CTR: active during military operating hours ("MIL ON"), otherwise class G/E.
        case militaryHours
        case unknown
    }

    public var kind: Kind
    /// Free text of the published schedule, e.g. "MON-FRI 0700-1600 (0600-1500)".
    public var schedule: String?

    public init(kind: Kind, schedule: String? = nil) {
        self.kind = kind
        self.schedule = schedule
    }

    public static let permanent = AirspaceActivation(kind: .permanent)
    public static let unknown = AirspaceActivation(kind: .unknown)

    /// Whether the pilot must check activation (anything that is not H24).
    public var needsActivationCheck: Bool { kind != .permanent }
}

/// A volume of airspace. Geometry is always stored as one or more closed
/// polygons (circles and arcs are tessellated on import).
public struct Airspace: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var type: AirspaceType
    public var airspaceClass: AirspaceClass
    public var lower: VerticalLimit
    public var upper: VerticalLimit
    /// Outer rings, each closed (first == last). Usually exactly one.
    public var polygons: [[Coordinate]]
    public var frequencies: [Frequency]
    public var activation: AirspaceActivation
    /// ICAO country code (e.g. "BE", "LU", "NL", "FR", "DE").
    public var country: String?
    public var remarks: String?
    /// Where the data came from (e.g. "openAIP", "OpenAir import", "Seed (approx.)").
    public var source: String?

    public init(id: String, name: String, type: AirspaceType, airspaceClass: AirspaceClass,
                lower: VerticalLimit, upper: VerticalLimit, polygons: [[Coordinate]],
                frequencies: [Frequency] = [], activation: AirspaceActivation = .permanent,
                country: String? = nil, remarks: String? = nil, source: String? = nil) {
        self.id = id
        self.name = name
        self.type = type
        self.airspaceClass = airspaceClass
        self.lower = lower
        self.upper = upper
        self.polygons = polygons
        self.frequencies = frequencies
        self.activation = activation
        self.country = country
        self.remarks = remarks
        self.source = source
    }

    public var verticalBand: VerticalBand { VerticalBand(lower: lower, upper: upper) }

    public var boundingBox: BoundingBox? { BoundingBox(containing: polygons.joined()) }

    /// Horizontal containment.
    public func contains(_ point: Coordinate) -> Bool {
        polygons.contains { PolygonMath.contains(point, ring: $0) }
    }

    /// 3-D containment at an altitude in feet AMSL.
    public func contains(_ point: Coordinate, altitudeFt: Double, groundElevationFt: Double? = nil, qnh: Double? = nil) -> Bool {
        verticalBand.contains(altitudeFt: altitudeFt, groundElevationFt: groundElevationFt, qnh: qnh) && contains(point)
    }

    /// Whether VFR flight inside needs a clearance or permission (controlled class
    /// or restricted/prohibited/active special-use).
    public var requiresPermission: Bool {
        airspaceClass.requiresClearanceForVFR || [.restricted, .prohibited, .tsa, .tra, .ctr, .militaryCTR, .tma, .cta].contains(type)
    }

    /// Display title like "EBBR CTR (D)".
    public var title: String {
        airspaceClass == .unclassified ? name : "\(name) (\(airspaceClass.rawValue))"
    }
}
