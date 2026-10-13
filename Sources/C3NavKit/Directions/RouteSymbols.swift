import C3NavCore
import SwiftUI

/// Which SF Symbols stand for c3nav's instruction icons (see ``RouteInstruction/icon``)
/// and way types.
///
/// Change it for your app's views with `.c3navRouteSymbols(_:)`, e.g. to add symbols for
/// way types of your instance.
public struct RouteSymbols: Sendable {
    /// Symbols by c3nav icon, without a `.svg` extension: `stairs-up`, `more_vert`, …
    public var symbols: [String: String]
    /// Symbols by ``WayType/id``, for level changes on the map. Without one, the symbol of
    /// the way type's instruction, or ``levelChangeFallback``.
    public var wayTypeSymbols: [Int: String]
    /// For icons without a symbol: "continue".
    public var fallback: String
    /// For level changes whose way type has no symbol.
    public var levelChangeFallback: String

    public init(
        symbols: [String: String] = RouteSymbols.standardSymbols,
        wayTypeSymbols: [Int: String] = [:],
        fallback: String = "arrow.up",
        levelChangeFallback: String = "arrow.up.arrow.down"
    ) {
        self.symbols = symbols
        self.wayTypeSymbols = wayTypeSymbols
        self.fallback = fallback
        self.levelChangeFallback = levelChangeFallback
    }

    public static let standard = RouteSymbols()

    /// c3nav's icons: instructions name the way type and direction (`stairs-up.svg`), or
    /// use Material icons.
    public static let standardSymbols: [String: String] = [
        RouteInstruction.startIcon: "figure.walk",
        RouteInstruction.arrivalIcon: "mappin.and.ellipse",
        "more_vert": "arrow.up",
        "stairs-up": "figure.stairs",
        "stairs-down": "figure.stairs",
        "stairs": "figure.stairs",
        "escalator-up": "arrow.up.forward",
        "escalator-down": "arrow.down.forward",
        "escalator": "arrow.up.forward",
        "elevator-up": "arrow.up.square",
        "elevator-down": "arrow.down.square",
        "elevator": "arrow.up.and.down.square",
        "ramp-up": "arrow.up.right",
        "ramp-down": "arrow.down.right",
    ]

    /// The symbol for a c3nav icon, e.g. `figure.stairs` for `stairs-up.svg`.
    public func symbolName(forIcon icon: String) -> String {
        symbols[Self.baseName(of: icon)] ?? fallback
    }

    /// Which way an icon points: up for `stairs-up.svg`, down for `elevator-down.svg`.
    public static func direction(ofIcon icon: String) -> VerticalDirection? {
        let name = baseName(of: icon)
        if name.hasSuffix("-up") { return .up }
        if name.hasSuffix("-down") { return .down }
        return nil
    }

    /// The symbol for leaving a level on a way type, e.g. stairs.
    public func symbolName(forWayType wayTypeID: Int?, in route: Route) -> String {
        guard let wayTypeID else { return levelChangeFallback }
        if let symbol = wayTypeSymbols[wayTypeID] {
            return symbol
        }
        // The symbol of an instruction on this way type, e.g. "Take the stairs upwards".
        let icon = route.steps.first { $0.wayTypeID == wayTypeID && $0.icon.hasSuffix(".svg") }?.icon
        return icon.map(symbolName(forIcon:)) ?? levelChangeFallback
    }

    private static func baseName(of icon: String) -> String {
        icon.hasSuffix(".svg") ? String(icon.dropLast(4)) : icon
    }

    public enum VerticalDirection: Sendable {
        case up
        case down
    }
}

extension EnvironmentValues {
    @Entry var c3navRouteSymbols = RouteSymbols.standard
}

extension View {
    /// Sets the SF Symbols used for route instructions and level changes in C3NavKit's
    /// views below.
    public func c3navRouteSymbols(_ symbols: RouteSymbols) -> some View {
        environment(\.c3navRouteSymbols, symbols)
    }
}
