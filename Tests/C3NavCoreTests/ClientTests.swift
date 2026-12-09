import Foundation
import Testing
import C3NavTestSupport
@testable import C3NavCore

struct ClientTests {
    @Test func endpointURLsKeepTrailingSlash() {
        // c3nav is a Django app; paths without the trailing slash redirect.
        let client = C3NavClient(baseURL: URL(string: "https://39c3.c3nav.de")!)
        #expect(client.url(for: "map/bounds/").absoluteString == "https://39c3.c3nav.de/api/v2/map/bounds/")
    }

    @Test func credentialsGoOnlyToTheInstanceAndItsSubdomains() {
        let client = C3NavClient(baseURL: URL(string: "https://40c3.c3nav.de")!)
        #expect(client.sendsCredentials(to: URL(string: "https://40c3.c3nav.de/api/v2/map/bounds/")!))
        #expect(client.sendsCredentials(to: URL(string: "https://tiles.40c3.c3nav.de/2/0/0/0.png")!))
        #expect(!client.sendsCredentials(to: URL(string: "http://40c3.c3nav.de/api/v2/")!))
        #expect(!client.sendsCredentials(to: URL(string: "https://39c3.c3nav.de/api/v2/")!))
        #expect(!client.sendsCredentials(to: URL(string: "https://evil40c3.c3nav.de/")!))
        #expect(!client.sendsCredentials(to: URL(string: "https://40c3.c3nav.de.example.com/")!))
    }

    @Test func authorizationHeaderIsBasic() {
        let credentials = C3NavClient.Credentials(user: "Aladdin", password: "open sesame")
        #expect(credentials.authorizationHeader == "Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ==")
    }

    @Test func sendsCredentialsWithRequests() async throws {
        let server = FakeC3NavServer()
        var client = server.client
        client.credentials = C3NavClient.Credentials(user: "Aladdin", password: "open sesame")
        _ = try await client.levels()
        #expect(server.requests.last?.value(forHTTPHeaderField: "Authorization") == "Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ==")
    }

    @Test func sendsNoCredentialsByDefault() async throws {
        let server = FakeC3NavServer()
        _ = try await server.client.levels()
        #expect(server.requests.last?.value(forHTTPHeaderField: "Authorization") == nil)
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
