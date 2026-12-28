import Foundation

/// Map data from a ``C3NavStore``, refreshed from the network.
///
/// Read the cached data first to show something right away, then refresh: refreshing asks
/// the server whether each response changed since it was stored (a cheap HTTP 304 if not),
/// and returns `nil` when nothing did.
public struct C3NavCache: Sendable {
    public let client: C3NavClient
    public let store: C3NavStore

    public init(client: C3NavClient, store: C3NavStore) {
        self.client = client
        self.store = store
    }

    // MARK: - Manifest

    /// The stored manifest, if all its parts are stored.
    public func cachedManifest() async -> MapManifest? {
        guard let bounds = await cached(C3NavClient.Path.bounds, as: C3NavClient.BoundsResponse.self),
              let settings = await cached(C3NavClient.Path.settings, as: MapSettings.self),
              let levels = await cached(C3NavClient.Path.levels, as: [Level].self)
        else { return nil }
        return client.makeManifest(bounds: bounds.bounds, settings: settings, levels: levels)
    }

    /// The manifest, if it changed since it was stored (or nothing was stored).
    public func refreshedManifest() async throws -> MapManifest? {
        async let bounds = refresh(C3NavClient.Path.bounds, as: C3NavClient.BoundsResponse.self)
        async let settings = refresh(C3NavClient.Path.settings, as: MapSettings.self)
        async let levels = refresh(C3NavClient.Path.levels, as: [Level].self)
        let (freshBounds, freshSettings, freshLevels) = try await (bounds, settings, levels)
        guard freshBounds != nil || freshSettings != nil || freshLevels != nil else { return nil }

        // Unchanged parts come from the store.
        guard let resolvedBounds = await fresh(freshBounds, orCached: C3NavClient.Path.bounds),
              let resolvedSettings = await fresh(freshSettings, orCached: C3NavClient.Path.settings),
              let resolvedLevels = await fresh(freshLevels, orCached: C3NavClient.Path.levels)
        else { throw C3NavError.invalidResponse }
        return client.makeManifest(bounds: resolvedBounds.bounds, settings: resolvedSettings, levels: resolvedLevels)
    }

    // MARK: - Projection

    /// The stored projection; `nil` if none is stored or the instance has none.
    public func cachedProjection() async -> MapProjection? {
        await cached(C3NavClient.Path.projection, as: ProjectionResponse.self)?.projection
    }

    /// The current projection, stored for offline use; `nil` if the instance has none.
    public func currentProjection() async throws -> MapProjection? {
        do {
            if let fresh = try await refresh(C3NavClient.Path.projection, as: ProjectionResponse.self) {
                return fresh.projection
            }
        } catch C3NavError.httpStatus(404, _) {
            return nil
        }
        return await cachedProjection()
    }

    // MARK: - Locations

    public func cachedLocations() async -> LocationCatalog? {
        await cached(C3NavClient.Path.locations, as: LocationCatalog.self)
    }

    /// The locations, if they changed since they were stored (or nothing was stored).
    public func refreshedLocations() async throws -> LocationCatalog? {
        try await refresh(C3NavClient.Path.locations, as: LocationCatalog.self)
    }

    // MARK: - Location details

    public func cachedDetails(id: Int) async -> LocationDetails? {
        await cached(C3NavClient.Path.details(id), as: LocationDetails.self)
    }

    /// The details, if they changed since they were stored (or nothing was stored).
    public func refreshedDetails(id: Int) async throws -> LocationDetails? {
        try await refresh(C3NavClient.Path.details(id), as: LocationDetails.self)
    }

    // MARK: - Way types

    public func cachedWayTypes() async -> [WayType]? {
        await cached(C3NavClient.Path.wayTypes, as: [WayType].self)
    }

    /// The way types, if they changed since they were stored (or nothing was stored).
    public func refreshedWayTypes() async throws -> [WayType]? {
        try await refresh(C3NavClient.Path.wayTypes, as: [WayType].self)
    }

    // MARK: - Plumbing

    /// The stored response for `path`, decoded. `nil` if missing or unreadable.
    func cached<T: Decodable>(_ path: String, as type: T.Type) async -> T? {
        guard let response = await store.response(for: path) else { return nil }
        return try? C3NavClient.decode(T.self, from: response.data, path: path)
    }

    private func fresh<T: Decodable>(_ value: T?, orCached path: String) async -> T? {
        if let value {
            return value
        }
        return await cached(path, as: T.self)
    }

    /// Fetches `path` unless it's unchanged since it was stored. Responses are only stored
    /// once they decode.
    func refresh<T: Decodable>(_ path: String, as type: T.Type) async throws -> T? {
        let stored = await store.response(for: path)
        guard let fetched = try await client.fetch(path, ifNoneMatch: stored?.etag) else { return nil }
        let value = try C3NavClient.decode(T.self, from: fetched.data, path: path)
        try await store.store(fetched.data, etag: fetched.etag, for: path)
        return value
    }
}
