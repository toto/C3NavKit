import C3NavCore
import SwiftUI
#if canImport(UIKit)
import UIKit
private typealias PlatformFont = UIFont
#elseif canImport(AppKit)
import AppKit
private typealias PlatformFont = NSFont
#endif

/// Sizes and fonts of markers. The layout engine needs sizes before anything is drawn,
/// so labels are measured with the same font ``MarkerView`` renders them with.
enum MarkerMetrics {
    static let iconDiameter: CGFloat = 24
    static let selectedIconDiameter: CGFloat = 34
    static let labelSpacing: CGFloat = 3
    static let maxLabelLines = 2

    struct LabelFont {
        let size: CGFloat
        let isBold: Bool
        let maxWidth: CGFloat

        var font: Font {
            .system(size: size, weight: isBold ? .bold : .semibold)
        }
    }

    static func labelFont(for marker: MapMarker, isSelected: Bool) -> LabelFont {
        switch marker.style {
        case .pin:
            LabelFont(size: isSelected ? 13 : 12, isBold: isSelected, maxWidth: 120)
        case .label:
            // c3nav's sizes are CSS pixels for a text-only web map; scale them down to
            // fit in with the pins.
            LabelFont(size: (marker.fontSize * 0.7).rounded(), isBold: true, maxWidth: 180)
        }
    }

    static func footprint(for marker: MapMarker, isSelected: Bool) -> MarkerFootprint {
        let font = labelFont(for: marker, isSelected: isSelected)
        let labelSize = measure(marker.title, font: font)
        return switch marker.style {
        case .pin:
            MarkerFootprint(
                iconDiameter: isSelected ? selectedIconDiameter : iconDiameter,
                labelSize: labelSize,
                labelSpacing: labelSpacing
            )
        case .label:
            MarkerFootprint(iconDiameter: 0, labelSize: labelSize)
        }
    }

    /// The size of `text` wrapped to `font.maxWidth` and at most ``maxLabelLines`` lines.
    static func measure(_ text: String, font: LabelFont) -> CGSize {
        let platformFont = PlatformFont.systemFont(ofSize: font.size, weight: font.isBold ? .bold : .semibold)
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: font.maxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: platformFont],
            context: nil
        )
        let lineHeight = (platformFont.ascender - platformFont.descender + platformFont.leading).rounded(.up)
        // A little extra width, so SwiftUI's line breaking can't end up one line longer.
        return CGSize(
            width: min(bounds.width.rounded(.up) + 2, font.maxWidth),
            height: min(bounds.height.rounded(.up), lineHeight * CGFloat(maxLabelLines))
        )
    }
}
