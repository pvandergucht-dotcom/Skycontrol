import Foundation
import SkyCore

/// Region-wide reference information for the app's home region (Belgium & Luxembourg):
/// FIR, transition altitude, FIS and emergency frequencies, official links and a short
/// rules summary. Loaded from the bundled `belgium-info.json` by `BundledAviationData`.
///
/// The bundled values are a **seed**: they were compiled without verification against the
/// current AIP (see `isApproximateSeed`). Always check the official AIP Belgium & Luxembourg.
public struct AviationRegionInfo: Codable, Hashable, Sendable {
    /// A flight information service frequency of the region.
    public struct FISFrequency: Codable, Hashable, Sendable, Identifiable {
        public var mhz: Double
        public var type: FrequencyType
        /// Call-sign, e.g. "Brussels Information".
        public var name: String

        public init(mhz: Double, type: FrequencyType = .information, name: String) {
            self.mhz = mhz
            self.type = type
            self.name = name
        }

        public var id: String { frequency.id }
        /// As a SkyCore `Frequency`.
        public var frequency: Frequency { Frequency(mhz: mhz, type: type, name: name) }
        /// "Brussels Information 126.900".
        public var displayText: String { "\(name) \(frequency.formatted)" }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            mhz = try c.decode(Double.self, forKey: .mhz)
            name = (try? c.decode(String.self, forKey: .name)) ?? ""
            let raw = (try? c.decode(String.self, forKey: .type)) ?? FrequencyType.information.rawValue
            type = FrequencyType(rawValue: raw) ?? .information
        }
    }

    /// A link to an official or useful source.
    public struct Link: Codable, Hashable, Sendable, Identifiable {
        /// Link grouping for the app's "Official sources" screen.
        public enum Category: String, Codable, CaseIterable, Sendable {
            case aip, weather, notam, authority, flightplan, other

            /// English section title.
            public var title: String {
                switch self {
                case .aip: "AIP"
                case .weather: "Weather"
                case .notam: "NOTAM"
                case .authority: "Authorities"
                case .flightplan: "Flight plans"
                case .other: "Other"
                }
            }
        }

        public var title: String
        /// The address as text (kept as given; see `url`).
        public var urlString: String
        public var category: Category

        public init(title: String, urlString: String, category: Category = .other) {
            self.title = title
            self.urlString = urlString
            self.category = category
        }

        public var id: String { urlString + "|" + title }
        /// Parsed URL; nil when the text is not a valid absolute URL.
        public var url: URL? {
            guard let u = URL(string: urlString), u.scheme != nil else { return nil }
            return u
        }

        enum CodingKeys: String, CodingKey { case title, urlString = "url", category }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            title = (try? c.decode(String.self, forKey: .title)) ?? ""
            urlString = (try? c.decode(String.self, forKey: .urlString)) ?? ""
            let raw = (try? c.decode(String.self, forKey: .category)) ?? "other"
            category = Category(rawValue: raw.lowercased()) ?? .other
        }
    }

    /// One entry of the rules quick-reference.
    public struct Rule: Codable, Hashable, Sendable, Identifiable {
        public var title: String
        public var body: String
        public init(title: String, body: String) { self.title = title; self.body = body }
        public var id: String { title }
    }

    /// "Belgium & Luxembourg".
    public var region: String
    /// FIR ICAO code, e.g. "EBBU".
    public var fir: String
    /// Transition altitude in ft AMSL (4500 ft in the Brussels FIR).
    public var transitionAltitudeFt: Double
    /// VHF emergency frequency, MHz (121.5).
    public var emergencyFrequencyMHz: Double
    public var fisFrequencies: [FISFrequency]
    public var links: [Link]
    public var rules: [Rule]
    /// True for the bundled, unverified seed. Not stored in the JSON; set by the loader.
    public var isApproximateSeed: Bool

    public init(region: String, fir: String, transitionAltitudeFt: Double = 4500, emergencyFrequencyMHz: Double = 121.5,
                fisFrequencies: [FISFrequency] = [], links: [Link] = [], rules: [Rule] = [], isApproximateSeed: Bool = false) {
        self.region = region
        self.fir = fir
        self.transitionAltitudeFt = transitionAltitudeFt
        self.emergencyFrequencyMHz = emergencyFrequencyMHz
        self.fisFrequencies = fisFrequencies
        self.links = links
        self.rules = rules
        self.isApproximateSeed = isApproximateSeed
    }

    enum CodingKeys: String, CodingKey {
        case region, fir, transitionAltitudeFt, emergencyFrequencyMHz, fisFrequencies, links, rules, isApproximateSeed
    }

    /// Lenient decoding: only `fir` is required; other keys fall back to Brussels FIR defaults.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fir = try c.decode(String.self, forKey: .fir)
        region = (try? c.decode(String.self, forKey: .region)) ?? fir
        transitionAltitudeFt = (try? c.decode(Double.self, forKey: .transitionAltitudeFt)) ?? 4500
        emergencyFrequencyMHz = (try? c.decode(Double.self, forKey: .emergencyFrequencyMHz)) ?? 121.5
        fisFrequencies = (try? c.decode([FISFrequency].self, forKey: .fisFrequencies)) ?? []
        links = (try? c.decode([Link].self, forKey: .links)) ?? []
        rules = (try? c.decode([Rule].self, forKey: .rules)) ?? []
        isApproximateSeed = (try? c.decode(Bool.self, forKey: .isApproximateSeed)) ?? false
    }

    /// The emergency frequency as a SkyCore `Frequency` ("Emergency 121.500").
    public var emergencyFrequency: Frequency {
        Frequency(mhz: emergencyFrequencyMHz, type: .emergency, name: "Emergency")
    }

    /// The first FIS frequency (Brussels Information), if any.
    public var primaryFISFrequency: Frequency? { fisFrequencies.first?.frequency }

    /// Links of one category, in file order.
    public func links(in category: Link.Category) -> [Link] { links.filter { $0.category == category } }

    /// Categories that have at least one link, in `Category.allCases` order.
    public var linkCategories: [Link.Category] {
        Link.Category.allCases.filter { cat in links.contains { $0.category == cat } }
    }

    /// "TA 4500 ft".
    public var transitionAltitudeText: String { "TA \(Int(transitionAltitudeFt.rounded())) ft" }
}
