import C3NavCore
import Foundation

/// A camera move run by ``C3NavMapModel`` rather than SwiftUI, so that the viewport on
/// screen is known at any moment and a gesture can stop the move right there.
struct ViewportAnimation {
    enum Curve {
        case easeInOut(duration: TimeInterval)
        case easeOut(duration: TimeInterval)
        /// A fling slowing down from `speed` points per second.
        case decelerate(Deceleration, speed: Double)
    }

    let id = UUID()
    let from: MapViewport
    let to: MapViewport
    let start: Date
    let curve: Curve

    var duration: TimeInterval {
        switch curve {
        case .easeInOut(let duration), .easeOut(let duration): duration
        case .decelerate(let deceleration, let speed): deceleration.duration(forSpeed: speed)
        }
    }

    func viewport(at date: Date) -> MapViewport {
        from.interpolated(to: to, fraction: fraction(at: date))
    }

    func fraction(at date: Date) -> Double {
        let time = date.timeIntervalSince(start)
        guard time < duration else { return 1 }
        guard time > 0 else { return 0 }
        let progress = time / duration
        switch curve {
        case .easeInOut:
            return progress < 0.5 ? 4 * pow(progress, 3) : 1 - pow(-2 * progress + 2, 3) / 2
        case .easeOut:
            return 1 - pow(1 - progress, 3)
        case .decelerate(let deceleration, let speed):
            return deceleration.fraction(at: time, speed: speed)
        }
    }
}
