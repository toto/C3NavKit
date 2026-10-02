import C3NavTestSupport
import CoreGraphics
import Foundation
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct TileStoreTests {
    let server = FakeC3NavServer()
    let tile = TileCoordinate(level: 1, z: 0, x: 0, y: -1)
    let store: C3NavStore

    init() throws {
        store = try C3NavStore(fileURL: nil)
    }

    private func makeTileStore(mapVersion: String?) -> TileStore {
        let loader = C3NavTileLoader(client: server.client, store: store, template: .png, tileServer: server.baseURL.appending(path: "map/"))
        return TileStore(loader: loader, mapVersion: mapVersion)
    }

    /// Waits for background loading, up to a second.
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<100 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func loadsFromTheNetworkThenFromTheStore() async {
        let online = makeTileStore(mapVersion: "v1")
        online.request([tile])
        await waitUntil { online.images[tile] != nil }
        #expect(online.images[tile] != nil)
        #expect(server.tileRequests.count == 1)

        // A new session at the same map version needs no request.
        let later = makeTileStore(mapVersion: "v1")
        later.request([tile])
        await waitUntil { later.images[tile] != nil }
        #expect(later.images[tile] != nil)
        #expect(server.tileRequests.count == 1)
    }

    @Test func showsStoredTilesOffline() async {
        let online = makeTileStore(mapVersion: "v1")
        online.request([tile])
        await waitUntil { online.images[tile] != nil }

        server.isOffline = true
        let offline = makeTileStore(mapVersion: "v2")
        offline.request([tile])
        await waitUntil { offline.images[tile] != nil }
        #expect(offline.images[tile] != nil)
    }

    @Test func newMapVersionRechecksTilesOnScreen() async {
        let tiles = makeTileStore(mapVersion: "v1")
        tiles.request([tile])
        await waitUntil { tiles.images[tile] != nil }

        tiles.mapVersion = "v2"
        await waitUntil { server.tileRequests.count == 2 }
        #expect(server.tileRequests.last?.value(forHTTPHeaderField: "If-None-Match") == "\"tile-1\"")
    }

    @Test func failedRequestsAreNotRetriedRightAway() async {
        server.isOffline = true
        let tiles = makeTileStore(mapVersion: "v1")
        tiles.request([tile])
        await waitUntil { server.tileRequests.count == 1 }
        try? await Task.sleep(for: .milliseconds(50))
        tiles.request([tile])
        try? await Task.sleep(for: .milliseconds(50))
        #expect(server.tileRequests.count == 1)
    }

    /// The red component of the image's first pixel.
    private func firstPixel(of image: TileImage?) -> UInt8? {
        guard let data = image?.cgImage.dataProvider?.data else { return nil }
        return CFDataGetBytePtr(data)?.pointee
    }

    @Test func darkAppearanceRecolorsTilesWithoutRequests() async throws {
        let expected = UInt8((TilePalette.dark(SRGBColor(red: 128 / 255, green: 128 / 255, blue: 128 / 255)).red * 255).rounded())
        let tiles = makeTileStore(mapVersion: "v1")
        tiles.isDark = true
        tiles.request([tile])
        await waitUntil { tiles.images[tile] != nil }
        #expect(firstPixel(of: tiles.images[tile]) == expected)

        tiles.isDark = false
        #expect(firstPixel(of: tiles.images[tile]) == 128)

        tiles.isDark = true
        await waitUntil { firstPixel(of: tiles.images[tile]) == expected }
        #expect(firstPixel(of: tiles.images[tile]) == expected)
        #expect(server.tileRequests.count == 1)
    }

    @Test func recoloringKeepsSizeAndTransparency() throws {
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 8,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 220 / 255, green: 220 / 255, blue: 220 / 255, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        let recolored = try #require(context.makeImage()?.recoloredForDarkMap())
        let bytes = try #require(recolored.dataProvider?.data.flatMap { CFDataGetBytePtr($0) })

        #expect(recolored.width == 2 && recolored.height == 1)
        let outdoors = TilePalette.dark(SRGBColor(red: 220 / 255, green: 220 / 255, blue: 220 / 255))
        #expect(bytes[0] == UInt8((outdoors.red * 255).rounded()))
        #expect(bytes[3] == 255)
        #expect(bytes[7] == 0)
    }
}
