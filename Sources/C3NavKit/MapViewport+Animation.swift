import C3NavCore
import SwiftUI

extension MapViewport {
    typealias AnimatableData = AnimatablePair<Double, AnimatablePair<Double, Double>>

    /// Views that draw the map animate their viewport through this. It interpolates the
    /// scale and center × scale linearly, rather than zoom and center: then a map point
    /// that has the same screen position before and after (like the location of a double
    /// tap) keeps it throughout the animation.
    var animatableData: AnimatableData {
        get {
            let scale = pointsPerMeter
            return AnimatablePair(scale, AnimatablePair(center.x * scale, center.y * scale))
        }
        set {
            let scale = newValue.first
            self = MapViewport(
                center: MapPoint(x: newValue.second.first / scale, y: newValue.second.second / scale),
                zoom: log2(scale)
            )
        }
    }
}
