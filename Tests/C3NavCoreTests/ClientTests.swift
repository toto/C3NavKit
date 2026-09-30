import Foundation
import Testing
@testable import C3NavCore

struct ClientTests {
    @Test func endpointURLsKeepTrailingSlash() {
        // c3nav is a Django app; paths without the trailing slash redirect.
        let client = C3NavClient(baseURL: URL(string: "https://39c3.c3nav.de")!)
        #expect(client.url(for: "map/bounds/").absoluteString == "https://39c3.c3nav.de/api/v2/map/bounds/")
    }

    /// Talks to the real server. Run with `C3NAV_LIVE_TESTS=1 swift test`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["C3NAV_LIVE_TESTS"] != nil))
    func liveManifest() async throws {
        let client = C3NavClient(baseURL: URL(string: "https://39c3.c3nav.de")!)
        let manifest = try await client.manifest()
        #expect(!manifest.levels.isEmpty)
        #expect(manifest.initialLevel != nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["C3NAV_LIVE_TESTS"] != nil))
    func liveSearch() async throws {
        let client = C3NavClient(baseURL: URL(string: "https://39c3.c3nav.de")!)
        let catalog = try await client.locations()
        for query in ["heaven", "quiet room", "heaven quiet"] {
            let results = catalog.search(query, limit: 5)
            print("search", query, "→", results.map(\.title))
            #expect(!results.isEmpty, "no results for \(query)")
        }
    }
}
