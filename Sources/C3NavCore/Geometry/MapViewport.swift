import Foundation

/// The part of the map a view shows: which map point sits in the middle, and how far
/// it's zoomed in.
///
/// Zoom follows c3nav's web frontend (Leaflet `CRS.Simple`): at zoom `z`, one map meter
/// spans `2^z` points.
public struct MapViewport: Hashable, Sendable {
    public var center: MapPoint
    public var zoom: Double

    public init(center: MapPoint, zoom: Double) {
        self.center = center
        self.zoom = zoom
    }

    public var pointsPerMeter: Double { pow(2, zoom) }

    /// Converts a map point to a point in a view of the given size.
    public func screenPoint(for point: MapPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: size.width / 2 + (point.x - center.x) * pointsPerMeter,
            y: size.height / 2 - (point.y - center.y) * pointsPerMeter
        )
    }

    /// Converts a point in a view of the given size to a map point.
    public func mapPoint(for screenPoint: CGPoint, in size: CGSize) -> MapPoint {
        MapPoint(
            x: center.x + (screenPoint.x - size.width / 2) / pointsPerMeter,
            y: center.y - (screenPoint.y - size.height / 2) / pointsPerMeter
        )
    }

    /// Converts a map rectangle to a rectangle in view coordinates.
    public func screenRect(for rect: MapRect, in size: CGSize) -> CGRect {
        let origin = screenPoint(for: MapPoint(x: rect.minX, y: rect.maxY), in: size)
        let extent = CGSize(width: CGFloat(rect.width * pointsPerMeter), height: CGFloat(rect.height * pointsPerMeter))
        return CGRect(origin: origin, size: extent)
    }

    /// This viewport after dragging the map content by `translation` points.
    public func panned(by translation: CGSize) -> MapViewport {
        var viewport = self
        viewport.center.x -= Double(translation.width) / pointsPerMeter
        viewport.center.y += Double(translation.height) / pointsPerMeter
        return viewport
    }

    /// This viewport at another zoom, keeping the map point under `anchor` in place.
    public func zoomed(to zoom: Double, keeping anchor: CGPoint, in size: CGSize) -> MapViewport {
        let anchorPoint = mapPoint(for: anchor, in: size)
        var viewport = MapViewport(center: center, zoom: zoom)
        viewport.center = MapPoint(
            x: anchorPoint.x - Double(anchor.x - size.width / 2) / viewport.pointsPerMeter,
            y: anchorPoint.y + Double(anchor.y - size.height / 2) / viewport.pointsPerMeter
        )
        return viewport
    }

    /// The viewport `fraction` of the way to `other`.
    ///
    /// Interpolates the scale and center × scale linearly, rather than zoom and center:
    /// then a map point that has the same screen position at both ends (like a
    /// double-tapped point) keeps it all the way.
    public func interpolated(to other: MapViewport, fraction: Double) -> MapViewport {
        func interpolate(_ from: Double, _ to: Double) -> Double {
            from + (to - from) * fraction
        }
        let fromScale = pointsPerMeter
        let toScale = other.pointsPerMeter
        let scale = interpolate(fromScale, toScale)
        return MapViewport(
            center: MapPoint(
                x: interpolate(center.x * fromScale, other.center.x * toScale) / scale,
                y: interpolate(center.y * fromScale, other.center.y * toScale) / scale
            ),
            zoom: log2(scale)
        )
    }

    /// The map area covered by a view of the given size.
    public func visibleRect(in size: CGSize) -> MapRect {
        let halfWidth = size.width / 2 / pointsPerMeter
        let halfHeight = size.height / 2 / pointsPerMeter
        return MapRect(
            minX: center.x - halfWidth,
            minY: center.y - halfHeight,
            maxX: center.x + halfWidth,
            maxY: center.y + halfHeight
        )
    }

    /// The viewport that shows all of `rect` in a view of the given size.
    public static func fitting(_ rect: MapRect, in size: CGSize, padding: Double = 20) -> MapViewport {
        let availableWidth = max(size.width - 2 * padding, 1)
        let availableHeight = max(size.height - 2 * padding, 1)
        let scale = min(availableWidth / max(rect.width, 1), availableHeight / max(rect.height, 1))
        return MapViewport(center: rect.center, zoom: log2(scale))
    }
}
