import C3NavCore
import SwiftUI

/// How markers look: their color, icon and badge.
///
/// ```swift
/// C3NavMapView(model: model)
///     .c3navMarkerStyle(MarkerStyle(
///         color: { $0.groupPriority >= 180 ? .red : MarkerStyle.standardColor(for: $0) },
///         symbolName: MarkerStyle.standardSymbolName(for:)
///     ))
/// ```
public struct MarkerStyle: Sendable {
    /// The pin color. The label is drawn in a darker shade of it, or a lighter one on the
    /// dark map.
    public var color: @Sendable (MapMarker) -> Color
    /// An SF Symbol name for the pin's icon.
    public var symbolName: @Sendable (MapMarker) -> String
    /// A small badge on the pin's top trailing edge, or `nil` for none. Badges don't take
    /// up space in the layout, and bare labels (``MapMarker/Style/label``) don't get one.
    public var badge: @Sendable (MapMarker) -> MarkerBadge?

    public init(
        color: @escaping @Sendable (MapMarker) -> Color = MarkerStyle.standardColor(for:),
        symbolName: @escaping @Sendable (MapMarker) -> String = MarkerStyle.standardSymbolName(for:),
        badge: @escaping @Sendable (MapMarker) -> MarkerBadge? = MarkerStyle.standardBadge(for:)
    ) {
        self.color = color
        self.symbolName = symbolName
        self.badge = badge
    }

    public static let standard = MarkerStyle()

    /// A vivid version of the marker's group color, which c3nav uses as a pastel to fill
    /// areas, so pins match the map. Markers without a group color get a neutral blue.
    public static func standardColor(for marker: MapMarker) -> Color {
        Color(rgb: marker.groupColor.map(pinColor(fromGroupColor:)) ?? defaultPinColor)
    }

    /// A star for favorites (``MapMarker/isFavorite``), no badge for other markers.
    public static func standardBadge(for marker: MapMarker) -> MarkerBadge? {
        marker.isFavorite ? .favorite : nil
    }

    /// The SF Symbol for the marker's c3nav icon, or a pin if there's no match.
    public static func standardSymbolName(for marker: MapMarker) -> String {
        standardSymbolName(forIcon: marker.icon)
    }

    /// The SF Symbol for a c3nav icon name, e.g. from ``Location/icon``, or a pin if
    /// there's no match. Handy for showing search results like their markers.
    public static func standardSymbolName(forIcon icon: String?) -> String {
        icon.flatMap { sfSymbolNames[$0] } ?? "mappin"
    }

    /// SF Symbols for the [Material Symbols](https://fonts.google.com/icons) names c3nav
    /// uses. Extend it by passing your own `symbolName` closure.
    public static let sfSymbolNames: [String: String] = [
        "accessible": "figure.roll",
        "apparel": "tshirt.fill",
        "bakery_dining": "birthday.cake.fill",
        "blind": "hand.point.up.braille.fill",
        "block": "nosign",
        "burst_mode": "square.stack.fill",
        "call": "phone.fill",
        "category": "square.grid.2x2.fill",
        "checkroom": "hanger",
        "chip": "cpu.fill",
        "cloud": "cloud.fill",
        "cloud_queue": "cloud.fill",
        "coffee": "cup.and.saucer.fill",
        "contacts": "person.text.rectangle.fill",
        "cooking": "frying.pan.fill",
        "cruelty_free": "hare.fill",
        "deceased": "leaf.fill",
        "deployed_code_account": "shippingbox.fill",
        "dialpad": "circle.grid.3x3.fill",
        "directions": "arrow.triangle.turn.up.right.diamond.fill",
        "door_front": "door.left.hand.closed",
        "door_open": "door.left.hand.open",
        "e911_emergency": "staroflife.fill",
        "elevator": "arrow.up.arrow.down",
        "emergency": "staroflife.fill",
        "floor": "square.3.layers.3d",
        "group": "person.3.fill",
        "hearing": "ear.fill",
        "info": "info",
        "keyboard": "keyboard.fill",
        "layers": "square.3.layers.3d",
        "local_bar": "wineglass.fill",
        "local_hospital": "cross.fill",
        "local_parking": "parkingsign",
        "local_post_office": "envelope.fill",
        "lock": "lock.fill",
        "masks": "theatermasks.fill",
        "mic": "mic.fill",
        "music_note": "music.note",
        "pedal_bike": "bicycle",
        "pets": "pawprint.fill",
        "phone": "phone.fill",
        "railway_alert": "train.side.front.car",
        "record_voice_over": "person.wave.2.fill",
        "restaurant": "fork.knife",
        "save": "square.and.arrow.down.fill",
        "school": "graduationcap.fill",
        "scuba_diving": "figure.pool.swim",
        "settings_input_antenna": "antenna.radiowaves.left.and.right",
        "signpost": "signpost.right.fill",
        "spatial_tracking": "dot.radiowaves.left.and.right",
        "store": "bag.fill",
        "train": "tram.fill",
        "tsunami": "water.waves",
        "tv": "tv.fill",
        "verified_user": "checkmark.shield.fill",
        "videocam": "video.fill",
        "volume_off": "speaker.slash.fill",
        "waving_hand": "hand.wave.fill",
        "wc": "toilet.fill",
        "wheelchair_pickup": "figure.roll",
    ]

    /// The highest relative luminance label text may have: dark enough for about 7:1
    /// contrast (WCAG AAA for text) against c3nav's light map grey, even without the white
    /// halo.
    static let maximumTextLuminance: Float = 0.05

    /// The lowest relative luminance label text may have on the dark map: light enough for
    /// about 7:1 contrast against its floors, the lightest large areas, even without the
    /// dark halo.
    static let minimumTextLuminanceOnDarkMap: Float = 0.5

    /// A pin color darkened, keeping its hue, until it reads well as label text on the
    /// map; on the dark map, lightened instead.
    static func readableTextColor(for color: Color.Resolved, onDarkMap: Bool = false) -> Color.Resolved {
        let luminance = 0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue
        if onDarkMap {
            guard luminance < minimumTextLuminanceOnDarkMap else { return color }
            // Mixing with white by this share raises luminance to the minimum.
            let share = (minimumTextLuminanceOnDarkMap - luminance) / (1 - luminance)
            return Color.Resolved(
                colorSpace: .sRGBLinear,
                red: color.linearRed + (1 - color.linearRed) * share,
                green: color.linearGreen + (1 - color.linearGreen) * share,
                blue: color.linearBlue + (1 - color.linearBlue) * share,
                opacity: color.opacity
            )
        }
        guard luminance > maximumTextLuminance else { return color }
        // Scaling linear components scales luminance by the same factor.
        let factor = maximumTextLuminance / luminance
        return Color.Resolved(
            colorSpace: .sRGBLinear,
            red: color.linearRed * factor,
            green: color.linearGreen * factor,
            blue: color.linearBlue * factor,
            opacity: color.opacity
        )
    }

    static let defaultPinColor = SRGBColor(hue: 0.6, saturation: 0.45, brightness: 0.7)

    /// Keeps the hue of c3nav's pastel group colors, but saturates and darkens them
    /// enough for a white icon to stand out.
    static func pinColor(fromGroupColor color: SRGBColor) -> SRGBColor {
        let (hue, saturation, _) = color.hsb
        guard saturation > 0.08 else { return SRGBColor(hue: 0, saturation: 0, brightness: 0.55) }
        return SRGBColor(hue: hue, saturation: min(max(saturation * 2.5, 0.5), 0.85), brightness: 0.8)
    }
}

/// A small circle with a symbol on a pin's edge, e.g. a star for favorites; see
/// ``MarkerStyle/badge``.
public struct MarkerBadge: Hashable, Sendable {
    /// An SF Symbol name.
    public var symbolName: String
    public var color: Color
    public var foregroundColor: Color

    public init(symbolName: String, color: Color, foregroundColor: Color = .white) {
        self.symbolName = symbolName
        self.color = color
        self.foregroundColor = foregroundColor
    }

    /// The standard style's badge for favorites: a dark star on yellow, which stands out
    /// on both the light and the dark map.
    public static let favorite = MarkerBadge(
        symbolName: "star.fill",
        color: Color(rgb: SRGBColor(hue: 0.135, saturation: 0.85, brightness: 1)),
        foregroundColor: Color(rgb: SRGBColor(hue: 0.09, saturation: 0.9, brightness: 0.3))
    )
}

extension EnvironmentValues {
    @Entry var c3navMarkerStyle = MarkerStyle.standard
}

extension View {
    /// Sets how markers in ``C3NavMapView``s look.
    public func c3navMarkerStyle(_ style: MarkerStyle) -> some View {
        environment(\.c3navMarkerStyle, style)
    }
}

extension Color {
    init(rgb: SRGBColor) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}
