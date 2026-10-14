import C3NavCore
import CoreGraphics
import Foundation
import ImageIO
import Observation

/// A decoded tile image. `CGImage` is immutable, so sharing it across actors is safe.
struct TileImage: @unchecked Sendable {
    let cgImage: CGImage
}

/// A tile as served, still encoded: a fraction of its decoded size, and all it takes to draw
/// it again in the other appearance.
final class TileSource: Sendable {
    let data: Data

    init(data: Data) {
        self.data = data
    }
}

/// Lets a few tasks at a time do something that needs a lot of memory, like decoding and
/// recoloring tiles, while the others wait their turn.
@MainActor
final class TileRenderSlots {
    let limit: Int
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        self.limit = limit
    }

    /// Whether a task holds a slot, e.g. for tests.
    var inUse: Int { running }

    func acquire() async {
        guard running >= limit else {
            running += 1
            return
        }
        // The slot is handed over by `release()`.
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// Loads, decodes and keeps tile images for the map view: from memory, the store, then
/// the network; see ``C3NavTileLoader``.
@MainActor
@Observable
final class TileStore {
    /// The images to draw: the tiles as served, or recolored if ``isDark``.
    private(set) var images: [TileCoordinate: TileImage] = [:]

    /// The tiles as served, encoded, to draw them again when ``isDark`` changes. Keeping
    /// them decoded would double the memory of the dark map.
    @ObservationIgnored private(set) var sources: [TileCoordinate: TileSource] = [:]
    /// Decoding and recoloring need a full bitmap each, so only a few run at once.
    @ObservationIgnored let renderSlots = TileRenderSlots(limit: 4)

    /// The map version each tile in memory was confirmed at. `.some(nil)`: while the
    /// version was unknown.
    @ObservationIgnored private var checkedVersions: [TileCoordinate: String?] = [:]
    @ObservationIgnored private var inFlight: Set<TileCoordinate> = []
    /// Tiles whose network request failed, e.g. offline, aren't retried before this.
    @ObservationIgnored private var retryDates: [TileCoordinate: Date] = [:]
    @ObservationIgnored private var lastRequested: [TileCoordinate] = []
    @ObservationIgnored let loader: C3NavTileLoader
    /// Soft limit on decoded images kept in memory: about 64 MB of 256 px tiles.
    @ObservationIgnored var capacity = 256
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
               await show(stored.data, for: tile) {
                if stored.isCurrent {
                    checkedVersions[tile] = version
                    return
                }
            }
            do {
                if let data = try await loader.refresh(tile, mapVersion: version) {
                    await show(data, for: tile)
                }
                checkedVersions[tile] = version
                retryDates[tile] = nil
            } catch {
                // Keep showing what's there, and try again later.
                retryDates[tile] = .now + Self.retryDelay
            }
        }
    }

    /// Decodes a tile as served and shows it, recolored if ``isDark``. False if it couldn't
    /// be decoded.
    @discardableResult
    private func show(_ data: Data, for tile: TileCoordinate) async -> Bool {
        let source = TileSource(data: data)
        let isDark = isDark
        await renderSlots.acquire()
        defer { renderSlots.release() }
        guard let image = await Self.render(source.data, isDark: isDark) else { return false }
        sources[tile] = source
        images[tile] = image
        // The appearance changed meanwhile: this one shows until the tile is drawn again.
        if self.isDark != isDark {
            restyle(tile)
        }
        return true
    }

    /// Draws the tile again for the current ``isDark``; until then it keeps its look.
    private func restyle(_ tile: TileCoordinate) {
        guard let source = sources[tile] else { return }
        let isDark = isDark
        Task {
            await renderSlots.acquire()
            defer { renderSlots.release() }
            // Gone, replaced or restyled again while waiting: nothing to do.
            guard sources[tile] === source, self.isDark == isDark else { return }
            guard let image = await Self.render(source.data, isDark: isDark),
                  sources[tile] === source, self.isDark == isDark else { return }
            images[tile] = image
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

    /// The tile as served, decoded, and recolored for the dark map if `isDark`.
    @concurrent
    nonisolated private static func render(_ data: Data, isDark: Bool) async -> TileImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        guard isDark else { return TileImage(cgImage: image) }
        return image.recoloredForDarkMap().map(TileImage.init)
    }
}
