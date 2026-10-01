import C3NavCore
import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import UniformTypeIdentifiers

/// A fake c3nav instance for tests: serves JSON with ETags, answers conditional requests
/// with 304, records requests, and can go offline.
///
/// Each server has its own host, so tests using different servers can run in parallel.
public final class FakeC3NavServer: Sendable {
    public struct Response: Sendable {
        public var body: Data
        public var etag: String
    }

    private struct State {
        var isOffline = false
        var responses: [String: Response] = [:]
        var tiles: [String: Response] = [:]
        var defaultTile = Response(body: Fixtures.png(gray: 128), etag: "\"tile-1\"")
        var requests: [URLRequest] = []
    }

    public let baseURL: URL
    private let state = Mutex(State())

    public init() {
        baseURL = URL(string: "https://instance-\(UUID().uuidString.lowercased()).test")!
        state.withLock { state in
            for (path, json) in Fixtures.responses {
                state.responses[path] = Response(body: Data(json.utf8), etag: "\"\(path)-1\"")
            }
        }
        FakeURLProtocol.servers.withLock { $0[baseURL.host()!] = self }
    }

    deinit {
        let host = baseURL.host()!
        FakeURLProtocol.servers.withLock { _ = $0.removeValue(forKey: host) }
    }

    public var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    public var client: C3NavClient {
        C3NavClient(baseURL: baseURL, session: session)
    }

    public var isOffline: Bool {
        get { state.withLock { $0.isOffline } }
        set { state.withLock { $0.isOffline = newValue } }
    }

    /// Replaces the response for an API path (relative to `/api/v2/`).
    public func setResponse(_ json: String, etag: String, for path: String) {
        state.withLock { $0.responses[path] = Response(body: Data(json.utf8), etag: etag) }
    }

    /// Replaces the image for a tile path, e.g. `/map/1/0/0/-1.png`.
    public func setTile(_ data: Data, etag: String, for path: String) {
        state.withLock { $0.tiles[path] = Response(body: data, etag: etag) }
    }

    /// Replaces the image of every tile without its own.
    public func setDefaultTile(_ data: Data, etag: String) {
        state.withLock { $0.defaultTile = Response(body: data, etag: etag) }
    }

    /// Tile requests received so far.
    public var tileRequests: [URLRequest] {
        requests.filter { $0.url!.path().hasPrefix("/map/") }
    }

    /// Requests received so far, oldest first.
    public var requests: [URLRequest] {
        state.withLock { $0.requests }
    }

    fileprivate func respond(to request: URLRequest) throws -> (status: Int, headers: [String: String], body: Data) {
        try state.withLock { state in
            state.requests.append(request)
            guard !state.isOffline else { throw URLError(.notConnectedToInternet) }
            let urlPath = request.url!.path()
            let response: Response
            if urlPath.hasPrefix("/map/") {
                response = state.tiles[urlPath] ?? state.defaultTile
            } else if let api = state.responses[urlPath.replacingOccurrences(of: "/api/v2/", with: "")] {
                response = api
            } else {
                return (404, [:], Data())
            }
            if request.value(forHTTPHeaderField: "If-None-Match") == response.etag {
                return (304, ["ETag": response.etag], Data())
            }
            return (200, ["ETag": response.etag, "Content-Type": "application/json"], response.body)
        }
    }
}

/// Routes requests to the ``FakeC3NavServer`` for their host.
final class FakeURLProtocol: URLProtocol {
    static let servers = Mutex<[String: FakeC3NavServer]>([:])

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host()?.hasSuffix(".test") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let host = request.url?.host(), let server = Self.servers.withLock({ $0[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        do {
            let (status, headers, body) = try server.respond(to: request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

/// Small but realistic API responses.
public enum Fixtures {
    /// The details of "Gate H2" (ID 631) on 39C3, geometry left out.
    public static let poiDetails = #"{"id": 631, "level": 1, "space": null, "external_url": null, "display": [["Type", "Point of Interest"], ["ID", "631"], ["Slug", "gate-h2"], ["Space", {"id": 500, "slug": "outside-north", "title": "Outside North", "can_search": true}], ["Point Groups", [{"id": 786, "slug": "gate", "title": "Gate", "can_search": true}]], ["Grid Square", "B8"], ["Title (English)", "Gate H2: Delivery West/Hall H"], ["Title (German)", "Tor H2: Anlieferung West/Halle H"], ["Access Restriction", null], ["searchable", "Yes"], ["can describe", "Yes"], ["icon", "door_front"]], "geometry": null, "editor_url": null}"#

    /// A 4 × 4 px PNG in one shade of grey.
    public static func png(gray: UInt8) -> Data {
        let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: CGFloat(gray) / 255, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    public static let responses: [String: String] = [
        C3NavClient.Path.bounds: #"{"bounds": [[0, 0], [1200, 1200]]}"#,
        C3NavClient.Path.settings: """
            {"initial_bounds": [[0, 0], [300, 150]], "initial_level": 1, "grid": null, "tile_server": null}
            """,
        C3NavClient.Path.levels: """
            [
              {"id": 1, "slug": "level-0", "title": "Level 0", "short_label": "0", "level_index": "0", "on_top_of": null, "base_altitude": 0},
              {"id": 2, "slug": "level-1", "title": "Level 1", "short_label": "1", "level_index": "1", "on_top_of": null, "base_altitude": 5}
            ]
            """,
        C3NavClient.Path.locations: """
            [
              {"locationtype": "poi", "id": 10, "slug": "bar", "effective_slug": "bar", "title": "Bar", "subtitle": "Bar, Level 0",
               "effective_icon": "local_bar", "effective_label_settings": {"min_zoom": 1, "max_zoom": 10, "font_size": 16},
               "label_override": null, "groups": [], "point": [1, 100, 80], "add_search": "Kneipe", "can_search": true},
              {"locationtype": "poi", "id": 11, "slug": "stage", "effective_slug": "stage", "title": "Stage", "subtitle": "Stage, Level 1",
               "effective_icon": "music_note", "effective_label_settings": {"min_zoom": 1, "max_zoom": 10, "font_size": 16},
               "label_override": null, "groups": [], "point": [2, 200, 100], "add_search": "Bühne", "can_search": true}
            ]
            """,
        C3NavClient.Path.updates: #"{"last_site_update": 1, "last_map_update": "map-1"}"#,
    ]
}
