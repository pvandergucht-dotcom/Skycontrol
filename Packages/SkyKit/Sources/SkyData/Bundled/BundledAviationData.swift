import Foundation
import SkyCore

/// The dataset shipped inside the app: approximate Belgian & Luxembourg aerodromes, navaids
/// and synthetic airspace (`belgium.json`) plus region information (`belgium-info.json`).
///
/// **Approximate data — not for navigation.** The seed was compiled from secondary sources
/// without verification against the current AIRAC cycle; airspace shapes are synthetic. It is
/// meant for planning practice and demos until openAIP or official data is loaded, which then
/// hides the seed airspaces (see `AviationDataLayer`).
public struct BundledAviationData: Sendable {
    /// Errors loading the bundled resources.
    public enum LoadError: Error, Hashable, Sendable, CustomStringConvertible {
        /// The resource file is not in the bundle.
        case missingResource(String)
        /// The file exists but could not be decoded.
        case decodingFailed(resource: String, detail: String)

        public var description: String {
            switch self {
            case .missingResource(let name): "Bundled resource \(name) is missing"
            case .decodingFailed(let name, let detail): "Bundled resource \(name) could not be read: \(detail)"
            }
        }
    }

    /// Resource names (without the `.json` extension).
    public static let databaseResourceName = "belgium"
    public static let regionInfoResourceName = "belgium-info"
    /// Id of the seed layer in `AviationDataStore`.
    public static let seedLayerID = "seed-belgium"

    public var database: AviationDatabase
    public var regionInfo: AviationRegionInfo
    /// Always true for the bundled dataset.
    public var isApproximateSeed: Bool { true }

    public init(database: AviationDatabase, regionInfo: AviationRegionInfo) {
        self.database = database
        self.regionInfo = regionInfo
    }

    /// Loads both bundled files.
    public static func load() throws(LoadError) -> BundledAviationData {
        BundledAviationData(database: try loadDatabase(), regionInfo: try loadRegionInfo())
    }

    /// Decodes `belgium.json` into an `AviationDatabase`.
    public static func loadDatabase() throws(LoadError) -> AviationDatabase {
        let data = try resourceData(databaseResourceName)
        do {
            return try JSONDecoder().decode(AviationDatabase.self, from: data)
        } catch {
            throw .decodingFailed(resource: databaseResourceName + ".json", detail: Self.describe(error))
        }
    }

    /// Decodes `belgium-info.json`; the result has `isApproximateSeed == true`.
    public static func loadRegionInfo() throws(LoadError) -> AviationRegionInfo {
        let data = try resourceData(regionInfoResourceName)
        do {
            var info = try JSONDecoder().decode(AviationRegionInfo.self, from: data)
            info.isApproximateSeed = true
            return info
        } catch {
            throw .decodingFailed(resource: regionInfoResourceName + ".json", detail: Self.describe(error))
        }
    }

    /// The seed as a repository layer (kind `.seed`, approximate, covering BE and LU).
    public var seedLayer: AviationDataLayer {
        AviationDataLayer(id: Self.seedLayerID, kind: .seed, name: "Belgium seed (approximate)", database: database,
                          downloadedAt: nil, airacCycle: nil, isApproximate: true, seedAirspacePolicy: AviationDataLayer.SeedAirspacePolicy.none,
                          coveredCountries: ["BE", "LU"], installedAt: Date(timeIntervalSince1970: 0),
                          notes: database.provenance)
    }

    // MARK: - Internals

    static func resourceData(_ name: String) throws(LoadError) -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
            throw .missingResource(name + ".json")
        }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw .missingResource(name + ".json")
        }
    }

    static func describe(_ error: any Error) -> String {
        guard let e = error as? DecodingError else { return String(describing: error) }
        func path(_ ctx: DecodingError.Context) -> String {
            ctx.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        }
        switch e {
        case .keyNotFound(let key, let ctx): return "missing key \"\(key.stringValue)\" at \(path(ctx))"
        case .typeMismatch(_, let ctx): return "type mismatch at \(path(ctx)): \(ctx.debugDescription)"
        case .valueNotFound(_, let ctx): return "missing value at \(path(ctx))"
        case .dataCorrupted(let ctx): return "corrupt data at \(path(ctx)): \(ctx.debugDescription)"
        @unknown default: return String(describing: e)
        }
    }
}
