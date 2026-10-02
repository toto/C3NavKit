import C3NavCore
import SwiftUI

/// Whether a ``C3NavMapView`` shows the light or the dark map.
public enum C3NavMapAppearance: Hashable, Sendable, CaseIterable {
    /// Light or dark like the rest of the interface.
    case automatic
    case light
    case dark

    func colorScheme(in colorScheme: ColorScheme) -> ColorScheme {
        switch self {
        case .automatic: colorScheme
        case .light: .light
        case .dark: .dark
        }
    }
}

extension EnvironmentValues {
    @Entry var c3navMapAppearance = C3NavMapAppearance.automatic
}

extension View {
    /// Sets whether ``C3NavMapView``s show the light or the dark map. By default they
    /// follow the interface's appearance.
    public func c3navMapAppearance(_ appearance: C3NavMapAppearance) -> some View {
        environment(\.c3navMapAppearance, appearance)
    }
}

extension Color {
    /// The grey c3nav tiles use outside of buildings (#dcdcdc), or what the dark map
    /// makes of it.
    static func c3navBackground(_ colorScheme: ColorScheme) -> Color {
        Color(rgb: colorScheme == .dark ? TilePalette.dark(.c3navOutdoors) : .c3navOutdoors)
    }
}

extension SRGBColor {
    static let c3navOutdoors = SRGBColor(red: 220 / 255, green: 220 / 255, blue: 220 / 255)
}
