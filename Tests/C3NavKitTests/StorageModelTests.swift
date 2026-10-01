import C3NavTestSupport
import Foundation
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct StorageModelTests {
    let server = FakeC3NavServer()
    let storeURL = FileManager.default.temporaryDirectory.appending(path: "c3navkit-tests/\(UUID().uuidString).sqlite")

    private func makeModel(storage: C3NavMapModel.Storage? = nil) -> C3NavMapModel {
        C3NavMapModel(client: server.client, storage: storage ?? .file(storeURL))
    }

    @Test func loadsFromTheNetworkAndStores() async throws {
        let model = makeModel()
        await model.load()
        #expect(model.manifest?.levels.count == 2)
        #expect(model.locations?.locations.count == 2)
        #expect(model.refreshError == nil)
        #expect(await model.store?.response(for: C3NavClient.Path.locations) != nil)
    }

    @Test func startsOfflineFromStoredData() async throws {
        await makeModel().load()
        server.isOffline = true

        let offline = makeModel()
        await offline.load()
        #expect(offline.manifest?.levels.count == 2)
        #expect(offline.searchLocations("kneipe").map(\.id) == [10])
        #expect(offline.refreshError != nil)
        #expect(offline.locationsError == nil)
    }

    @Test func failsOfflineWithoutStoredData() async {
        server.isOffline = true
        let model = makeModel(storage: .disabled)
        await model.load()
        guard case .failed = model.phase else {
            Issue.record("expected failure, got \(model.phase)")
            return
        }
    }

    @Test func reloadingAppliesChangesAndSkipsUnchangedData() async throws {
        let model = makeModel()
        await model.load()
        let requestCount = server.requests.count

        await model.load()
        // Everything but the (tiny) map version check was conditional.
        let refreshes = server.requests.dropFirst(requestCount).filter { !$0.url!.path().hasSuffix(C3NavClient.Path.updates) }
        #expect(!refreshes.isEmpty)
        #expect(refreshes.allSatisfy { $0.value(forHTTPHeaderField: "If-None-Match") != nil })

        server.setResponse(#"{"bounds": [[0, 0], [500, 500]]}"#, etag: "\"bounds-2\"", for: C3NavClient.Path.bounds)
        await model.load()
        #expect(model.manifest?.bounds == MapRect(minX: 0, minY: 0, maxX: 500, maxY: 500))
    }

    @Test func creatingAModelOpensNoStore() {
        let model = makeModel()
        _ = model.storage
        #expect(!FileManager.default.fileExists(atPath: storeURL.path(percentEncoded: false)))
    }
}

@MainActor
struct MapVersionTests {
    let server = FakeC3NavServer()
    let storeURL = FileManager.default.temporaryDirectory.appending(path: "c3navkit-tests/\(UUID().uuidString).sqlite")

    @Test func loadingFetchesAndStoresTheMapVersion() async {
        let model = C3NavMapModel(client: server.client, storage: .file(storeURL))
        await model.load()
        #expect(model.mapVersion == "map-1")

        server.isOffline = true
        let offline = C3NavMapModel(client: server.client, storage: .file(storeURL))
        await offline.load()
        #expect(offline.mapVersion == "map-1")
    }
}
