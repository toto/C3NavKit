import C3NavCore
import SwiftUI

/// How ``C3NavMapView`` draws the user position. Set it with
/// `.c3navUserPositionStyle(_:)`.
public struct C3NavUserPositionStyle: Sendable {
    /// The dot's and the accuracy circle's color. `nil` uses the tint, like Maps' blue.
    public var color: Color?
    /// The dot's diameter in points, white ring included.
    public var dotSize: CGFloat
    /// How opaque the accuracy circle's fill is.
    public var accuracyOpacity: Double
    /// How visible the position is while another level is shown.
    public var otherLevelOpacity: Double

    public init(color: Color? = nil, dotSize: CGFloat = 20, accuracyOpacity: Double = 0.15, otherLevelOpacity: Double = 0.35) {
        self.color = color
        self.dotSize = dotSize
        self.accuracyOpacity = accuracyOpacity
        self.otherLevelOpacity = otherLevelOpacity
    }

    public static let standard = C3NavUserPositionStyle()
}

extension EnvironmentValues {
    @Entry var c3navUserPositionStyle = C3NavUserPositionStyle.standard
}

extension View {
    /// Sets how ``C3NavMapView`` draws the user position (``C3NavMapModel/userPosition``).
    public func c3navUserPositionStyle(_ style: C3NavUserPositionStyle) -> some View {
        environment(\.c3navUserPositionStyle, style)
    }
}

/// How large the accuracy circle of a position is, in points, or `nil` if there's no
/// circle to draw: without a precision, or when it would hide behind the dot.
func accuracyRadius(of position: C3NavPosition, pointsPerMeter: Double, dotSize: CGFloat) -> CGFloat? {
    guard let precision = position.precision, precision > 0 else { return nil }
    let radius = CGFloat(precision * pointsPerMeter)
    return radius > dotSize / 2 ? radius : nil
}

/// The translucent circle around the user position, as large as its precision. Beneath
/// the markers, like in Maps.
struct UserPositionAccuracy: View {
    let viewport: MapViewport
    let position: C3NavPosition
    let levelID: Int
    let size: CGSize

    @Environment(\.c3navUserPositionStyle) private var style

    var body: some View {
        if let radius = accuracyRadius(of: position, pointsPerMeter: viewport.pointsPerMeter, dotSize: style.dotSize) {
            let color = style.color ?? Color.accentColor
            Circle()
                .fill(color.opacity(style.accuracyOpacity))
                .stroke(color.opacity(min(style.accuracyOpacity * 2.5, 1)), lineWidth: 1)
                .frame(width: radius * 2, height: radius * 2)
                .position(viewport.screenPoint(for: position.point, in: size))
                .opacity(position.levelID == levelID ? 1 : style.otherLevelOpacity)
                // New positions glide there, like in Maps.
                .animation(.easeInOut(duration: 0.4), value: position)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// The dot at the user position, above the markers.
struct UserPositionDot: View {
    let viewport: MapViewport
    let position: C3NavPosition
    let levelID: Int
    let size: CGSize
    /// Without it, taps go through to the map.
    var onTap: (@MainActor () -> Void)?

    @Environment(\.c3navUserPositionStyle) private var style

    /// The dot is small, so taps right next to it count too.
    private static let minimumTapSize: CGFloat = 44

    var body: some View {
        let color = style.color ?? Color.accentColor
        let ring = max(style.dotSize * 0.15, 2)
        Circle()
            .fill(.white)
            .overlay {
                Circle()
                    .fill(color)
                    .padding(ring)
            }
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            .frame(width: style.dotSize, height: style.dotSize)
            .padding(max((Self.minimumTapSize - style.dotSize) / 2, 0))
            .contentShape(Circle())
            .onTapGesture {
                onTap?()
            }
            .allowsHitTesting(onTap != nil)
            .accessibilityElement()
            .accessibilityLabel(Text("Your Position", bundle: .module))
            .accessibilityValue(Text(position.subtitle))
            .accessibilityAddTraits(onTap != nil ? .isButton : [])
            .accessibilityAction {
                onTap?()
            }
            .position(viewport.screenPoint(for: position.point, in: size))
            .opacity(position.levelID == levelID ? 1 : style.otherLevelOpacity)
            .animation(.easeInOut(duration: 0.4), value: position)
    }
}
