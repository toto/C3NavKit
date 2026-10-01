import Foundation

/// How a fling slows down: its speed decays exponentially, like a scroll view's.
public struct Deceleration: Hashable, Sendable {
    /// Speed decays by e^(−rate · t) per second. Higher values stop sooner.
    public var rate: Double
    /// Below this speed, in points per second, the motion stops.
    public var minimumSpeed: Double

    public init(rate: Double = 4, minimumSpeed: Double = 10) {
        self.rate = rate
        self.minimumSpeed = minimumSpeed
    }

    /// How long a fling at `speed` points per second takes to stop.
    public func duration(forSpeed speed: Double) -> TimeInterval {
        speed > minimumSpeed ? log(speed / minimumSpeed) / rate : 0
    }

    /// How far a fling at `speed` points per second travels, in points.
    public func distance(forSpeed speed: Double) -> Double {
        speed > minimumSpeed ? (speed - minimumSpeed) / rate : 0
    }

    /// The fraction of the distance covered `time` seconds into a fling at `speed`.
    public func fraction(at time: TimeInterval, speed: Double) -> Double {
        let duration = duration(forSpeed: speed)
        guard duration > 0, time < duration else { return 1 }
        guard time > 0 else { return 0 }
        return (1 - exp(-rate * time)) / (1 - exp(-rate * duration))
    }
}

/// Scroll-view-style resistance when content is pulled past its edge.
public enum RubberBand {
    /// How far content moves when pulled `distance` points past its edge, in a view
    /// `dimension` points long. Grows ever slower and never reaches `dimension`.
    public static func offset(for distance: Double, dimension: Double, coefficient: Double = 0.55) -> Double {
        guard dimension > 0 else { return 0 }
        let magnitude = (1 - 1 / (abs(distance) * coefficient / dimension + 1)) * dimension
        return distance < 0 ? -magnitude : magnitude
    }
}
