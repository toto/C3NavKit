import C3NavTestSupport
import Foundation
import Testing
@testable import C3NavCore

/// Real responses from https://39c3.c3nav.de (geometry left out).
struct LocationDetailsTests {
    static let assemblyEnglish = #"{"id": 3531, "level": 3, "space": null, "external_url": {"title": "view in hub", "url": "https://events.ccc.de/congress/2025/hub/assembly/detail/chaospost"}, "display": [["Type", "Area"], ["ID", "3531"], ["Slug", "chaospost"], ["Space", {"id": 29, "slug": "hy", "title": "Hall Y", "can_search": true}], ["Location Groups", [{"id": 695, "slug": "assembly", "title": "Assembly", "can_search": true}]], ["Grid Squares", "M7-N7"], ["Title (English)", "Chaos Post"], ["Access Restriction", null], ["searchable", "Yes"], ["can describe", "Yes"], ["icon", "group"]], "geometry": null, "editor_url": null}"#
    static let assemblyGerman = #"{"id": 3531, "level": 3, "space": null, "external_url": {"title": "im Hub öffnen", "url": "https://events.ccc.de/congress/2025/hub/assembly/detail/chaospost"}, "display": [["Typ", "Bereich"], ["ID", "3531"], ["Slug", "chaospost"], ["Raum", {"id": 29, "slug": "hy", "title": "Saal Y", "can_search": true}], ["Ortgruppen", [{"id": 695, "slug": "assembly", "title": "Assembly", "can_search": true}]], ["Planquadrate", "M7-N7"], ["Titel (Englisch)", "Chaos Post"], ["Zugangs­beschränkung", null], ["suchbar", "Ja"], ["beschreibend", "Ja"], ["Icon", "group"]], "geometry": null, "editor_url": null}"#
    static let poi = Fixtures.poiDetails
    static let hall = #"{"id": 6, "level": 1, "space": null, "external_url": null, "display": [["Type", "Space"], ["ID", "6"], ["Slug", "hall-h"], ["Level", {"id": 1, "slug": "level-0", "title": "Level 0", "can_search": true}], ["Grid Squares", "E1-L4"], ["Title (English)", "Hall H"], ["Title (German)", "Halle H"], ["Access Restriction", null], ["searchable", "Yes"], ["can describe", "Yes"], ["icon", null], ["Distance from Ball Pit", "80.6 m"], ["height", null], ["outside only", "No"]], "geometry": null, "editor_url": null}"#

    private func decode(_ json: String) throws -> LocationDetails {
        try C3NavClient.makeDecoder().decode(LocationDetails.self, from: Data(json.utf8))
    }

    @Test func decodesTextLocationsAndEmptyValues() throws {
        let details = try decode(Self.assemblyEnglish)
        #expect(details.id == 3531)
        #expect(details.levelID == 3)
        #expect(details.rows.first?.value == .text("Area"))
        let space = try #require(details.rows.first { $0.title == "Space" })
        #expect(space.value == .location(LocationDetails.Reference(id: 29, slug: "hy", title: "Hall Y")))
        let groups = try #require(details.rows.first { $0.title == "Location Groups" })
        #expect(groups.value == .locations([LocationDetails.Reference(id: 695, slug: "assembly", title: "Assembly")]))
        #expect(details.rows.first { $0.title == "Access Restriction" }?.value == .empty)
        #expect(details.externalLink?.title == "view in hub")
        #expect(details.externalLink?.url.absoluteString == "https://events.ccc.de/congress/2025/hub/assembly/detail/chaospost")
    }

    @Test(arguments: [assemblyEnglish, assemblyGerman, poi, hall])
    func technicalRowsAreRecognizedInEitherLanguage(json: String) throws {
        let details = try decode(json)
        let technical = details.rows.filter(\.isTechnical).map(\.id)
        let iconRow = try #require(details.rows.firstIndex { ["icon", "Icon"].contains($0.title) })
        // ID, slug, then searchable, can describe and icon.
        #expect(technical == [1, 2, iconRow - 2, iconRow - 1, iconRow])
    }

    @Test func visibleRowsLeaveOutTechnicalAndEmptyOnes() throws {
        let titles = try decode(Self.assemblyGerman).visibleRows.map(\.title)
        #expect(titles == ["Typ", "Raum", "Ortgruppen", "Planquadrate", "Titel (Englisch)"])
        // Rows c3nav adds after the technical ones stay.
        #expect(try decode(Self.hall).visibleRows.map(\.title).contains("Distance from Ball Pit"))
    }

    @Test func pointsOfInterestHaveNoExternalLink() throws {
        let details = try decode(Self.poi)
        #expect(details.externalLink == nil)
        #expect(details.levelID == 1)
    }

    @Test func shareURL() {
        let location = Location(id: 3531, kind: .area, slug: "chaospost", title: "Chaos Post")
        #expect(location.shareURL(instance: URL(string: "https://39c3.c3nav.de")!).absoluteString == "https://39c3.c3nav.de/l/chaospost/")
    }

    @Test func detailsAreStoredForOfflineUse() async throws {
        let server = FakeC3NavServer()
        server.setResponse(Self.poi, etag: "\"poi-1\"", for: C3NavClient.Path.details(631))
        let cache = C3NavCache(client: server.client, store: try C3NavStore(fileURL: nil))
        #expect(await cache.cachedDetails(id: 631) == nil)

        let fetched = try #require(try await cache.refreshedDetails(id: 631))
        #expect(try await cache.refreshedDetails(id: 631) == nil)
        server.isOffline = true
        #expect(await cache.cachedDetails(id: 631) == fetched)
    }
}
