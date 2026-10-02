import Foundation

/// A point in c3nav map coordinates.
///
/// Every c3nav instance uses its own flat, metric coordinate system: one unit is one
/// meter, `x` grows to the right and `y` grows *upwards* (unlike screen coordinates).
public struct MapPoint: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = MapPoint(x: 0, y: 0)

    /// The distance to another point, in meters.
    public func distance(to other: MapPoint) -> Double {
        hypot(other.x - x, other.y - y)
    }
}

extension MapPoint: Codable {
    // The API encodes points as `[x, y]`.
    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        x = try container.decode(Double.self)
        y = try container.decode(Double.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(x)
        try container.encode(y)
    }
}
