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

    /// Where the venue is: the area covered by locations (see
    /// ``LocationCatalog/contentBounds``) and the initial view, with a 10 % margin.
    public func venueBounds(contentBounds: MapRect?) -> MapRect {
        let venue = contentBounds.map { $0.union(initialBounds) } ?? initialBounds
        let margin = max(venue.width, venue.height) * 0.1
        return venue.insetBy(dx: -margin, dy: -margin)
    }

    /// The tiles covering the venue on every selectable level, coarsest first: what an
    /// offline download fetches.
    public func offlineTiles(contentBounds: MapRect?, zoomRange: ClosedRange<Int>, scheme: TileScheme = .c3nav) -> [TileCoordinate] {
        let area = venueBounds(contentBounds: contentBounds)
        let zooms = max(zoomRange.lowerBound, scheme.zoomRange.lowerBound)...min(zoomRange.upperBound, scheme.zoomRange.upperBound)
        return zooms.flatMap { zoom in
            selectableLevels.flatMap { level in scheme.tiles(covering: area, zoom: zoom, level: level.id) }
        }
    }
}
