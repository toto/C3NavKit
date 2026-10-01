import Foundation

/// An axis-aligned rectangle in map coordinates (meters, `y` up).
public struct MapRect: Hashable, Sendable {
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX
        self.minY = minY
        self.maxX = maxX
        self.maxY = maxY
    }

    public init(min: MapPoint, max: MapPoint) {
        self.init(minX: min.x, minY: min.y, maxX: max.x, maxY: max.y)
    }

    public var width: Double { maxX - minX }
    public var height: Double { maxY - minY }
    public var center: MapPoint { MapPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2) }

    public func contains(_ point: MapPoint) -> Bool {
        (minX...maxX).contains(point.x) && (minY...maxY).contains(point.y)
    }

    public func intersects(_ other: MapRect) -> Bool {
        minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
    }

    /// The smallest rectangle containing both.
    public func union(_ other: MapRect) -> MapRect {
        MapRect(
            minX: Swift.min(minX, other.minX),
            minY: Swift.min(minY, other.minY),
            maxX: Swift.max(maxX, other.maxX),
            maxY: Swift.max(maxY, other.maxY)
        )
    }

    /// Shrinks the rectangle by `dx` and `dy` on each side, or grows it for negative values.
    public func insetBy(dx: Double, dy: Double) -> MapRect {
        MapRect(minX: minX + dx, minY: minY + dy, maxX: maxX - dx, maxY: maxY - dy)
    }

    /// The overlapping area, or `nil` if the rectangles don't intersect.
    public func intersection(_ other: MapRect) -> MapRect? {
        guard intersects(other) else { return nil }
        return MapRect(
            minX: Swift.max(minX, other.minX),
            minY: Swift.max(minY, other.minY),
            maxX: Swift.min(maxX, other.maxX),
            maxY: Swift.min(maxY, other.maxY)
        )
    }
}

extension MapRect: Codable {
    // The API encodes rectangles as `[[minX, minY], [maxX, maxY]]`.
    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        let min = try container.decode(MapPoint.self)
        let max = try container.decode(MapPoint.self)
        self.init(min: min, max: max)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(MapPoint(x: minX, y: minY))
        try container.encode(MapPoint(x: maxX, y: maxY))
    }
}
