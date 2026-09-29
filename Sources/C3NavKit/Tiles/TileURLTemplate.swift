import Foundation

/// Builds tile image URLs relative to an instance's tile server.
///
/// Supported placeholders: `{level}`, `{z}`, `{x}`, `{y}`.
public struct TileURLTemplate: Hashable, Sendable {
    public var pattern: String

    public init(_ pattern: String) {
        self.pattern = pattern
    }

    /// `{level}/{z}/{x}/{y}.png`, served by every c3nav instance we've seen so far.
    public static let png = TileURLTemplate("{level}/{z}/{x}/{y}.png")

    /// `{level}/{z}/{x}/{y}/{theme}.webp`, served by newer c3nav versions, which support
    /// alternative map themes.
    public static func webp(theme: Int = 0) -> TileURLTemplate {
        TileURLTemplate("{level}/{z}/{x}/{y}/\(theme).webp")
    }

    public func path(for tile: TileCoordinate) -> String {
        pattern
            .replacingOccurrences(of: "{level}", with: String(tile.level))
            .replacingOccurrences(of: "{z}", with: String(tile.z))
            .replacingOccurrences(of: "{x}", with: String(tile.x))
            .replacingOccurrences(of: "{y}", with: String(tile.y))
    }

    public func url(for tile: TileCoordinate, tileServer: URL) -> URL {
        tileServer.appending(path: path(for: tile))
    }
}
