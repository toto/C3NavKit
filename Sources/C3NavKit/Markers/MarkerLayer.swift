import C3NavCore
import SwiftUI

/// Shows the markers of a level on top of the tiles.
struct MarkerLayer: View, Animatable {
    var viewport: MapViewport
    let model: C3NavMapModel
    let levelID: Int
    let size: CGSize

    @Environment(\.c3navMarkerStyle) private var style

    nonisolated var animatableData: MapViewport.AnimatableData {
        get { viewport.animatableData }
        set { viewport.animatableData = newValue }
    }

    var body: some View {
        // Lay out at the zoom actually on screen, which differs from the model's while
        // animating, so markers never overlap mid-animation.
        let placements = model.markerPlacements(onLevel: levelID, atZoom: viewport.zoom)
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -40, dy: -40)
        let visibleMarkers = placements.compactMap { placement -> VisibleMarker? in
            let point = viewport.screenPoint(for: placement.marker.point, in: size)
            let frame = placement.frame.offsetBy(dx: point.x, dy: point.y)
            return frame.intersects(bounds) ? VisibleMarker(placement: placement, center: CGPoint(x: frame.midX, y: frame.midY)) : nil
        }

        ZStack(alignment: .topLeading) {
            ForEach(visibleMarkers) { visible in
                let placement = visible.placement
                MarkerView(
                    placement: placement,
                    isSelected: placement.id == model.selectedLocationID,
                    style: style,
                    showsFrame: model.showsMarkerFrames
                )
                .onTapGesture {
                    model.selectedLocationID = placement.id
                }
                .position(visible.center)
                // Markers move with the map; only showing and hiding them is animated.
                .animation(nil, value: visible.center)
                .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.2), value: visibleMarkers.map(\.placement))
    }

    private struct VisibleMarker: Identifiable {
        let placement: MarkerPlacement
        let center: CGPoint

        var id: Int { placement.id }
    }
}

/// A pin with its label, or a bare label, sized to its placement's frame.
struct MarkerView: View {
    let placement: MarkerPlacement
    let isSelected: Bool
    let style: MarkerStyle
    let showsFrame: Bool

    var body: some View {
        let marker = placement.marker
        let frame = placement.frame
        let color = style.color(marker)

        ZStack {
            if let iconFrame = placement.iconFrame {
                MarkerIcon(symbolName: style.symbolName(marker), color: color, diameter: iconFrame.width)
                    .position(x: iconFrame.midX - frame.minX, y: iconFrame.midY - frame.minY)
            }
            if let labelFrame = placement.labelFrame {
                let font = MarkerMetrics.labelFont(for: marker, isSelected: isSelected)
                MarkerLabel(
                    title: marker.title,
                    font: font.font,
                    color: marker.style == .label ? Color(white: 0.35) : color,
                    alignment: alignment(for: placement.labelPosition)
                )
                .frame(width: labelFrame.width, height: labelFrame.height, alignment: frameAlignment(for: placement.labelPosition))
                .position(x: labelFrame.midX - frame.minX, y: labelFrame.midY - frame.minY)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .overlay {
            if showsFrame {
                Rectangle().strokeBorder(.red.opacity(0.6), lineWidth: 0.5)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(marker.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func alignment(for position: LabelPosition?) -> TextAlignment {
        switch position {
        case .right: .leading
        case .left: .trailing
        case .below, .above, nil: .center
        }
    }

    private func frameAlignment(for position: LabelPosition?) -> Alignment {
        switch position {
        case .right: .leading
        case .left: .trailing
        case .below: .top
        case .above: .bottom
        case nil: .center
        }
    }
}

/// A colored circle with a white symbol, like Apple Maps' points of interest.
private struct MarkerIcon: View {
    let symbolName: String
    let color: Color
    let diameter: CGFloat

    var body: some View {
        Circle()
            .fill(color)
            .overlay {
                Image(systemName: symbolName)
                    .font(.system(size: diameter * 0.48, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .overlay {
                Circle().strokeBorder(.white, lineWidth: diameter > MarkerMetrics.iconDiameter ? 2 : 1.5)
            }
            .frame(width: diameter, height: diameter)
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
    }
}

/// Text in a darker shade of the pin color, with a white halo to stay legible on the map.
private struct MarkerLabel: View {
    let title: String
    let font: Font
    let color: Color
    let alignment: TextAlignment

    var body: some View {
        Text(title)
            .font(font)
            .foregroundStyle(color)
            .brightness(-0.25)
            .multilineTextAlignment(alignment)
            .lineLimit(MarkerMetrics.maxLabelLines)
            .shadow(color: .white, radius: 1)
            .shadow(color: .white, radius: 1)
    }
}
