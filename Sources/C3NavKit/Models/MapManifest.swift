import Foundation

/// Everything needed to start displaying a c3nav map.
public struct MapManifest: Hashable, Sendable {
    /// The extent of all map data.
    public let bounds: MapRect
    public let settings: MapSettings
    public let levels: [Level]
    /// Base URL for tile requests; see ``TileURLTemplate``.
    public let tileServer: URL

    public init(bounds: MapRect, settings: MapSettings, levels: [Level], tileServer: URL) {
        self.bounds = bounds
        self.settings = settings
        self.levels = levels
        self.tileServer = tileServer
    }

    /// Levels to offer in a level picker, top floor first.
    public var selectableLevels: [Level] {
        levels
            .filter { !$0.isIntermediate }
            .sorted { $0.baseAltitude > $1.baseAltitude }
    }

    /// The level to show first.
    public var initialLevel: Level? {
        levels.first { $0.id == settings.initialLevel } ?? selectableLevels.last
    }

    /// The area to show first.
    public var initialBounds: MapRect {
        settings.initialBounds ?? bounds
    }
}
