import C3NavTestSupport
import Foundation
import Testing
@testable import C3NavCore

struct TileLoaderTests {
    let server = FakeC3NavServer()
    let tile = TileCoordinate(level: 1, z: 0, x: 0, y: -1)

    private func makeLoader(store: C3NavStore? = nil) throws -> C3NavTileLoader {
        C3NavTileLoader(
            client: server.client,
            store: try store ?? C3NavStore(fileURL: nil),
            template: .png,
            tileServer: server.baseURL.appending(path: "map/")
        )
    }

    @Test func fetchesAndStoresWithMapVersion() async throws {
        let loader = try makeLoader()
        #expect(await loader.stored(tile, mapVersion: "v1") == nil)

        let data = try #require(try await loader.refresh(tile, mapVersion: "v1"))
        #expect(data == Fixtures.png(gray: 128))
        let stored = try #require(await loader.stored(tile, mapVersion: "v1"))
        #expect(stored.isCurrent)
        #expect(server.tileRequests.last?.value(forHTTPHeaderField: "User-Agent") == C3NavClient.userAgent)
    }

    @Test func tilesFromOlderMapVersionsAreRecheckedAndConfirmed() async throws {
        let loader = try makeLoader()
        _ = try await loader.refresh(tile, mapVersion: "v1")
        #expect(await loader.stored(tile, mapVersion: "v2")?.isCurrent == false)

        // Unchanged on the server: a conditional request, then marked current.
        #expect(try await loader.refresh(tile, mapVersion: "v2") == nil)
        #expect(server.tileRequests.last?.value(forHTTPHeaderField: "If-None-Match") == "\"tile-1\"")
        #expect(await loader.stored(tile, mapVersion: "v2")?.isCurrent == true)
    }

    @Test func changedTilesAreReplaced() async throws {
        let loader = try makeLoader()
        _ = try await loader.refresh(tile, mapVersion: "v1")
        server.setDefaultTile(Fixtures.png(gray: 30), etag: "\"tile-2\"")

        #expect(try await loader.refresh(tile, mapVersion: "v2") == Fixtures.png(gray: 30))
        #expect(await loader.stored(tile, mapVersion: "v2")?.data == Fixtures.png(gray: 30))
    }

    @Test func unknownMapVersionCountsAsCurrent() async throws {
        let loader = try makeLoader()
        _ = try await loader.refresh(tile, mapVersion: "v1")
        #expect(await loader.stored(tile, mapVersion: nil)?.isCurrent == true)
    }

    @Test func storedTilesSurviveGoingOffline() async throws {
        let loader = try makeLoader()
        _ = try await loader.refresh(tile, mapVersion: "v1")
        server.isOffline = true
        await #expect(throws: (any Error).self) { try await loader.refresh(tile, mapVersion: "v2") }
        #expect(await loader.stored(tile, mapVersion: "v2")?.data == Fixtures.png(gray: 128))
    }

    @Test func worksWithoutStore() async throws {
        let loader = C3NavTileLoader(client: server.client, store: nil, template: .png, tileServer: server.baseURL.appending(path: "map/"))
        #expect(try await loader.refresh(tile, mapVersion: "v1") != nil)
        #expect(await loader.stored(tile, mapVersion: "v1") == nil)
    }
}
