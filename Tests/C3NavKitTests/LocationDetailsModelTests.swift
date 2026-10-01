import C3NavTestSupport
import Foundation
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct LocationDetailsModelTests {
    let server = FakeC3NavServer()
    let location = Location(id: 631, kind: .poi, slug: "gate-h2", title: "Gate H2", point: LevelPoint(levelID: 1, point: MapPoint(x: 51, y: 189)))

    @Test func detailsWorkOfflineOnceViewed() async throws {
        server.setResponse(Fixtures.poiDetails, etag: "\"poi-1\"", for: C3NavClient.Path.details(631))
        let model = C3NavMapModel(client: server.client, storage: .inMemory)
        #expect(await model.storedDetails(for: location) == nil)

        let details = try await model.details(for: location)
        #expect(details.id == 631)
        server.isOffline = true
        #expect(try await model.details(for: location) == details)
        #expect(await model.storedDetails(for: location) == details)
    }

    @Test func detailsFailOfflineWhenNeverViewed() async {
        server.isOffline = true
        let model = C3NavMapModel(client: server.client, storage: .inMemory)
        await #expect(throws: (any Error).self) { try await model.details(for: location) }
    }

    @Test func markerForAnyLocation() throws {
        let model = C3NavMapModel(client: server.client, storage: .disabled)
        // No label settings, so no pin on the map, but still an icon and color.
        let marker = try #require(model.marker(for: location))
        #expect(marker.id == 631)
        #expect(MarkerStyle.standardSymbolName(for: marker) == "mappin")
        #expect(model.shareURL(for: location) == server.baseURL.appending(path: "l/gate-h2/"))
    }
}
