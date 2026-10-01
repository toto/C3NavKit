import Foundation

/// Loads tile images from a ``C3NavStore`` and the network.
///
/// Tiles are stored with the map version they were fetched at. A stored tile from the
/// current map version is used as is. One from an older version is still shown, but
/// re-checked with a conditional request: unchanged tiles (HTTP 304) are just marked
/// current, changed ones are replaced.
public struct C3NavTileLoader: Sendable {
    public let client: C3NavClient
    public let store: C3NavStore?
    public let template: TileURLTemplate
    public let tileServer: URL

    public init(client: C3NavClient, store: C3NavStore?, template: TileURLTemplate, tileServer: URL) {
        self.client = client
        self.store = store
        self.template = template
        self.tileServer = tileServer
    }

    public func url(for tile: TileCoordinate) -> URL {
        template.url(for: tile, tileServer: tileServer)
    }

    /// The stored image data for `tile`, and whether it's from `mapVersion`. A `nil`
    /// version (not known yet) counts as current, to avoid re-checking everything.
    public func stored(_ tile: TileCoordinate, mapVersion: String?) async -> (data: Data, isCurrent: Bool)? {
        guard let stored = await store?.tile(at: url(for: tile)) else { return nil }
        return (stored.data, mapVersion == nil || stored.mapVersion == mapVersion)
    }

    /// Fetches `tile` from the network, conditionally if it's stored, and stores the
    /// result. Returns the new image data, or `nil` if the stored tile is unchanged.
    public func refresh(_ tile: TileCoordinate, mapVersion: String?) async throws -> Data? {
        let url = url(for: tile)
        let stored = await store?.tile(at: url)
        guard let fetched = try await client.fetchTile(at: url, ifNoneMatch: stored?.etag) else {
            try? await store?.confirmTile(at: url, mapVersion: mapVersion)
            return nil
        }
        try? await store?.storeTile(fetched.data, etag: fetched.etag, mapVersion: mapVersion, at: url, coordinate: tile)
        return fetched.data
    }
}
