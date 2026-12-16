import Foundation
import SkyCore

/// One source of aeronautical data that the repository merges with the others:
/// the bundled seed, an openAIP download, a user-imported OpenAir/GeoJSON file,
/// or temporary areas derived from NOTAMs.
///
/// ## Precedence
/// Layers are applied in `kind` order (`seed` → `openAIP` → `userImport` → `notam` →
/// `custom`), and within a kind by `installedAt` (oldest first). A later layer wins:
/// * **Same id** — the earlier item is replaced (as in `AviationDatabase.merging`).
/// * **Airports** — an airport with the same ICAO code replaces the earlier one even when
///   the ids differ.
/// * **Navaids** — same ident within 10 NM of each other (from different layers).
/// * **Reporting points** — same ident, same aerodrome (when both name one) and within 3 NM.
/// * **Obstacles** — within 0.03 NM (≈ 55 m) of each other.
/// * **Airspaces of an approximate layer** (the seed) are hidden by a later
///   non-approximate layer according to that layer's `seedAirspacePolicy`:
///   - `.matching`: hidden when the real layer has an airspace of the same type family
///     (CTR/MIL CTR, ATZ/MATZ, TMA/CTA, otherwise the same type) whose folded name equals
///     the seed name without "(approx.)", **or** whose area coincides (each one's centroid
///     lies inside the other).
///   - `.coveredCountries`: in addition, every approximate airspace whose `country` is in
///     `coveredCountries` is hidden — provided the real layer itself contains at least one
///     airspace of that country (an openAIP download that skipped airspaces hides nothing).
///   - `.none`: hides nothing (NOTAM layers never hide published airspace).
public struct AviationDataLayer: Identifiable, Codable, Hashable, Sendable {
    /// What kind of source the layer is. The raw value order is the default precedence.
    public enum Kind: String, Codable, CaseIterable, Sendable, Comparable {
        case seed, openAIP, userImport, notam, custom

        /// Lower values are applied first (and so are overridden by higher ones).
        public var precedence: Int {
            switch self {
            case .seed: 0
            case .openAIP: 1
            case .userImport: 2
            case .notam: 3
            case .custom: 4
            }
        }

        public static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.precedence < rhs.precedence }

        /// English display name.
        public var displayName: String {
            switch self {
            case .seed: "Bundled seed data"
            case .openAIP: "openAIP"
            case .userImport: "Imported file"
            case .notam: "NOTAM areas"
            case .custom: "Custom"
            }
        }

        /// Whether data of this kind follows the AIRAC cycle (freshness is judged by cycle).
        public var followsAIRAC: Bool { self == .openAIP || self == .seed }
    }

    /// How a non-approximate layer hides airspaces of approximate (seed) layers.
    public enum SeedAirspacePolicy: String, Codable, CaseIterable, Sendable {
        case none
        case matching
        case coveredCountries
    }

    public var id: String
    public var kind: Kind
    /// Display name, e.g. "openAIP Belgium", "Club OpenAir file".
    public var name: String
    public var database: AviationDatabase
    /// When the data was downloaded or imported.
    public var downloadedAt: Date?
    /// AIRAC cycle ident ("2613") the data is valid for, or the cycle in force when it was
    /// downloaded when the source has no cycle of its own (openAIP).
    public var airacCycle: String?
    /// True for unverified data (the bundled seed). Approximate airspaces can be hidden by real data.
    public var isApproximate: Bool
    public var isEnabled: Bool
    public var seedAirspacePolicy: SeedAirspacePolicy
    /// ISO country codes the layer covers ("BE", "LU"), used by `.coveredCountries`.
    public var coveredCountries: [String]
    /// When the layer was added to the store (orders layers of the same kind).
    public var installedAt: Date
    /// Free text: provenance, licence, file name.
    public var notes: String?

    public init(id: String, kind: Kind, name: String, database: AviationDatabase, downloadedAt: Date? = nil,
                airacCycle: String? = nil, isApproximate: Bool = false, isEnabled: Bool = true,
                seedAirspacePolicy: SeedAirspacePolicy? = nil, coveredCountries: [String] = [],
                installedAt: Date = Date(), notes: String? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.database = database
        self.downloadedAt = downloadedAt
        self.airacCycle = airacCycle ?? database.airacCycle
        self.isApproximate = isApproximate
        self.isEnabled = isEnabled
        self.seedAirspacePolicy = seedAirspacePolicy ?? Self.defaultPolicy(for: kind, isApproximate: isApproximate)
        self.coveredCountries = coveredCountries.map { $0.uppercased() }
        self.installedAt = installedAt
        self.notes = notes ?? database.provenance
    }

    /// `.coveredCountries` for openAIP, `.matching` for imports and custom layers, `.none` for
    /// NOTAM areas and approximate layers.
    public static func defaultPolicy(for kind: Kind, isApproximate: Bool) -> SeedAirspacePolicy {
        if isApproximate { return .none }
        switch kind {
        case .openAIP: return .coveredCountries
        case .userImport, .custom: return .matching
        case .seed, .notam: return .none
        }
    }

    /// Metadata without the data itself — cheap to pass to the UI.
    public var summary: Summary { Summary(self) }

    /// Layer metadata and item counts.
    public struct Summary: Identifiable, Hashable, Sendable {
        public var id: String
        public var kind: Kind
        public var name: String
        public var downloadedAt: Date?
        public var airacCycle: String?
        public var isApproximate: Bool
        public var isEnabled: Bool
        public var installedAt: Date
        public var airportCount: Int
        public var navaidCount: Int
        public var airspaceCount: Int
        public var reportingPointCount: Int
        public var obstacleCount: Int
        public var notes: String?

        public init(_ layer: AviationDataLayer) {
            id = layer.id
            kind = layer.kind
            name = layer.name
            downloadedAt = layer.downloadedAt
            airacCycle = layer.airacCycle
            isApproximate = layer.isApproximate
            isEnabled = layer.isEnabled
            installedAt = layer.installedAt
            airportCount = layer.database.airports.count
            navaidCount = layer.database.navaids.count
            airspaceCount = layer.database.airspaces.count
            reportingPointCount = layer.database.reportingPoints.count
            obstacleCount = layer.database.obstacles.count
            notes = layer.notes
        }

        /// Total number of items.
        public var itemCount: Int { airportCount + navaidCount + airspaceCount + reportingPointCount + obstacleCount }

        /// "42 aerodromes · 11 navaids · 16 airspaces".
        public var countsText: String {
            var parts: [String] = []
            func add(_ n: Int, _ singular: String, _ plural: String) {
                if n > 0 { parts.append("\(n) \(n == 1 ? singular : plural)") }
            }
            add(airportCount, "aerodrome", "aerodromes")
            add(navaidCount, "navaid", "navaids")
            add(airspaceCount, "airspace", "airspaces")
            add(reportingPointCount, "reporting point", "reporting points")
            add(obstacleCount, "obstacle", "obstacles")
            return parts.isEmpty ? "Empty" : parts.joined(separator: " · ")
        }
    }

    /// Freshness of this layer at `date`.
    public func freshness(at date: Date = Date(), notamMaximumAge: TimeInterval = AviationDataFreshness.defaultNotamMaximumAge)
        -> AviationDataFreshness {
        AviationDataFreshness(layer: self, at: date, notamMaximumAge: notamMaximumAge)
    }
}

extension AviationDataLayer {
    enum CodingKeys: String, CodingKey {
        case id, kind, name, database, downloadedAt, airacCycle, isApproximate, isEnabled, seedAirspacePolicy
        case coveredCountries, installedAt, notes
    }

    /// Lenient decoding so layers saved by older app versions still load: only `id` and
    /// `database` are required.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let database = try c.decode(AviationDatabase.self, forKey: .database)
        let kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .custom
        let approximate = (try? c.decode(Bool.self, forKey: .isApproximate)) ?? false
        self.init(id: id, kind: kind,
                  name: (try? c.decode(String.self, forKey: .name)) ?? id,
                  database: database,
                  downloadedAt: try? c.decode(Date.self, forKey: .downloadedAt),
                  airacCycle: try? c.decode(String.self, forKey: .airacCycle),
                  isApproximate: approximate,
                  isEnabled: (try? c.decode(Bool.self, forKey: .isEnabled)) ?? true,
                  seedAirspacePolicy: try? c.decode(SeedAirspacePolicy.self, forKey: .seedAirspacePolicy),
                  coveredCountries: (try? c.decode([String].self, forKey: .coveredCountries)) ?? [],
                  installedAt: (try? c.decode(Date.self, forKey: .installedAt)) ?? Date(timeIntervalSince1970: 0),
                  notes: try? c.decode(String.self, forKey: .notes))
    }
}
