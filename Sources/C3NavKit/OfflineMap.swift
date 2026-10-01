import C3NavCore
import Foundation
import Observation

/// Downloads a whole venue (every selectable level, plus all locations) for offline use.
///
/// Get it from ``C3NavMapModel/offlineMap``. Downloads skip tiles already stored at the
/// current map version, so they resume where they stopped; when the c3nav editors
/// publish map changes, ``isUpdateAvailable`` turns on, and downloading again updates
/// the map (mostly with cheap unchanged-responses). On iOS, register with
/// ``C3NavBackgroundDownloads`` to keep downloads running in the background.
@MainActor
@Observable
public final class OfflineMap {
    public enum State {
        case notDownloaded
        case downloading(finished: Int, total: Int)
        case downloaded
        case failed(any Error)
    }

    /// About the last completed download.
    public struct Info: Codable, Sendable, Equatable {
        public let date: Date
        public let mapVersion: String?
        public let tileCount: Int
        public let minimumZoom: Int
        public let maximumZoom: Int
    }

    public enum Failure: Error, LocalizedError {
        case mapNotLoaded
        case noStorage
        case incomplete(failedTiles: Int)

        public var errorDescription: String? {
            switch self {
            case .mapNotLoaded: String(localized: "The map couldn't be loaded. Are you online?", bundle: .module)
            case .noStorage: String(localized: "This map doesn't store data, so it can't be downloaded.", bundle: .module)
            case .incomplete(let failed): String(localized: "\(failed) tiles couldn't be downloaded. Try again to finish the download.", bundle: .module)
            }
        }
    }

    public private(set) var state: State = .notDownloaded
    public private(set) var info: Info?
    /// Bytes stored for this instance, browsed tiles included.
    public private(set) var storedSize: Int?

    /// Whether the map changed since the last download.
    public var isUpdateAvailable: Bool {
        guard let info, let current = model?.mapVersion else { return false }
        return info.mapVersion != current
    }

    public var isDownloading: Bool {
        if case .downloading = state { true } else { false }
    }

    /// The share of tiles finished in the running download.
    public var fractionCompleted: Double {
        guard case .downloading(let finished, let total) = state, total > 0 else { return 0 }
        return Double(finished) / Double(total)
    }

    private weak var model: C3NavMapModel?
    @ObservationIgnored private var task: Task<Void, Never>?
    private static let infoKey = "offlineMap"

    init(model: C3NavMapModel) {
        self.model = model
    }

    /// Reads what's stored about earlier downloads.
    func restore() async {
        guard let store = model?.store else { return }
        if let json = await store.value(for: Self.infoKey), let data = json.data(using: .utf8) {
            info = try? JSONDecoder().decode(Info.self, from: data)
        }
        if info != nil, case .notDownloaded = state {
            state = .downloaded
        }
        storedSize = await store.size()
    }

    /// Downloads (or updates) the venue at the given tile zooms; −2…5 is full detail.
    /// About 15–25 MB for a large venue. Returns when done, failed or cancelled.
    public func download(zoomRange: ClosedRange<Int> = -2...5) async {
        guard !isDownloading, let model else { return }
        guard let store = model.store else {
            state = .failed(Failure.noStorage)
            return
        }
        state = .downloading(finished: 0, total: 0)

        // Start from fresh map data and locations, which also stores them.
        await model.load()
        guard let manifest = model.manifest, let loader = model.tiles?.loader, model.refreshError == nil else {
            state = .failed(model.refreshError ?? Failure.mapNotLoaded)
            return
        }

        let tiles = manifest.offlineTiles(contentBounds: model.locations?.contentBounds, zoomRange: zoomRange, scheme: model.tileScheme)
        let download = C3NavOfflineDownload(loader: loader, tiles: tiles, mapVersion: model.mapVersion)
        let background = C3NavBackgroundDownloads.begin(title: String(localized: "Downloading Map", bundle: .module), subtitle: model.client.baseURL.host() ?? "") { [weak self] in
            self?.cancel()
        }
        let task = Task {
            do {
                let result = try await download.run { finished, total in
                    await self.report(finished: finished, total: total, background: background)
                }
                if result.failed > 0 {
                    state = .failed(Failure.incomplete(failedTiles: result.failed))
                    background?.finish(success: false)
                } else {
                    let info = Info(
                        date: .now,
                        mapVersion: download.mapVersion,
                        tileCount: tiles.count,
                        minimumZoom: zoomRange.lowerBound,
                        maximumZoom: zoomRange.upperBound
                    )
                    self.info = info
                    if let data = try? JSONEncoder().encode(info) {
                        try? await store.setValue(String(decoding: data, as: UTF8.self), for: Self.infoKey)
                    }
                    state = .downloaded
                    background?.finish(success: true)
                }
            } catch {
                state = info == nil ? .notDownloaded : .downloaded
                background?.finish(success: false)
            }
            storedSize = await store.size()
        }
        self.task = task
        await task.value
        self.task = nil
    }

    /// Stops a running download. What's downloaded so far is kept.
    public func cancel() {
        task?.cancel()
    }

    /// Deletes stored tiles (downloaded and browsed). Map data and locations are kept, so
    /// the map still opens offline, just without tiles.
    public func delete() async {
        cancel()
        guard let store = model?.store else { return }
        try? await store.removeAllTiles()
        try? await store.setValue(nil, for: Self.infoKey)
        info = nil
        state = .notDownloaded
        storedSize = await store.size()
    }

    private func report(finished: Int, total: Int, background: C3NavBackgroundDownloads.Activity?) {
        guard isDownloading else { return }
        state = .downloading(finished: finished, total: total)
        background?.update(finished: finished, total: total)
    }
}
