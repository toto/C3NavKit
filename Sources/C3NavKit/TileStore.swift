import C3NavCore
import CoreGraphics
import Foundation
import ImageIO
import Observation

/// A decoded tile image. `CGImage` is immutable, so sharing it across actors is safe.
struct TileImage: @unchecked Sendable {
    let cgImage: CGImage
}

/// Loads, decodes and keeps tile images for the map view: from memory, the store, then
/// the network; see ``C3NavTileLoader``.
@MainActor
@Observable
final class TileStore {
    /// The images to draw: the tiles as served, or recolored if ``isDark``.
    private(set) var images: [TileCoordinate: TileImage] = [:]

    /// The tiles as served, to recolor from when ``isDark`` changes.
    @ObservationIgnored private var sources: [TileCoordinate: TileImage] = [:]

    /// The map version each tile in memory was confirmed at. `.some(nil)`: while the
    /// version was unknown.
    @ObservationIgnored private var checkedVersions: [TileCoordinate: String?] = [:]
    @ObservationIgnored private var inFlight: Set<TileCoordinate> = []
    /// Tiles whose network request failed, e.g. offline, aren't retried before this.
    @ObservationIgnored private var retryDates: [TileCoordinate: Date] = [:]
    @ObservationIgnored private var lastRequested: [TileCoordinate] = []
    @ObservationIgnored let loader: C3NavTileLoader
    /// Soft limit on decoded images kept in memory.
    @ObservationIgnored var capacity = 512
    static let retryDelay: TimeInterval = 30

    /// The current map version. When it changes, tiles on screen are re-checked.
    @ObservationIgnored var mapVersion: String? {
        didSet {
            if mapVersion != oldValue {
                retryDates = [:]
                request(lastRequested)
            }
        }
    }

    /// Whether ``images`` are for the dark map. Changing it recolors the tiles in memory;
    /// each keeps its previous look until that's done.
    @ObservationIgnored var isDark = false {
        didSet {
            if isDark != oldValue {
                for tile in sources.keys {
                    restyle(tile)
                }
            }
        }
    }

    init(loader: C3NavTileLoader, mapVersion: String?) {
        self.loader = loader
        self.mapVersion = mapVersion
    }

    /// Starts loading any of `tiles` that aren't loaded or current yet, and evicts images
    /// that aren't needed anymore once over ``capacity``.
    func request(_ tiles: [TileCoordinate]) {
        lastRequested = tiles
        let now = Date.now
        for tile in tiles where !inFlight.contains(tile) && needsLoading(tile) && retryDates[tile].map({ $0 <= now }) != false {
            load(tile)
        }
        evict(keeping: Set(tiles))
    }

    private func needsLoading(_ tile: TileCoordinate) -> Bool {
        guard images[tile] != nil, let checkedVersion = checkedVersions[tile] else { return true }
        return mapVersion != nil && checkedVersion != mapVersion
    }

    private func load(_ tile: TileCoordinate) {
        inFlight.insert(tile)
        let version = mapVersion
        Task {
            defer { inFlight.remove(tile) }
            // Show a stored tile right away; done if it's from the current map version.
            if images[tile] == nil, let stored = await loader.stored(tile, mapVersion: version),
               let image = await Self.decode(stored.data) {
                show(image, for: tile)
                if stored.isCurrent {
                    checkedVersions[tile] = version
                    return
                }
            }
            do {
                if let data = try await loader.refresh(tile, mapVersion: version), let image = await Self.decode(data) {
                    show(image, for: tile)
                }
                checkedVersions[tile] = version
                retryDates[tile] = nil
            } catch {
                // Keep showing what's there, and try again later.
                retryDates[tile] = .now + Self.retryDelay
            }
        }
    }

    private func show(_ source: TileImage, for tile: TileCoordinate) {
        sources[tile] = source
        restyle(tile)
    }

    /// Puts the tile's image for the current ``isDark`` into ``images``.
    private func restyle(_ tile: TileCoordinate) {
        guard let source = sources[tile] else { return }
        guard isDark else {
            images[tile] = source
            return
        }
        Task {
            let recolored = await Self.recolor(source)
            // Unless the tile or the appearance changed in the meantime.
            if isDark, sources[tile]?.cgImage === source.cgImage {
                images[tile] = recolored ?? source
            }
        }
    }

    // TODO: Prefer evicting tiles far from the current zoom and level.
    private func evict(keeping needed: Set<TileCoordinate>) {
        guard images.count > capacity else { return }
        for tile in images.keys where !needed.contains(tile) {
            images[tile] = nil
            sources[tile] = nil
            checkedVersions[tile] = nil
            if images.count <= capacity * 3 / 4 { break }
        }
    }

    @concurrent
    nonisolated private static func decode(_ data: Data) async -> TileImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return TileImage(cgImage: image)
    }

    @concurrent
    nonisolated private static func recolor(_ image: TileImage) async -> TileImage? {
        image.cgImage.recoloredForDarkMap().map(TileImage.init)
    }
}
