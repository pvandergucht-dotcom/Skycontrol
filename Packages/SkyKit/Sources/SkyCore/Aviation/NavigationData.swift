import Foundation

public enum FrequencyType: String, Codable, CaseIterable, Sendable {
    case tower = "TWR", ground = "GND", approach = "APP", departure = "DEP", delivery = "DEL", apron = "APRON"
    case atis = "ATIS", afis = "AFIS", information = "INFO", radio = "RADIO", unicom = "UNICOM", multicom = "MULTICOM"
    case radar = "RADAR", center = "CTR", volmet = "VOLMET", gliding = "GLIDING", emergency = "EMERG", other = "OTHER"
}

/// A radio frequency. VHF COM values are MHz with three decimals (8.33 kHz
/// channels are stored as their channel name, e.g. 118.705).
public struct Frequency: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(type.rawValue)-\(String(format: "%.3f", mhz))-\(name ?? "")" }
    public var mhz: Double
    public var type: FrequencyType
    /// Call-sign, e.g. "Antwerpen Tower", "Brussels Information".
    public var name: String?
    public var remarks: String?

    public init(mhz: Double, type: FrequencyType, name: String? = nil, remarks: String? = nil) {
        self.mhz = mhz
        self.type = type
        self.name = name
        self.remarks = remarks
    }

    /// "118.705".
    public var formatted: String { String(format: "%.3f", mhz) }
}

public enum NavaidType: String, Codable, CaseIterable, Sendable {
    case vor = "VOR", vorDME = "VOR/DME", vortac = "VORTAC", dme = "DME", ndb = "NDB", tacan = "TACAN", dvor = "DVOR", dvorDME = "DVOR/DME"
    /// NDBs are tuned in kHz; everything else in MHz.
    public var usesKHz: Bool { self == .ndb }
}

public struct Navaid: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    /// Morse identifier, e.g. "HUL".
    public var ident: String
    public var name: String
    public var type: NavaidType
    /// MHz for VOR/DME, kHz for NDB.
    public var frequency: Double
    /// DME/TACAN channel, e.g. "122X".
    public var channel: String?
    public var coordinate: Coordinate
    public var elevationFt: Double?
    /// Station declination used to align VOR radials (degrees, east positive).
    public var magneticVariation: Double?
    public var country: String?
    public var source: String?

    public init(id: String, ident: String, name: String, type: NavaidType, frequency: Double, channel: String? = nil,
                coordinate: Coordinate, elevationFt: Double? = nil, magneticVariation: Double? = nil,
                country: String? = nil, source: String? = nil) {
        self.id = id
        self.ident = ident
        self.name = name
        self.type = type
        self.frequency = frequency
        self.channel = channel
        self.coordinate = coordinate
        self.elevationFt = elevationFt
        self.magneticVariation = magneticVariation
        self.country = country
        self.source = source
    }

    /// "114.600 MHz" / "379 kHz".
    public var frequencyText: String {
        type.usesKHz ? String(format: "%.0f kHz", frequency) : String(format: "%.3f MHz", frequency)
    }
}

/// A Visual Reporting Point (VRP) or other published reporting point.
public struct ReportingPoint: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    /// Short code, e.g. "ALPHA" / "N" / "OSCAR".
    public var ident: String
    /// Description, e.g. "Bridge over the canal at Brecht".
    public var name: String
    public var coordinate: Coordinate
    public var compulsory: Bool
    /// The aerodrome or CTR this point belongs to (ICAO code).
    public var airportICAO: String?
    public var country: String?
    public var source: String?

    public init(id: String, ident: String, name: String, coordinate: Coordinate, compulsory: Bool = false,
                airportICAO: String? = nil, country: String? = nil, source: String? = nil) {
        self.id = id
        self.ident = ident
        self.name = name
        self.coordinate = coordinate
        self.compulsory = compulsory
        self.airportICAO = airportICAO
        self.country = country
        self.source = source
    }
}

public enum ObstacleType: String, Codable, CaseIterable, Sendable {
    case windTurbine, mast, antenna, chimney, building, tower, crane, powerline, other
}

public struct Obstacle: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var type: ObstacleType
    public var coordinate: Coordinate
    /// Top of the obstacle in feet AMSL.
    public var elevationFt: Double
    /// Height above ground in feet.
    public var heightAGLFt: Double
    public var lighted: Bool
    public var name: String?
    public var source: String?

    public init(id: String, type: ObstacleType, coordinate: Coordinate, elevationFt: Double, heightAGLFt: Double,
                lighted: Bool = false, name: String? = nil, source: String? = nil) {
        self.id = id
        self.type = type
        self.coordinate = coordinate
        self.elevationFt = elevationFt
        self.heightAGLFt = heightAGLFt
        self.lighted = lighted
        self.name = name
        self.source = source
    }
}

/// A point the pilot created.
public struct UserWaypoint: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var coordinate: Coordinate
    public var elevationFt: Double?
    public var notes: String?
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, coordinate: Coordinate, elevationFt: Double? = nil,
                notes: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.elevationFt = elevationFt
        self.notes = notes
        self.createdAt = createdAt
    }
}

/// A complete snapshot of aeronautical data — what a data pack, an openAIP
/// download or the bundled Belgian dataset produces.
public struct AviationDatabase: Codable, Hashable, Sendable {
    public var airports: [Airport]
    public var navaids: [Navaid]
    public var airspaces: [Airspace]
    public var reportingPoints: [ReportingPoint]
    public var obstacles: [Obstacle]
    /// AIRAC cycle ident the data is valid for, e.g. "2613", if known.
    public var airacCycle: String?
    /// Free text describing provenance and accuracy.
    public var provenance: String?
    public var generatedAt: Date?

    public init(airports: [Airport] = [], navaids: [Navaid] = [], airspaces: [Airspace] = [],
                reportingPoints: [ReportingPoint] = [], obstacles: [Obstacle] = [],
                airacCycle: String? = nil, provenance: String? = nil, generatedAt: Date? = nil) {
        self.airports = airports
        self.navaids = navaids
        self.airspaces = airspaces
        self.reportingPoints = reportingPoints
        self.obstacles = obstacles
        self.airacCycle = airacCycle
        self.provenance = provenance
        self.generatedAt = generatedAt
    }

    /// Merges `other` into self; items with the same id are replaced by `other`'s.
    public func merging(_ other: AviationDatabase) -> AviationDatabase {
        func merge<T: Identifiable>(_ a: [T], _ b: [T]) -> [T] where T.ID: Hashable {
            let replaced = Set(b.map(\.id))
            return a.filter { !replaced.contains($0.id) } + b
        }
        return AviationDatabase(airports: merge(airports, other.airports), navaids: merge(navaids, other.navaids),
                                airspaces: merge(airspaces, other.airspaces),
                                reportingPoints: merge(reportingPoints, other.reportingPoints),
                                obstacles: merge(obstacles, other.obstacles),
                                airacCycle: other.airacCycle ?? airacCycle,
                                provenance: [provenance, other.provenance].compactMap { $0 }.joined(separator: " + "),
                                generatedAt: other.generatedAt ?? generatedAt)
    }
}
