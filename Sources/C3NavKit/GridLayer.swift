import C3NavCore
import SwiftUI

/// Draws the coordinate grid: its lines, and the column letters and row numbers along the
/// top and leading edges of the view, like on the c3nav website.
struct GridLayer: View {
    let viewport: MapViewport
    let grid: MapSettings.Grid
    /// Parts of the view covered by bars and the like; labels stay clear of them.
    let insets: EdgeInsets
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { context, size in
            guard let bounds = grid.bounds else { return }
            let frame = viewport.screenRect(for: bounds, in: size)
            let visible = frame.intersection(CGRect(origin: .zero, size: size))
            guard !visible.isNull else { return }

            var lines = Path()
            for x in grid.columnLines {
                let screenX = viewport.screenPoint(for: MapPoint(x: x, y: bounds.minY), in: size).x
                guard screenX >= 0, screenX <= size.width else { continue }
                lines.move(to: CGPoint(x: screenX, y: visible.minY))
                lines.addLine(to: CGPoint(x: screenX, y: visible.maxY))
            }
            for y in grid.rowLines {
                let screenY = viewport.screenPoint(for: MapPoint(x: bounds.minX, y: y), in: size).y
                guard screenY >= 0, screenY <= size.height else { continue }
                lines.move(to: CGPoint(x: visible.minX, y: screenY))
                lines.addLine(to: CGPoint(x: visible.maxX, y: screenY))
            }
            context.stroke(lines, with: .color(.primary.opacity(0.3)), lineWidth: 1)

            // Labels sit at the edges of the uncovered part of the view, each in the
            // middle of what's visible of its column or row.
            let uncovered = CGRect(
                x: insets.leading,
                y: insets.top,
                width: size.width - insets.leading - insets.trailing,
                height: size.height - insets.top - insets.bottom
            )
            let labelArea = frame.intersection(uncovered)
            guard !labelArea.isNull, labelArea.width >= Self.labelSpace, labelArea.height >= Self.labelSpace else { return }

            for column in grid.columnBands {
                let from = viewport.screenPoint(for: MapPoint(x: column.range.lowerBound, y: bounds.minY), in: size).x
                let to = viewport.screenPoint(for: MapPoint(x: column.range.upperBound, y: bounds.minY), in: size).x
                let start = max(from, labelArea.minX), end = min(to, labelArea.maxX)
                guard end - start >= Self.labelSpace else { continue }
                draw(column.label, at: CGPoint(x: (start + end) / 2, y: labelArea.minY + Self.labelSpace / 2), in: &context)
            }
            for row in grid.rowBands {
                // Screen y points down, so the row's upper bound is its top.
                let from = viewport.screenPoint(for: MapPoint(x: bounds.minX, y: row.range.upperBound), in: size).y
                let to = viewport.screenPoint(for: MapPoint(x: bounds.minX, y: row.range.lowerBound), in: size).y
                let start = max(from, labelArea.minY), end = min(to, labelArea.maxY)
                guard end - start >= Self.labelSpace else { continue }
                draw(row.label, at: CGPoint(x: labelArea.minX + Self.labelSpace / 2, y: (start + end) / 2), in: &context)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The room a label needs along its edge.
    private static let labelSpace: CGFloat = 24

    private func draw(_ label: String, at center: CGPoint, in context: inout GraphicsContext) {
        let text = context.resolve(Text(label).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.primary))
        let textSize = text.measure(in: CGSize(width: 100, height: 100))
        let badge = CGRect(
            x: center.x - textSize.width / 2 - 5,
            y: center.y - textSize.height / 2 - 2,
            width: textSize.width + 10,
            height: textSize.height + 4
        )
        context.fill(Path(roundedRect: badge, cornerRadius: badge.height / 2), with: .color(Color.c3navBackground(colorScheme).opacity(0.85)))
        context.draw(text, at: center)
    }
}

/// A scale bar: a round distance and how long it is on the map.
struct ScaleBar: View {
    let pointsPerMeter: Double

    var body: some View {
        let scale = MapScale(pointsPerMeter: pointsPerMeter)
        let distance = Measurement(value: scale.meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided))
        VStack(alignment: .leading, spacing: 2) {
            Text(distance)
                .font(.caption2.monospacedDigit())
            // A line with a tick at each end.
            Path { path in
                path.move(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: 0, y: 5))
                path.addLine(to: CGPoint(x: scale.width, y: 5))
                path.addLine(to: CGPoint(x: scale.width, y: 0))
            }
            .stroke(.primary, lineWidth: 1.5)
            .frame(width: scale.width, height: 5)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement()
        .accessibilityLabel(Text("Scale", bundle: .module))
        .accessibilityValue(distance)
    }
}

#Preview {
    ScaleBar(pointsPerMeter: 2.5)
        .padding()
}
