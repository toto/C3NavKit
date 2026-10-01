import C3NavTestSupport
import Foundation
import Testing
@testable import C3NavCore

struct StoreTests {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "c3navkit-tests/\(UUID().uuidString).sqlite")
    }

    @Test func storesResponsesWithETags() async throws {
        let store = try C3NavStore(fileURL: nil)
        #expect(await store.response(for: "map/bounds/") == nil)

        try await store.store(Data("hello".utf8), etag: "\"1\"", for: "map/bounds/")
        let response = try #require(await store.response(for: "map/bounds/"))
        #expect(response.data == Data("hello".utf8))
        #expect(response.etag == "\"1\"")

        try await store.store(Data("world".utf8), etag: nil, for: "map/bounds/")
        #expect(await store.response(for: "map/bounds/")?.etag == nil)
    }

    @Test func keepsDataAcrossReopening() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try await C3NavStore(fileURL: url).store(Data("kept".utf8), etag: "a", for: "path")
        try await C3NavStore(fileURL: url).setValue("v1", for: "mapVersion")

        let reopened = try C3NavStore(fileURL: url)
        #expect(await reopened.response(for: "path")?.data == Data("kept".utf8))
        #expect(await reopened.value(for: "mapVersion") == "v1")
        #expect(await reopened.size() > 0)
    }

    @Test func storesAndClearsValues() async throws {
        let store = try C3NavStore(fileURL: nil)
        try await store.setValue("a", for: "key")
        #expect(await store.value(for: "key") == "a")
        try await store.setValue(nil, for: "key")
        #expect(await store.value(for: "key") == nil)
    }

    @Test func removeAllEmptiesTheStore() async throws {
        let store = try C3NavStore(fileURL: nil)
        try await store.store(Data("x".utf8), etag: nil, for: "path")
        try await store.setValue("a", for: "key")
        try await store.removeAll()
        #expect(await store.response(for: "path") == nil)
        #expect(await store.value(for: "key") == nil)
    }
}

struct ConditionalRequestTests {
    @Test func sendsUserAgentAndETag() async throws {
        let server = FakeC3NavServer()
        _ = try await server.client.fetch(C3NavClient.Path.bounds, ifNoneMatch: "\"old\"")
        let request = try #require(server.requests.last)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == C3NavClient.userAgent)
        #expect(request.value(forHTTPHeaderField: "If-None-Match") == "\"old\"")
        #expect(request.value(forHTTPHeaderField: "X-API-Key") == "anonymous")
    }

    @Test func unchangedResponseIsNil() async throws {
        let server = FakeC3NavServer()
        let first = try #require(try await server.client.fetch(C3NavClient.Path.bounds))
        #expect(try await server.client.fetch(C3NavClient.Path.bounds, ifNoneMatch: first.etag) == nil)
    }

    @Test func mapVersion() async throws {
        #expect(try await FakeC3NavServer().client.mapVersion() == "map-1")
    }
}

struct CacheTests {
    let server = FakeC3NavServer()

    private func makeCache() throws -> C3NavCache {
        C3NavCache(client: server.client, store: try C3NavStore(fileURL: nil))
    }

    @Test func firstRefreshStoresWhatItFetches() async throws {
        let cache = try makeCache()
        #expect(await cache.cachedManifest() == nil)

        let manifest = try #require(try await cache.refreshedManifest())
        #expect(manifest.levels.map(\.id) == [1, 2])
        #expect(await cache.cachedManifest() == manifest)
    }

    @Test func unchangedDataRefreshesToNilWithConditionalRequests() async throws {
        let cache = try makeCache()
        _ = try await cache.refreshedManifest()
        _ = try await cache.refreshedLocations()
        let requestCount = server.requests.count

        #expect(try await cache.refreshedManifest() == nil)
        #expect(try await cache.refreshedLocations() == nil)
        #expect(server.requests.dropFirst(requestCount).allSatisfy { $0.value(forHTTPHeaderField: "If-None-Match") != nil })
    }

    @Test func changedPartIsCombinedWithStoredRest() async throws {
        let cache = try makeCache()
        _ = try await cache.refreshedManifest()
        server.setResponse(#"{"bounds": [[0, 0], [500, 500]]}"#, etag: "\"bounds-2\"", for: C3NavClient.Path.bounds)

        let manifest = try #require(try await cache.refreshedManifest())
        #expect(manifest.bounds == MapRect(minX: 0, minY: 0, maxX: 500, maxY: 500))
        #expect(manifest.levels.count == 2)
    }

    @Test func offlineRefreshFailsButStoredDataRemains() async throws {
        let cache = try makeCache()
        _ = try await cache.refreshedManifest()
        _ = try await cache.refreshedLocations()
        server.isOffline = true

        await #expect(throws: (any Error).self) { try await cache.refreshedManifest() }
        #expect(await cache.cachedManifest() != nil)
        #expect(await cache.cachedLocations()?.locations.count == 2)
    }

    @Test func undecodableResponsesAreNotStored() async throws {
        let cache = try makeCache()
        server.setResponse("not json", etag: "\"broken\"", for: C3NavClient.Path.locations)
        await #expect(throws: (any Error).self) { try await cache.refreshedLocations() }
        #expect(await cache.cachedLocations() == nil)
    }
}
