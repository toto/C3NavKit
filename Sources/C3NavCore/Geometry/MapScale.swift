import Foundation

/// A scale bar: a round distance (1, 2 or 5 × a power of ten meters) and how long it is
/// on screen.
public struct MapScale: Hashable, Sendable {
    public let meters: Double
    /// The length of ``meters`` on screen, in points.
    public let width: Double

    /// The longest round distance that fits in `maxWidth` points.
    public init(pointsPerMeter: Double, maxWidth: Double = 120) {
        let maxMeters = maxWidth / pointsPerMeter
        let magnitude = pow(10, floor(log10(maxMeters)))
        let step = [5.0, 2.0].first { $0 * magnitude <= maxMeters } ?? 1
        meters = step * magnitude
        width = meters * pointsPerMeter
    }
}
