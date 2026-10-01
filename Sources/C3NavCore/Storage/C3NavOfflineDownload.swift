import Foundation

/// Downloads tiles into a ``C3NavStore`` for offline use.
///
/// Tiles already stored at the current map version are skipped, so an interrupted
/// download resumes where it stopped, and updating after map changes only re-checks
/// tiles (mostly cheap HTTP 304s). Runs a few requests at a time, to go easy on c3nav's
/// volunteer-run servers, and retries failed ones.
public struct C3NavOfflineDownload: Sendable {
    public struct Result: Sendable, Equatable {
        /// Tiles fetched, re-checked or already current.
        public var completed = 0
        /// Tiles that kept failing; downloading again retries them.
        public var failed = 0
        /// Tiles transferred, rather than skipped or confirmed unchanged.
        public var fetched = 0
    }

    public let loader: C3NavTileLoader
    public let tiles: [TileCoordinate]
    public let mapVersion: String?
    public var maxConcurrentRequests = 4
    public var attempts = 3
    /// Waits this long before the second attempt, twice as long before the third, and so
    /// on, giving a busy tile server (it renders tiles on demand and sometimes answers
    /// HTTP 500) time to recover.
    public var retryDelay: Duration = .seconds(1)

    public init(loader: C3NavTileLoader, tiles: [TileCoordinate], mapVersion: String?) {
        self.loader = loader
        self.tiles = tiles
        self.mapVersion = mapVersion
    }

    /// Runs the download, calling `progress` with the number of finished tiles (completed
    /// or failed) now and then. Throws `CancellationError` when cancelled.
    public func run(progress: @escaping @Sendable (_ finished: Int, _ total: Int) async -> Void) async throws -> Result {
        var result = Result()
        let total = tiles.count
        let reportEvery = max(total / 200, 1)
        await progress(0, total)

        try await withThrowingTaskGroup(of: TileOutcome.self) { group in
            var next = tiles.startIndex
            func addNext() {
                guard next < tiles.endIndex else { return }
                let tile = tiles[next]
                next += 1
                group.addTask { try await load(tile) }
            }
            for _ in 0..<maxConcurrentRequests {
                addNext()
            }
            while let outcome = try await group.next() {
                switch outcome {
                case .current: result.completed += 1
                case .fetched: result.completed += 1; result.fetched += 1
                case .failed: result.failed += 1
                }
                let finished = result.completed + result.failed
                if finished % reportEvery == 0 || finished == total {
                    await progress(finished, total)
                }
                addNext()
            }
        }
        return result
    }

    private enum TileOutcome: Sendable {
        case current, fetched, failed
    }

    private func load(_ tile: TileCoordinate) async throws -> TileOutcome {
        try Task.checkCancellation()
        if let stored = await loader.stored(tile, mapVersion: mapVersion), stored.isCurrent, mapVersion != nil {
            return .current
        }
        for attempt in 1...attempts {
            do {
                return try await loader.refresh(tile, mapVersion: mapVersion) == nil ? .current : .fetched
            } catch {
                try Task.checkCancellation()
                if attempt < attempts {
                    try await Task.sleep(for: retryDelay * attempt)
                }
            }
        }
        return .failed
    }
}
