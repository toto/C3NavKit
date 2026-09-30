import Foundation

/// How c3nav slices a level into raster tiles.
///
/// c3nav's web frontend uses Leaflet's `CRS.Simple`: at zoom `z` one map meter spans
/// `2^z` pixels and tiles are 256 px squares. Tile rows count *downwards* from `y = 0`,
/// so tiles covering positive `y` have negative row indices. Tile images are 257 px wide
/// because they overlap their neighbours by one pixel to hide seams.
public struct TileScheme: Hashable, Sendable {
    /// Edge length of a tile in pixels, excluding the overlap.
    public var tileSize: Double
    /// Zoom levels the tile server renders.
    public var zoomRange: ClosedRange<Int>

    public init(tileSize: Double = 256, zoomRange: ClosedRange<Int> = -2...5) {
        self.tileSize = tileSize
        self.zoomRange = zoomRange
    }

    public static let c3nav = TileScheme()

    /// The tile zoom to request for a (fractional) display zoom.
    public func tileZoom(for zoom: Double) -> Int {
        let rounded = Int(zoom.rounded())
        return min(max(rounded, zoomRange.lowerBound), zoomRange.upperBound)
    }

    /// Edge length of a tile at `zoom`, in meters.
    public func tileSpan(atZoom zoom: Int) -> Double {
        tileSize / pow(2, Double(zoom))
    }

    /// The map area covered by a tile.
    public func rect(for tile: TileCoordinate) -> MapRect {
        let span = tileSpan(atZoom: tile.z)
        return MapRect(
            minX: Double(tile.x) * span,
            minY: -Double(tile.y + 1) * span,
            maxX: Double(tile.x + 1) * span,
            maxY: -Double(tile.y) * span
        )
    }

    /// All tiles of `level` at `zoom` that intersect `rect`.
    public func tiles(covering rect: MapRect, zoom: Int, level: Int) -> [TileCoordinate] {
        let span = tileSpan(atZoom: zoom)
        let columns = Int((rect.minX / span).rounded(.down))..<Int((rect.maxX / span).rounded(.up))
        let rows = Int((-rect.maxY / span).rounded(.down))..<Int((-rect.minY / span).rounded(.up))
        return rows.flatMap { y in
            columns.map { x in TileCoordinate(level: level, z: zoom, x: x, y: y) }
        }
    }
}
