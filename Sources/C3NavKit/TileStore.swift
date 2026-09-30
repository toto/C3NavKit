import C3NavCore
import CoreGraphics
import Foundation
import ImageIO
import Observation

/// A decoded tile image. `CGImage` is immutable, so sharing it across actors is safe.
struct TileImage: @unchecked Sendable {
    let cgImage: CGImage
}

/// Downloads, decodes and keeps tile images for the map view.
@MainActor
@Observable
final class TileStore {
    private(set) var images: [TileCoordinate: TileImage] = [:]

    @ObservationIgnored private var inFlight: Set<TileCoordinate> = []
    private let template: TileURLTemplate
    private let tileServer: URL
    private let session: URLSession
    /// Soft limit on decoded images kept in memory.
    @ObservationIgnored var capacity = 512

    init(template: TileURLTemplate, tileServer: URL, session: URLSession) {
        self.template = template
        self.tileServer = tileServer
        self.session = session
    }

    /// Starts loading any of `tiles` that aren't loaded or loading yet, and evicts
    /// images that aren't needed anymore once over ``capacity``.
    func request(_ tiles: [TileCoordinate]) {
        for tile in tiles where images[tile] == nil && !inFlight.contains(tile) {
            inFlight.insert(tile)
            let url = template.url(for: tile, tileServer: tileServer)
            Task {
                defer { inFlight.remove(tile) }
                do {
                    images[tile] = try await Self.fetchImage(from: url, session: session)
                } catch {
                    // TODO: Retry with backoff; remember tiles that don't exist (404).
                }
            }
        }
        evict(keeping: Set(tiles))
    }

    // TODO: Prefer evicting tiles far from the current zoom and level.
    private func evict(keeping needed: Set<TileCoordinate>) {
        guard images.count > capacity else { return }
        for tile in images.keys where !needed.contains(tile) {
            images[tile] = nil
            if images.count <= capacity * 3 / 4 { break }
        }
    }

    @concurrent
    nonisolated private static func fetchImage(from url: URL, session: URLSession) async throws -> TileImage {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw C3NavError.invalidResponse
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw C3NavError.invalidResponse
        }
        return TileImage(cgImage: image)
    }
}
