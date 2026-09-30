import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A minimal client for the c3nav v2 API.
///
/// API docs are served by every instance at `/api/v2/`, e.g. https://39c3.c3nav.de/api/v2/.
public struct C3NavClient: Sendable {
    /// Root URL of the c3nav instance, e.g. `https://39c3.c3nav.de`.
    public var baseURL: URL
    /// Sent as `X-API-Key`. `anonymous` grants guest access.
    public var apiKey: String
    public var session: URLSession

    public init(baseURL: URL, apiKey: String = "anonymous", session: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.session = session
    }

    // MARK: - Endpoints

    public func bounds() async throws -> MapRect {
        struct Response: Decodable { let bounds: MapRect }
        return try await get("map/bounds/", as: Response.self).bounds
    }

    public func settings() async throws -> MapSettings {
        try await get("map/settings/")
    }

    public func levels() async throws -> [Level] {
        try await get("mapdata/levels/")
    }

    /// All locations and location groups. This is a big response (about 800 KB on 39C3).
    public func locations() async throws -> LocationCatalog {
        try await get("map/locations/full/")
    }

    /// Fetches bounds, settings and levels in parallel.
    public func manifest() async throws -> MapManifest {
        async let bounds = self.bounds()
        async let settings = self.settings()
        async let levels = self.levels()
        let resolvedSettings = try await settings
        return try await MapManifest(
            bounds: bounds,
            settings: resolvedSettings,
            levels: levels,
            tileServer: resolvedSettings.tileServer ?? baseURL.appending(path: "map/")
        )
    }

    // MARK: - Plumbing

    /// Performs a GET request against `/api/v2/<path>` and decodes the JSON response.
    public func get<Response: Decodable>(_ path: String, as type: Response.Type = Response.self) async throws -> Response {
        var request = URLRequest(url: url(for: path))
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw C3NavError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw C3NavError.httpStatus(http.statusCode, body: String(data: data, encoding: .utf8))
        }
        do {
            return try Self.makeDecoder().decode(Response.self, from: data)
        } catch {
            throw C3NavError.decoding(path: path, underlying: error)
        }
    }

    func url(for path: String) -> URL {
        baseURL.appending(path: "api/v2/").appending(path: path)
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

public enum C3NavError: Error, Sendable, LocalizedError {
    case invalidResponse
    case httpStatus(Int, body: String?)
    case decoding(path: String, underlying: any Error)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            "The server sent an invalid response."
        case .httpStatus(let status, _):
            "The server responded with HTTP \(status)."
        case .decoding(let path, let underlying):
            "Couldn't read the response from \(path): \(underlying.localizedDescription)"
        }
    }
}
