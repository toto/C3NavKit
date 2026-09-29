import Foundation

/// Identifies one raster tile of one level.
public struct TileCoordinate: Hashable, Sendable, CustomStringConvertible {
    public var level: Int
    public var z: Int
    public var x: Int
    public var y: Int

    public init(level: Int, z: Int, x: Int, y: Int) {
        self.level = level
        self.z = z
        self.x = x
        self.y = y
    }

    public var description: String { "\(level)/\(z)/\(x)/\(y)" }
}
