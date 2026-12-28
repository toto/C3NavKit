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
                    model.markerTapped(locationID: placement.id)
                }
                .position(visible.center)
                // Markers move with the map; only showing and hiding them is animated.
                .animation(nil, value: visible.center)
                .transition(.opacity)
            }
        }
        // Flexible rather than fixed at `size`: a fixed size would be the least the map
        // can shrink to, which on the Mac, where `size` includes the area beneath the
        // toolbar, makes the window grow without end.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

    /// Bridge the icon's old size and the label's old spot while the layout changes, e.g.
    /// on selection, then spring to the new ones.
    @State private var iconScale: CGFloat = 1
    @State private var labelOffset: CGSize = .zero
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let marker = placement.marker
        let frame = placement.frame
        let color = style.color(marker)

        ZStack {
            if let iconFrame = placement.iconFrame {
                MarkerIcon(
                    symbolName: style.symbolName(marker),
                    color: color,
                    diameter: iconFrame.width,
                    badge: marker.style == .pin ? style.badge(marker) : nil
                )
                    .scaleEffect(iconScale)
                    .position(x: iconFrame.midX - frame.minX, y: iconFrame.midY - frame.minY)
            }
            if let labelFrame = placement.labelFrame {
                let font = MarkerMetrics.labelFont(for: marker, isSelected: isSelected)
                MarkerLabel(
                    title: marker.title,
                    font: font.font,
                    color: marker.style == .label ? Color(white: colorScheme == .dark ? 0.9 : 0.15) : color,
                    alignment: alignment(for: placement.labelPosition)
                )
                .frame(width: labelFrame.width, height: labelFrame.height, alignment: frameAlignment(for: placement.labelPosition))
                .offset(labelOffset)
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
        .onChange(of: placement) { old, new in
            animateChange(from: old, to: new)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(marker.title)
        .accessibilityValue(marker.isFavorite ? Text("Favorite", bundle: .module) : Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Starts from how the marker looked before (the icon's size, and the label's spot if
    /// it stayed on the same side) and springs to the new layout.
    private func animateChange(from old: MarkerPlacement, to new: MarkerPlacement) {
        if let oldIcon = old.iconFrame, let newIcon = new.iconFrame, oldIcon.width != newIcon.width {
            iconScale = oldIcon.width / newIcon.width
        }
        if let oldLabel = old.labelFrame, let newLabel = new.labelFrame, old.labelPosition == new.labelPosition {
            labelOffset = CGSize(width: oldLabel.midX - newLabel.midX, height: oldLabel.midY - newLabel.midY)
        }
        withAnimation(.spring(duration: 0.35, bounce: 0.35)) {
            iconScale = 1
            labelOffset = .zero
        }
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

/// A colored circle with a white symbol, like Apple Maps' points of interest. Its ring is
/// a darker shade of the color, or a lighter one on the dark map.
struct MarkerIcon: View {
    let symbolName: String
    let color: Color
    let diameter: CGFloat
    var badge: MarkerBadge?

    var body: some View {
        Circle()
            .fill(color)
            .overlay {
                Image(systemName: symbolName)
                    .font(.system(size: diameter * 0.48, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .overlay {
                Circle().strokeBorder(RingStyle(color: color), lineWidth: diameter > MarkerMetrics.iconDiameter ? 2 : 1.5)
            }
            .frame(width: diameter, height: diameter)
            .overlay {
                if let badge {
                    // Centered on the circle's edge, at the top trailing diagonal.
                    MarkerBadgeView(badge: badge, diameter: max(diameter * 0.5, 12))
                        .position(x: diameter * 0.85, y: diameter * 0.15)
                }
            }
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
    }
}

/// A badge's circle and symbol, set off from the pin and the map by a white ring, like
/// the pin's own ring.
private struct MarkerBadgeView: View {
    let badge: MarkerBadge
    let diameter: CGFloat

    var body: some View {
        Circle()
            .fill(badge.color)
            .overlay {
                Image(systemName: badge.symbolName)
                    .font(.system(size: diameter * 0.6, weight: .bold))
                    .foregroundStyle(badge.foregroundColor)
            }
            .padding(1.5)
            .background(Circle().fill(.white))
            .frame(width: diameter + 3, height: diameter + 3)
            .shadow(color: .black.opacity(0.35), radius: 1, y: 0.5)
    }
}

/// The pin color mixed with black, or with white on the dark map.
private struct RingStyle: ShapeStyle {
    let color: Color

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        let color = color.resolve(in: environment)
        let isDark = environment.colorScheme == .dark
        let target: Float = isDark ? 1 : 0
        let share: Float = isDark ? 0.3 : 0.45
        return Color.Resolved(
            colorSpace: .sRGBLinear,
            red: color.linearRed + (target - color.linearRed) * share,
            green: color.linearGreen + (target - color.linearGreen) * share,
            blue: color.linearBlue + (target - color.linearBlue) * share,
            opacity: color.opacity
        )
    }
}

/// Text in a darker shade of the pin color, with a white halo to stay legible on the map;
/// on the dark map, a lighter shade with a dark halo.
private struct MarkerLabel: View {
    let title: String
    let font: Font
    let color: Color
    let alignment: TextAlignment
    @Environment(\.self) private var environment

    var body: some View {
        let isDark = environment.colorScheme == .dark
        let halo = isDark ? Color.c3navBackground(.dark) : .white
        Text(title)
            .font(font)
            .foregroundStyle(Color(MarkerStyle.readableTextColor(for: color.resolve(in: environment), onDarkMap: isDark)))
            .multilineTextAlignment(alignment)
            .lineLimit(MarkerMetrics.maxLabelLines)
            .shadow(color: halo, radius: 1)
            .shadow(color: halo, radius: 1)
    }
}
