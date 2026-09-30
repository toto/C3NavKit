#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Where a pin's label sits relative to its icon.
public enum LabelPosition: Hashable, Sendable, CaseIterable {
    case right
    case left
    case below
    case above
}

/// How much space a marker takes on screen, in points.
public struct MarkerFootprint: Hashable, Sendable {
    /// Diameter of the round icon, centered on the marker's point. Zero for
    /// ``MapMarker/Style/label`` markers, whose label is centered on the point instead.
    public var iconDiameter: Double
    /// Size of the title, or `nil` for none.
    public var labelSize: CGSize?
    /// Space between icon and label.
    public var labelSpacing: Double

    public init(iconDiameter: Double, labelSize: CGSize?, labelSpacing: Double = 4) {
        self.iconDiameter = iconDiameter
        self.labelSize = labelSize
        self.labelSpacing = labelSpacing
    }
}

/// A marker the layout decided to show, and where its parts go. Frames are in points,
/// relative to the marker's point on screen, with `y` pointing down.
public struct MarkerPlacement: Identifiable, Hashable, Sendable {
    public let marker: MapMarker
    /// Where the label sits relative to the icon. `nil` if only the icon fits, and for
    /// ``MapMarker/Style/label`` markers.
    public let labelPosition: LabelPosition?
    public let iconFrame: CGRect?
    public let labelFrame: CGRect?
    /// Everything the marker covers. Always contains the marker's point.
    public let frame: CGRect

    public var id: Int { marker.id }
}

/// Decides which markers to show at a zoom, and where their labels go, so that none
/// overlap.
///
/// Markers claim space one after another, in ``MapMarker/precedes(_:atZoom:selectedID:)``
/// order. A pin tries its label right, left, below and above its icon, then the icon
/// alone; a label-style marker only has its centered label. The first option that
/// doesn't overlap any marker placed before is taken. If none fits, the marker is hidden.
/// So a marker only ever gives way to markers that come before it.
///
/// A layout only depends on distances on screen, not on where the view is, so it stays
/// valid while panning. And since every marker's frame contains its point, markers only
/// move apart when zooming in: a layout for one zoom has no overlaps at higher zooms.
public struct MarkerLayoutEngine: Sendable {
    /// Label positions pins try, in order.
    public var labelPositions: [LabelPosition] = [.right, .left, .below, .above]
    /// Whether pins whose label doesn't fit anywhere may show just their icon.
    public var allowsIconOnly = true
    /// Minimum gap between markers, in points.
    public var spacing: Double = 2

    public init() {}

    public func layout(
        _ markers: [MapMarker],
        zoom: Double,
        selectedID: Int? = nil,
        footprint: (MapMarker) -> MarkerFootprint
    ) -> [MarkerPlacement] {
        let pointsPerMeter = pow(2, zoom)
        let candidates = markers
            .filter { $0.isVisible(atZoom: zoom) || $0.id == selectedID }
            .sorted { $0.precedes($1, atZoom: zoom, selectedID: selectedID) }

        var occupied = CollisionGrid()
        var placements: [MarkerPlacement] = []
        for marker in candidates {
            // Screen coordinates at this zoom, up to a translation.
            let anchor = CGPoint(x: marker.point.x * pointsPerMeter, y: -marker.point.y * pointsPerMeter)
            for option in options(for: marker, footprint: footprint(marker)) {
                let frame = option.frame.offsetBy(dx: anchor.x, dy: anchor.y)
                guard !occupied.intersects(frame.insetBy(dx: -spacing, dy: -spacing)) else { continue }
                occupied.insert(frame)
                placements.append(option)
                break
            }
        }
        return placements
    }

    /// Everything a marker could look like, best first.
    func options(for marker: MapMarker, footprint: MarkerFootprint) -> [MarkerPlacement] {
        let diameter = footprint.iconDiameter
        guard diameter > 0 else {
            guard let size = footprint.labelSize else { return [] }
            let label = CGRect(origin: CGPoint(x: -size.width / 2, y: -size.height / 2), size: size)
            return [MarkerPlacement(marker: marker, labelPosition: nil, iconFrame: nil, labelFrame: label, frame: label)]
        }

        let icon = CGRect(x: -diameter / 2, y: -diameter / 2, width: diameter, height: diameter)
        var options: [MarkerPlacement] = []
        if let size = footprint.labelSize {
            for position in labelPositions {
                let label = labelFrame(at: position, size: size, iconDiameter: diameter, spacing: footprint.labelSpacing)
                options.append(MarkerPlacement(marker: marker, labelPosition: position, iconFrame: icon, labelFrame: label, frame: icon.union(label)))
            }
        }
        if allowsIconOnly || footprint.labelSize == nil {
            options.append(MarkerPlacement(marker: marker, labelPosition: nil, iconFrame: icon, labelFrame: nil, frame: icon))
        }
        return options
    }

    private func labelFrame(at position: LabelPosition, size: CGSize, iconDiameter: Double, spacing: Double) -> CGRect {
        let radius = iconDiameter / 2
        let origin: CGPoint = switch position {
        case .right: CGPoint(x: radius + spacing, y: -size.height / 2)
        case .left: CGPoint(x: -radius - spacing - size.width, y: -size.height / 2)
        case .below: CGPoint(x: -size.width / 2, y: radius + spacing)
        case .above: CGPoint(x: -size.width / 2, y: -radius - spacing - size.height)
        }
        return CGRect(origin: origin, size: size)
    }
}

/// Rectangles bucketed into a uniform grid, for fast overlap checks.
private struct CollisionGrid {
    private struct Cell: Hashable {
        let x: Int
        let y: Int
    }

    private let cellSize = 128.0
    private var frames: [CGRect] = []
    private var cells: [Cell: [Int]] = [:]

    func intersects(_ rect: CGRect) -> Bool {
        for cell in cells(covering: rect) {
            for index in cells[cell, default: []] where frames[index].intersects(rect) {
                return true
            }
        }
        return false
    }

    mutating func insert(_ rect: CGRect) {
        frames.append(rect)
        for cell in cells(covering: rect) {
            cells[cell, default: []].append(frames.count - 1)
        }
    }

    private func cells(covering rect: CGRect) -> [Cell] {
        let columns = Int((rect.minX / cellSize).rounded(.down))...Int((rect.maxX / cellSize).rounded(.down))
        let rows = Int((rect.minY / cellSize).rounded(.down))...Int((rect.maxY / cellSize).rounded(.down))
        return rows.flatMap { y in columns.map { x in Cell(x: x, y: y) } }
    }
}
