import Foundation

/// Instance-wide display settings, from `/api/v2/map/settings/`.
public struct MapSettings: Hashable, Sendable, Decodable {
    /// The area the map should show when it first opens.
    public let initialBounds: MapRect?
    /// ID of the level the map should show when it first opens.
    public let initialLevel: Int?
    /// The optional coordinate grid (the "A1", "B2" squares on the web map).
    public let grid: Grid?
    /// Where tiles are served from. `nil` means the instance's own `/map/` path.
    public let tileServer: URL?

    public struct Grid: Hashable, Sendable, Decodable {
        public let rows: [Double]
        public let cols: [Double]
        public let invertX: Bool
        public let invertY: Bool
    }
}
