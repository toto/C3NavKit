import C3NavTestSupport
import Foundation
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct OfflineMapTests {
    let server = FakeC3NavServer()
    let storeURL = FileManager.default.temporaryDirectory.appending(path: "c3navkit-tests/\(UUID().uuidString).sqlite")

    private func makeModel(storage: C3NavMapModel.Storage? = nil) -> C3NavMapModel {
        C3NavMapModel(client: server.client, storage: storage ?? .file(storeURL))
    }

    @Test func downloadsAndRestoresOffline() async throws {
        let model = makeModel()
        await model.offlineMap.download(zoomRange: -2...1)
        guard case .downloaded = model.offlineMap.state else {
            Issue.record("expected downloaded, got \(model.offlineMap.state)")
            return
        }
        let info = try #require(model.offlineMap.info)
        #expect(info.mapVersion == "map-1")
        #expect(info.tileCount > 0)
        #expect(await model.store?.tileCount() == info.tileCount)
        #expect((model.offlineMap.storedSize ?? 0) > 0)
        #expect(!model.offlineMap.isUpdateAvailable)

        server.isOffline = true
        let offline = makeModel()
        await offline.load()
        guard case .downloaded = offline.offlineMap.state else {
            Issue.record("expected downloaded, got \(offline.offlineMap.state)")
            return
        }
        #expect(offline.offlineMap.info == info)
    }

    @Test func updateIsAvailableWhenTheMapChanges() async {
        let model = makeModel()
        await model.offlineMap.download(zoomRange: -2...0)
        server.setResponse(#"{"last_site_update": 1, "last_map_update": "map-2"}"#, etag: "\"u2\"", for: C3NavClient.Path.updates)
        await model.load()
        #expect(model.offlineMap.isUpdateAvailable)

        await model.offlineMap.download(zoomRange: -2...0)
        #expect(!model.offlineMap.isUpdateAvailable)
    }

    @Test func deletingRemovesTilesButKeepsTheMap() async {
        let model = makeModel()
        await model.offlineMap.download(zoomRange: -2...0)
        await model.offlineMap.delete()
        #expect(model.offlineMap.info == nil)
        #expect(await model.store?.tileCount() == 0)
        #expect(await model.store?.response(for: C3NavClient.Path.levels) != nil)
        guard case .notDownloaded = model.offlineMap.state else {
            Issue.record("expected notDownloaded, got \(model.offlineMap.state)")
            return
        }
    }

    @Test func failsOfflineAndWithoutStorage() async {
        server.isOffline = true
        let offline = makeModel()
        await offline.offlineMap.download()
        guard case .failed = offline.offlineMap.state else {
            Issue.record("expected failure, got \(offline.offlineMap.state)")
            return
        }

        let unstored = makeModel(storage: .disabled)
        await unstored.offlineMap.download()
        guard case .failed(let error) = unstored.offlineMap.state, case .noStorage = error as? OfflineMap.Failure else {
            Issue.record("expected noStorage, got \(unstored.offlineMap.state)")
            return
        }
    }
}
