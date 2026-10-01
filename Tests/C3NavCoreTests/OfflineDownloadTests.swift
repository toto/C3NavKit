import C3NavTestSupport
import Foundation
import Synchronization
import Testing
@testable import C3NavCore

struct OfflineDownloadTests {
    let server = FakeC3NavServer()

    private func makeManifest() async throws -> MapManifest {
        try await server.client.manifest()
    }

    private func makeLoader(store: C3NavStore) -> C3NavTileLoader {
        C3NavTileLoader(client: server.client, store: store, template: .png, tileServer: server.baseURL.appending(path: "map/"))
    }

    @Test func planCoversTheVenueOnSelectableLevels() async throws {
        let manifest = try await makeManifest()
        // Venue: the initial bounds 0…300 × 0…150, plus 30 m around.
        #expect(manifest.venueBounds(contentBounds: nil) == MapRect(minX: -30, minY: -30, maxX: 330, maxY: 180))

        let tiles = manifest.offlineTiles(contentBounds: nil, zoomRange: -2...0)
        #expect(Set(tiles.map(\.level)) == [1, 2])
        #expect(tiles.map(\.z) == tiles.map(\.z).sorted())
        let venue = manifest.venueBounds(contentBounds: nil)
        let scheme = TileScheme.c3nav
        for zoom in -2...0 {
            #expect(tiles.filter { $0.z == zoom && $0.level == 1 } == scheme.tiles(covering: venue, zoom: zoom, level: 1))
        }
        // Zooms the tile server doesn't render are left out.
        #expect(manifest.offlineTiles(contentBounds: nil, zoomRange: 4...9).allSatisfy { $0.z <= 5 })
    }

    @Test func downloadsEverythingThenSkipsCurrentTiles() async throws {
        let manifest = try await makeManifest()
        let store = try C3NavStore(fileURL: nil)
        let tiles = manifest.offlineTiles(contentBounds: nil, zoomRange: -2...1)
        let download = C3NavOfflineDownload(loader: makeLoader(store: store), tiles: tiles, mapVersion: "v1")

        let lastProgress = Mutex((0, 0))
        let result = try await download.run { finished, total in lastProgress.withLock { $0 = (finished, total) } }
        #expect(result == .init(completed: tiles.count, failed: 0, fetched: tiles.count))
        #expect(lastProgress.withLock { $0 } == (tiles.count, tiles.count))
        #expect(await store.tileCount() == tiles.count)

        let requests = server.tileRequests.count
        let again = try await download.run { _, _ in }
        #expect(again == .init(completed: tiles.count, failed: 0, fetched: 0))
        #expect(server.tileRequests.count == requests)
    }

    @Test func updateAfterMapChangeRechecksWithConditionalRequests() async throws {
        let manifest = try await makeManifest()
        let store = try C3NavStore(fileURL: nil)
        let tiles = manifest.offlineTiles(contentBounds: nil, zoomRange: -2...0)
        _ = try await C3NavOfflineDownload(loader: makeLoader(store: store), tiles: tiles, mapVersion: "v1").run { _, _ in }
        let requests = server.tileRequests.count

        let update = try await C3NavOfflineDownload(loader: makeLoader(store: store), tiles: tiles, mapVersion: "v2").run { _, _ in }
        #expect(update == .init(completed: tiles.count, failed: 0, fetched: 0))
        #expect(server.tileRequests.dropFirst(requests).allSatisfy { $0.value(forHTTPHeaderField: "If-None-Match") != nil })
    }

    @Test func failedTilesAreReportedAndFinishedNextTime() async throws {
        let manifest = try await makeManifest()
        let store = try C3NavStore(fileURL: nil)
        let tiles = manifest.offlineTiles(contentBounds: nil, zoomRange: -2...0)
        var download = C3NavOfflineDownload(loader: makeLoader(store: store), tiles: tiles, mapVersion: "v1")
        download.retryDelay = .milliseconds(1)

        server.isOffline = true
        #expect(try await download.run { _, _ in }.failed == tiles.count)

        server.isOffline = false
        #expect(try await download.run { _, _ in } == .init(completed: tiles.count, failed: 0, fetched: tiles.count))
    }

    @Test func cancelling() async throws {
        let manifest = try await makeManifest()
        let download = C3NavOfflineDownload(
            loader: makeLoader(store: try C3NavStore(fileURL: nil)),
            tiles: manifest.offlineTiles(contentBounds: nil, zoomRange: -2...3),
            mapVersion: "v1"
        )
        let task = Task { try await download.run { _, _ in } }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
