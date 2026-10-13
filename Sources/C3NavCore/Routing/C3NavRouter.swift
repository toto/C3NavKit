import Foundation

/// Computes routes, keeping them in a ``C3NavStore`` so they can be shown again offline.
///
/// When c3nav can't be reached, a route computed earlier with the same endpoints and
/// options for the same map version is returned, with ``Route/isCached`` set.
public struct C3NavRouter: Sendable {
    public let client: C3NavClient
    /// Where routes and way types are kept; `nil` to always ask c3nav.
    public let store: C3NavStore?
    /// How many routes are kept.
    public var cacheLimit = 100
    /// Pauses before asking again when c3nav's routing is temporarily unavailable (HTTP
    /// 502, 503 or 504), which happens now and then, e.g. after a quiet while.
    public var retryDelays: [Duration] = [.milliseconds(500), .milliseconds(1500)]

    public init(client: C3NavClient, store: C3NavStore?) {
        self.client = client
        self.store = store
    }

    /// Computes a route; see ``C3NavClient/route(from:to:options:levels:mapVersion:)``.
    ///
    /// - Parameter mapVersion: The current (or last known) map version, so routes for an
    ///   older map aren't shown.
    public func route(
        from origin: RouteEndpoint,
        to destination: RouteEndpoint,
        options: RouteOptions = RouteOptions(),
        levels: [Level] = [],
        mapVersion: String? = nil
    ) async throws -> RouteResult {
        let key = Self.cacheKey(origin: origin, destination: destination, options: options, mapVersion: mapVersion)
        let data: Data
        do {
            data = try await post(C3NavClient.RouteRequest(
                origin: origin.wireID,
                destination: destination.wireID,
                optionsOverride: C3NavClient.RouteRequest.Options(options)
            ))
        } catch {
            guard Self.isConnectivityError(error), let stored = await store?.response(for: key) else { throw error }
            guard case .found(var route) = try C3NavClient.routeResult(from: stored.data, origin: origin, destination: destination, levels: levels, mapVersion: mapVersion, computedAt: stored.storedAt) else {
                throw error
            }
            route.isCached = true
            return .found(route)
        }

        let result = try C3NavClient.routeResult(from: data, origin: origin, destination: destination, levels: levels, mapVersion: mapVersion, computedAt: .now)
        if case .found = result, let store {
            try? await store.store(data, etag: nil, for: key)
            try? await store.pruneResponses(withPrefix: Self.cacheKeyPrefix, keeping: cacheLimit)
        }
        return result
    }

    /// Posts a route request, retrying while routing is temporarily unavailable.
    private func post(_ request: C3NavClient.RouteRequest) async throws -> Data {
        var delays = retryDelays[...]
        while true {
            do {
                return try await client.post(C3NavClient.Path.route, body: request)
            } catch C3NavError.httpStatus(let status, let body) where Self.temporaryStatuses.contains(status) {
                guard let delay = delays.popFirst() else { throw C3NavError.httpStatus(status, body: body) }
                try await Task.sleep(for: delay)
            }
        }
    }

    /// Gateway errors: c3nav's routing didn't answer, rather than refused.
    static let temporaryStatuses: Set<Int> = [502, 503, 504]

    /// The instance's way types: stored ones, refreshed if they changed. Stored ones
    /// offline.
    public func wayTypes() async throws -> [WayType] {
        guard let store else { return try await client.wayTypes() }
        let cache = C3NavCache(client: client, store: store)
        do {
            if let fresh = try await cache.refreshedWayTypes() {
                return fresh
            }
        } catch {
            if let cached = await cache.cachedWayTypes() {
                return cached
            }
            throw error
        }
        if let cached = await cache.cachedWayTypes() {
            return cached
        }
        return try await client.wayTypes()
    }

    static let cacheKeyPrefix = "route?"

    static func cacheKey(origin: RouteEndpoint, destination: RouteEndpoint, options: RouteOptions, mapVersion: String?) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let optionsJSON = (try? encoder.encode(options)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return "\(cacheKeyPrefix)o=\(origin.wireID)&d=\(destination.wireID)&opt=\(optionsJSON)&v=\(mapVersion ?? "")"
    }

    /// Whether an error means c3nav couldn't be reached (or its routing didn't answer),
    /// rather than that it refused.
    public static func isConnectivityError(_ error: any Error) -> Bool {
        if case C3NavError.httpStatus(let status, _) = error {
            return temporaryStatuses.contains(status)
        }
        guard let error = error as? URLError else { return false }
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed, .secureConnectionFailed:
            return true
        default:
            return false
        }
    }
}
