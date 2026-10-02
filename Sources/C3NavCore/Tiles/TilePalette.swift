import Foundation

/// Recolors c3nav's light map tiles for a dark map.
///
/// c3nav instances only render the light "Default" theme, so the dark map is derived from
/// it: outdoors is darkest, buildings a step lighter, floors another step and the things
/// standing on them lighter again, while group colors keep their hue as muted mid-tones.
public enum TilePalette {
    /// The dark map's color for a color of the light map.
    public static func dark(_ color: SRGBColor) -> SRGBColor {
        let (hue, saturation, lightness) = color.hsl
        let chroma = max(color.red, color.green, color.blue) - min(color.red, color.green, color.blue)
        // Greys follow one curve, group colors another; nearly grey colors blend the two.
        let tint = min(1, chroma / 0.12)
        let neutral = interpolate(neutralLightness, at: lightness)
        let tinted = interpolate(tintedLightness, at: lightness)
        var result = SRGBColor(
            hue: hue,
            saturation: min(saturation, 1) * 0.6 * tint,
            lightness: neutral + (tinted - neutral) * tint
        )
        // Greys get slightly cool, like the system's dark backgrounds.
        result.green += 0.003 * (1 - tint)
        result.blue += 0.012 * (1 - tint)
        return result
    }

    /// Light map lightness to dark map lightness for greys. The landmarks are c3nav's
    /// outlines (#666666), buildings (#aaaaaa), obstacles (#b7b7b7), outdoors (#dcdcdc)
    /// and floors (#eeeeee).
    static let neutralLightness: [(Double, Double)] = [
        (0, 0.78), (0.40, 0.55), (0.667, 0.235), (0.72, 0.30), (0.863, 0.075), (0.933, 0.155), (1, 0.20),
    ]

    /// The same for group colors, which are pastels on the light map.
    static let tintedLightness: [(Double, Double)] = [
        (0, 0.85), (0.4, 0.62), (0.75, 0.38), (0.9, 0.30), (1, 0.20),
    ]

    private static func interpolate(_ points: [(Double, Double)], at value: Double) -> Double {
        for (lower, upper) in zip(points, points.dropFirst()) where value <= upper.0 {
            let fraction = (value - lower.0) / (upper.0 - lower.0)
            return lower.1 + fraction * (upper.1 - lower.1)
        }
        return points[points.count - 1].1
    }
}
