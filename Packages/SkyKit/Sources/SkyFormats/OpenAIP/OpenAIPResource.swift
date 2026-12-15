import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The openAIP core API v1 collections SkyControl downloads.
///
/// Endpoint shape (as documented by openAIP at the time of writing — verify against
/// https://docs.openaip.net if requests start failing):
/// `GET https://api.core.openaip.net/api/{resource}?country=BE&page=1&limit=1000`
/// with the API key in the `x-openaip-api-key` header. Responses are paged:
/// `{ "limit", "totalCount", "totalPages", "page", "items": [...] }`.
public enum OpenAIPResource: String, Codable, CaseIterable, Sendable, Identifiable {
    case airports
    case airspaces
    case navaids
    case reportingPoints = "reporting-points"
    case obstacles

    public var id: String { rawValue }

    /// Path component of the endpoint.
    public var path: String { rawValue }

    /// English display name.
    public var displayName: String {
        switch self {
        case .airports: return "Aerodromes"
        case .airspaces: return "Airspaces"
        case .navaids: return "Navaids"
        case .reportingPoints: return "Reporting points"
        case .obstacles: return "Obstacles"
        }
    }

    /// Default API root.
    public static let defaultBaseURLString = "https://api.core.openaip.net/api"
    /// Header that carries the API key.
    public static let apiKeyHeader = "x-openaip-api-key"
    /// Largest page size the API is known to accept (1000 — unverified upper bound).
    public static let maximumPageSize = 1000

    /// URL of one page, e.g. `…/api/airports?country=BE&page=1&limit=1000`. Nil when `baseURL` is malformed.
    public func url(country: String = "BE", page: Int = 1, limit: Int = OpenAIPResource.maximumPageSize,
                    baseURL: String = OpenAIPResource.defaultBaseURLString) -> URL? {
        let base = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard var components = URLComponents(string: base + "/" + path) else { return nil }
        components.queryItems = [
            URLQueryItem(name: "country", value: country.uppercased()),
            URLQueryItem(name: "page", value: String(max(1, page))),
            URLQueryItem(name: "limit", value: String(min(max(1, limit), OpenAIPResource.maximumPageSize))),
        ]
        return components.url
    }

    /// A ready-to-send GET request with the API key header and JSON accept header.
    public func request(apiKey: String, country: String = "BE", page: Int = 1,
                        limit: Int = OpenAIPResource.maximumPageSize,
                        baseURL: String = OpenAIPResource.defaultBaseURLString,
                        timeout: TimeInterval = 30) -> URLRequest? {
        guard let url = url(country: country, page: page, limit: limit, baseURL: baseURL) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: OpenAIPResource.apiKeyHeader)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}
