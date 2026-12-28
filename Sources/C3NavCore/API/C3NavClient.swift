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
    /// For instances behind HTTP Basic authentication, such as staging instances.
    ///
    /// Sent only to the instance's host and its subdomains (e.g. its tile server), never
    /// to other hosts.
    public var credentials: Credentials?
    /// Shared by copies of the client.
    private let guestKeys = GuestKeys()

    public init(baseURL: URL, apiKey: String = "anonymous", credentials: Credentials? = nil, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.credentials = credentials
        self.session = session
    }

    /// A user name and password for HTTP Basic authentication.
    public struct Credentials: Hashable, Sendable {
        public var user: String
        public var password: String

        public init(user: String, password: String) {
            self.user = user
            self.password = password
        }

        /// The value of the `Authorization` header.
        public var authorizationHeader: String {
            "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
        }
    }

    // MARK: - Endpoints

    public func bounds() async throws -> MapRect {
        try await get(Path.bounds, as: BoundsResponse.self).bounds
    }

    public func settings() async throws -> MapSettings {
        try await get(Path.settings)
    }

    public func levels() async throws -> [Level] {
        try await get(Path.levels)
    }

    /// All locations and location groups. This is a big response (about 800 KB on 39C3,
    /// 90 KB compressed).
    public func locations() async throws -> LocationCatalog {
        try await get(Path.locations)
    }

    /// Everything c3nav says about a location, translated into the request's language.
    public func locationDetails(id: Int) async throws -> LocationDetails {
        try await get(Path.details(id))
    }

    /// How to convert GPS coordinates to map coordinates, or `nil` if the instance doesn't
    /// say or it's not supported; see ``MapProjection``.
    public func projection() async throws -> MapProjection? {
        do {
            return try await get(Path.projection, as: ProjectionResponse.self).projection
        } catch C3NavError.httpStatus(404, _) {
            // Versions of c3nav from before it had projections.
            return nil
        }
    }

    /// Fetches bounds, settings and levels in parallel.
    public func manifest() async throws -> MapManifest {
        async let bounds = self.bounds()
        async let settings = self.settings()
        async let levels = self.levels()
        return try await makeManifest(bounds: bounds, settings: settings, levels: levels)
    }

    /// Identifies the current map data. Changes whenever the c3nav editors publish map
    /// changes, which may change tiles.
    public func mapVersion() async throws -> String {
        struct Updates: Decodable { let lastMapUpdate: String }
        return try await get(Path.updates, as: Updates.self).lastMapUpdate
    }

    /// The kinds of ways with their own routing rules, e.g. stairs or elevators.
    public func wayTypes() async throws -> [WayType] {
        try await get(Path.wayTypes)
    }

    /// Asks c3nav for a route.
    ///
    /// - Parameter levels: The instance's levels, to show intermediate levels on the level
    ///   they're on top of; see ``MapManifest/levels``.
    /// - Throws: ``C3NavError/httpStatus(_:body:)`` with status 422 for endpoints or
    ///   options c3nav doesn't accept.
    public func route(
        from origin: RouteEndpoint,
        to destination: RouteEndpoint,
        options: RouteOptions = RouteOptions(),
        levels: [Level] = [],
        mapVersion: String? = nil
    ) async throws -> RouteResult {
        let data = try await post(Path.route, body: RouteRequest(origin: origin.wireID, destination: destination.wireID, optionsOverride: RouteRequest.Options(options)))
        return try Self.routeResult(from: data, origin: origin, destination: destination, levels: levels, mapVersion: mapVersion, computedAt: .now)
    }

    static func routeResult(from data: Data, origin: RouteEndpoint, destination: RouteEndpoint, levels: [Level], mapVersion: String?, computedAt: Date) throws -> RouteResult {
        let response = try decode(RouteResponse.self, from: data, path: Path.route)
        guard let result = response.result else {
            return .notFound(reason: response.error ?? String(localized: "No route was found.", bundle: .module))
        }
        return .found(Route(
            response: result,
            options: response.options ?? RouteOptions(),
            reportIssueURL: response.reportIssueUrl.flatMap { URL(string: $0) },
            origin: origin,
            destination: destination,
            levels: levels,
            mapVersion: mapVersion,
            computedAt: computedAt
        ))
    }

    struct RouteRequest: Encodable {
        let origin: RouteEndpoint.WireID
        let destination: RouteEndpoint.WireID
        let optionsOverride: Options

        struct Options: Encodable {
            let mode: RouteOptions.Mode
            let walkSpeed: RouteOptions.WalkSpeed
            // Access restrictions only matter for signed-in users.
            let restrictions = "normal"
            let wayTypes: [String: WayTypePreference]

            init(_ options: RouteOptions) {
                mode = options.mode
                walkSpeed = options.walkSpeed
                wayTypes = Dictionary(uniqueKeysWithValues: options.wayTypes.map { (String($0.key), $0.value) })
            }
        }
    }

    // MARK: - Positioning

    /// Asks c3nav where the device is, from the Wi-Fi access points and iBeacons it sees.
    ///
    /// c3nav finds a position from access points it knows the place of. With a single one,
    /// that's the access point's own position, on its level and without a precision. With
    /// more, it's between the strongest ones.
    ///
    /// Locating with iBeacons is experimental in c3nav: an instance only finds a position
    /// from them if its locator uses iBeacons and knows where the beacons are. Instances
    /// that collect measurements for their editors store what you send for signed-in
    /// users who allowed that.
    ///
    /// - Parameters:
    ///   - wifi: The access points the device sees. iOS only tells the connected one; Macs
    ///     can scan, see `C3NavWiFiScanner` in C3NavKit.
    ///   - ibeacons: The beacons the device sees; see ``IBeaconSightings`` for collecting
    ///     them over time.
    /// - Returns: The position, or `nil` if c3nav couldn't determine one.
    public func locate(wifi: [WiFiMeasurement] = [], ibeacons: [IBeaconMeasurement] = []) async throws -> C3NavPosition? {
        // Guests may only read with the `anonymous` key, and locating is a POST request.
        var client = self
        if apiKey == Self.anonymousKey {
            client.apiKey = try await guestKey()
        }
        let data = try await client.post(Path.locate, body: LocateRequest(wifiPeers: wifi, ibeaconPeers: ibeacons))
        return try Self.position(from: data)
    }

    static let anonymousKey = "anonymous"

    /// A key for guests that c3nav accepts for more than reading, bound to a new session.
    /// Fetched once and then reused: c3nav treats keys of expired sessions like new ones.
    private func guestKey() async throws -> String {
        if let key = await guestKeys.keys[baseURL] { return key }
        // c3nav rejects requests for a key that come with one.
        var request = URLRequest(url: url(for: Path.session))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Neither use nor replace a session the app may have with the instance.
        request.httpShouldHandleCookies = false
        guard let fetched = try await perform(request, ifNoneMatch: nil) else {
            throw C3NavError.invalidResponse
        }
        let key = try Self.decode(SessionResponse.self, from: fetched.data, path: Path.session).key
        await guestKeys.set(key, for: baseURL)
        return key
    }

    private actor GuestKeys {
        private(set) var keys: [URL: String] = [:]

        func set(_ key: String, for baseURL: URL) {
            keys[baseURL] = key
        }
    }

    struct SessionResponse: Decodable {
        let key: String
    }

    static func position(from data: Data) throws -> C3NavPosition? {
        let response = try decode(LocateResponse.self, from: data, path: Path.locate)
        guard var position = response.location else { return nil }
        position.precision = response.precision
        position.precisionY = response.precisionY
        position.precisionRotation = response.precisionRot
        position.precisionZ = response.precisionZ
        return position
    }

    struct LocateRequest: Encodable {
        // c3nav requires both lists.
        let wifiPeers: [WiFiMeasurement]
        let ibeaconPeers: [IBeaconMeasurement]
    }

    struct LocateResponse: Decodable {
        let location: C3NavPosition?
        let precision: Double?
        // Not sent by instances before 40C3's.
        let precisionY: Double?
        let precisionRot: Double?
        let precisionZ: Double?
    }

    // MARK: - Plumbing

    /// API paths, relative to `/api/v2/`.
    public enum Path {
        public static let bounds = "map/bounds/"
        public static let settings = "map/settings/"
        public static let levels = "mapdata/levels/"
        public static let locations = "map/locations/full/"
        public static let updates = "updates/fetch/"
        public static let wayTypes = "mapdata/waytypes/"
        public static let route = "routing/route/"
        public static let locate = "positioning/locate/"
        public static let projection = "map/projection/"
        public static let session = "auth/session/"

        public static func details(_ locationID: Int) -> String {
            "map/locations/\(locationID)/display/"
        }
    }

    struct BoundsResponse: Decodable {
        let bounds: MapRect
    }

    /// Sent with every request, so c3nav can tell where traffic comes from.
    public static let userAgent = "C3NavKit/0.1"

    /// A response body and its ETag.
    public struct Fetched: Sendable {
        public let data: Data
        public let etag: String?
    }

    /// Performs a GET request against `/api/v2/<path>`. With an `etag` from an earlier
    /// response, asks whether it changed, and returns `nil` if it didn't (HTTP 304).
    public func fetch(_ path: String, ifNoneMatch etag: String? = nil) async throws -> Fetched? {
        var request = URLRequest(url: url(for: path))
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await perform(request, ifNoneMatch: etag)
    }

    /// Performs a POST request with a JSON body against `/api/v2/<path>` and returns the
    /// response body.
    public func post(_ path: String, body: some Encodable) async throws -> Data {
        var request = URLRequest(url: url(for: path))
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = .sortedKeys
        request.httpBody = try encoder.encode(body)
        guard let fetched = try await perform(request, ifNoneMatch: nil) else {
            throw C3NavError.invalidResponse
        }
        return fetched.data
    }

    /// Fetches a tile image. With an `etag` from an earlier response, returns `nil` if the
    /// tile didn't change (HTTP 304).
    public func fetchTile(at url: URL, ifNoneMatch etag: String? = nil) async throws -> Fetched? {
        try await perform(URLRequest(url: url), ifNoneMatch: etag)
    }

    private func perform(_ request: URLRequest, ifNoneMatch etag: String?) async throws -> Fetched? {
        var request = request
        // C3NavStore is the cache; URLCache mustn't answer conditional requests itself.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let credentials, let url = request.url, sendsCredentials(to: url) {
            request.setValue(credentials.authorizationHeader, forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw C3NavError.invalidResponse
        }
        if http.statusCode == 304 {
            return nil
        }
        guard (200..<300).contains(http.statusCode) else {
            throw C3NavError.httpStatus(http.statusCode, body: String(data: data, encoding: .utf8))
        }
        return Fetched(data: data, etag: http.value(forHTTPHeaderField: "ETag"))
    }

    /// Performs a GET request against `/api/v2/<path>` and decodes the JSON response.
    public func get<Response: Decodable>(_ path: String, as type: Response.Type = Response.self) async throws -> Response {
        guard let fetched = try await fetch(path) else {
            throw C3NavError.invalidResponse
        }
        return try Self.decode(Response.self, from: fetched.data, path: path)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data, path: String) throws -> T {
        do {
            return try makeDecoder().decode(T.self, from: data)
        } catch {
            throw C3NavError.decoding(path: path, underlying: error)
        }
    }

    func makeManifest(bounds: MapRect, settings: MapSettings, levels: [Level]) -> MapManifest {
        MapManifest(
            bounds: bounds,
            settings: settings,
            levels: levels,
            tileServer: settings.tileServer ?? baseURL.appending(path: "map/")
        )
    }

    /// Whether `url` is on the instance's host or one of its subdomains, over the same scheme.
    func sendsCredentials(to url: URL) -> Bool {
        guard url.scheme == baseURL.scheme,
              let host = url.host()?.lowercased(),
              let instanceHost = baseURL.host()?.lowercased()
        else { return false }
        return host == instanceHost || host.hasSuffix("." + instanceHost)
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
            String(localized: "The server sent an invalid response.", bundle: .module)
        case .httpStatus(let status, _):
            String(localized: "The server responded with HTTP \(status).", bundle: .module)
        case .decoding(let path, let underlying):
            String(localized: "Couldn't read the response from \(path): \(underlying.localizedDescription)", bundle: .module)
        }
    }
}
