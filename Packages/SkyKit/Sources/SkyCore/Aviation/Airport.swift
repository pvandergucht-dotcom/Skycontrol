import Foundation

public enum AirportType: String, Codable, CaseIterable, Sendable {
    case international          // e.g. EBBR, EBLG, EBCI
    case regional               // controlled regional airport, e.g. EBAW, EBOS, EBKT
    case airfield               // civil GA aerodrome, e.g. EBGB, EBZH, EBSP
    case military               // e.g. EBBE, EBFS, EBBL
    case ulm                    // ultralight field
    case glider                 // glider site
    case heliport
    case privateStrip
    case water
    case closed

    public var isMilitary: Bool { self == .military }
    public var isOpenForGA: Bool { ![.closed, .military, .heliport].contains(self) }
}

public enum RunwaySurface: String, Codable, CaseIterable, Sendable {
    case asphalt, concrete, grass, gravel, dirt, sand, water, unknown
    public var isPaved: Bool { self == .asphalt || self == .concrete }
}

/// One end of a runway — the direction you take off or land on.
public struct RunwayEnd: Codable, Hashable, Sendable {
    /// Designator, e.g. "07L", "25", "01".
    public var ident: String
    /// True heading of the runway centre-line in this direction.
    public var trueHeading: Double?
    public var threshold: Coordinate?
    public var elevationFt: Double?
    /// Declared distances in metres.
    public var toraM: Double?
    public var todaM: Double?
    public var asdaM: Double?
    public var ldaM: Double?
    /// Circuit direction for this runway in use (true = right-hand circuit).
    public var rightHandCircuit: Bool?

    public init(ident: String, trueHeading: Double? = nil, threshold: Coordinate? = nil, elevationFt: Double? = nil,
                toraM: Double? = nil, todaM: Double? = nil, asdaM: Double? = nil, ldaM: Double? = nil,
                rightHandCircuit: Bool? = nil) {
        self.ident = ident
        self.trueHeading = trueHeading
        self.threshold = threshold
        self.elevationFt = elevationFt
        self.toraM = toraM
        self.todaM = todaM
        self.asdaM = asdaM
        self.ldaM = ldaM
        self.rightHandCircuit = rightHandCircuit
    }

    /// Magnetic heading implied by the designator (07 → 70°).
    public var nominalMagneticHeading: Double? {
        let digits = ident.prefix { $0.isNumber }
        guard let n = Double(digits), n >= 1, n <= 36 else { return nil }
        return n * 10
    }
}

public struct Runway: Codable, Hashable, Sendable, Identifiable {
    public var id: String { designator }
    /// e.g. "07L/25R".
    public var designator: String
    public var lengthM: Double?
    public var widthM: Double?
    public var surface: RunwaySurface
    public var lighted: Bool
    /// Usually two ends; a one-way strip may have one.
    public var ends: [RunwayEnd]
    public var remarks: String?

    public init(designator: String, lengthM: Double? = nil, widthM: Double? = nil, surface: RunwaySurface = .unknown,
                lighted: Bool = false, ends: [RunwayEnd] = [], remarks: String? = nil) {
        self.designator = designator
        self.lengthM = lengthM
        self.widthM = widthM
        self.surface = surface
        self.lighted = lighted
        self.ends = ends
        self.remarks = remarks
    }
}

public enum FuelAvailability: String, Codable, CaseIterable, Sendable {
    case avgas100LL = "100LL", ul91 = "UL91", mogas = "MOGAS", jetA1 = "JET A-1"
}

public struct Airport: Identifiable, Codable, Hashable, Sendable {
    /// Stable identifier: ICAO code when available, else a source-specific id.
    public var id: String
    public var icao: String?
    /// IATA code, e.g. "BRU".
    public var iata: String?
    public var name: String
    /// Nearby town, e.g. "Grimbergen".
    public var city: String?
    public var country: String
    public var type: AirportType
    public var coordinate: Coordinate
    public var elevationFt: Double
    public var runways: [Runway]
    public var frequencies: [Frequency]
    public var fuel: [FuelAvailability]
    /// Prior permission required.
    public var ppr: Bool
    /// Customs / border (Schengen exits) available.
    public var customs: Bool
    public var openingHours: String?
    public var phone: String?
    public var website: String?
    /// Link to the official AIP AD 2 / VAC page.
    public var aipURL: String?
    /// Traffic circuit altitude in ft AMSL (Belgian VACs publish this).
    public var circuitAltitudeFt: Double?
    public var remarks: String?
    public var source: String?

    public init(id: String, icao: String? = nil, iata: String? = nil, name: String, city: String? = nil,
                country: String = "BE", type: AirportType, coordinate: Coordinate, elevationFt: Double,
                runways: [Runway] = [], frequencies: [Frequency] = [], fuel: [FuelAvailability] = [],
                ppr: Bool = false, customs: Bool = false, openingHours: String? = nil, phone: String? = nil,
                website: String? = nil, aipURL: String? = nil, circuitAltitudeFt: Double? = nil,
                remarks: String? = nil, source: String? = nil) {
        self.id = id
        self.icao = icao
        self.iata = iata
        self.name = name
        self.city = city
        self.country = country
        self.type = type
        self.coordinate = coordinate
        self.elevationFt = elevationFt
        self.runways = runways
        self.frequencies = frequencies
        self.fuel = fuel
        self.ppr = ppr
        self.customs = customs
        self.openingHours = openingHours
        self.phone = phone
        self.website = website
        self.aipURL = aipURL
        self.circuitAltitudeFt = circuitAltitudeFt
        self.remarks = remarks
        self.source = source
    }

    /// "EBAW" or the name when there is no ICAO code.
    public var displayIdent: String { icao ?? String(name.prefix(8)).uppercased() }

    public var longestRunwayM: Double? { runways.compactMap(\.lengthM).max() }

    public var hasPavedRunway: Bool { runways.contains { $0.surface.isPaved } }

    /// All runway ends, flattened.
    public var runwayEnds: [RunwayEnd] { runways.flatMap(\.ends) }

    /// The primary tower/AFIS/radio frequency for this aerodrome.
    public var primaryFrequency: Frequency? {
        let order: [FrequencyType] = [.tower, .afis, .radio, .unicom, .multicom, .approach, .information]
        for t in order { if let f = frequencies.first(where: { $0.type == t }) { return f } }
        return frequencies.first
    }
}
