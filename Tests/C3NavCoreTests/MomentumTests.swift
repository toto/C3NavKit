import CoreGraphics
import Foundation
import Testing
@testable import C3NavCore

struct ViewportInterpolationTests {
    let size = CGSize(width: 400, height: 200)

    @Test func endsAtBothViewports() {
        let from = MapViewport(center: MapPoint(x: 10, y: 20), zoom: 1)
        let to = MapViewport(center: MapPoint(x: 50, y: -30), zoom: 3)
        #expect(from.interpolated(to: to, fraction: 0) == from)
        let end = from.interpolated(to: to, fraction: 1)
        #expect(abs(end.center.x - to.center.x) < 1e-9 && abs(end.center.y - to.center.y) < 1e-9)
        #expect(abs(end.zoom - to.zoom) < 1e-9)
    }

    @Test(arguments: [0.25, 0.5, 0.8])
    func zoomAroundAnchorKeepsAnchorInPlaceThroughout(fraction: Double) {
        let from = MapViewport(center: MapPoint(x: 100, y: 50), zoom: 0)
        let anchor = CGPoint(x: 300, y: 40)
        let anchorPoint = from.mapPoint(for: anchor, in: size)
        let to = from.zoomed(to: 2, keeping: anchor, in: size)

        let between = from.interpolated(to: to, fraction: fraction)
        let screenPoint = between.screenPoint(for: anchorPoint, in: size)
        #expect(abs(screenPoint.x - anchor.x) < 1e-9 && abs(screenPoint.y - anchor.y) < 1e-9)
    }

    @Test func panningAtConstantZoomIsLinear() {
        let from = MapViewport(center: MapPoint(x: 0, y: 0), zoom: 2)
        let to = MapViewport(center: MapPoint(x: 100, y: 40), zoom: 2)
        #expect(from.interpolated(to: to, fraction: 0.25) == MapViewport(center: MapPoint(x: 25, y: 10), zoom: 2))
    }
}

struct DecelerationTests {
    let deceleration = Deceleration(rate: 4, minimumSpeed: 10)

    @Test func slowFlingsDontMove() {
        #expect(deceleration.distance(forSpeed: 5) == 0)
        #expect(deceleration.duration(forSpeed: 5) == 0)
        #expect(deceleration.fraction(at: 0, speed: 5) == 1)
    }

    @Test func fasterFlingsGoFurtherAndLonger() {
        #expect(deceleration.distance(forSpeed: 1010) == 250)
        #expect(deceleration.distance(forSpeed: 2000) > deceleration.distance(forSpeed: 1000))
        #expect(deceleration.duration(forSpeed: 2000) > deceleration.duration(forSpeed: 1000))
    }

    @Test func fractionDeceleratesFromZeroToOne() {
        let speed = 2000.0
        let duration = deceleration.duration(forSpeed: speed)
        let samples = stride(from: 0, through: duration, by: duration / 10).map { deceleration.fraction(at: $0, speed: speed) }
        #expect(samples.first == 0)
        #expect(deceleration.fraction(at: duration, speed: speed) == 1)
        // Increasing, by ever smaller steps.
        let steps = zip(samples.dropFirst(), samples).map { $0 - $1 }
        #expect(steps.allSatisfy { $0 > 0 })
        #expect(zip(steps.dropFirst(), steps).allSatisfy { $0 < $1 })
    }

    @Test func initialSpeedMatchesFling() {
        // Over the first millisecond, the motion covers about speed × 1 ms.
        let speed = 2000.0
        let moved = deceleration.fraction(at: 0.001, speed: speed) * deceleration.distance(forSpeed: speed)
        #expect(abs(moved - speed * 0.001) < 0.05)
    }
}

struct RubberBandTests {
    @Test func resistsMoreTheFurtherItsPulled() {
        let small = RubberBand.offset(for: 50, dimension: 400)
        let large = RubberBand.offset(for: 500, dimension: 400)
        #expect(small > 0 && small < 50)
        #expect(large > small && large < 400)
        #expect(RubberBand.offset(for: 1_000_000, dimension: 400) < 400)
    }

    @Test func isSymmetricAndZeroAtTheEdge() {
        #expect(RubberBand.offset(for: 0, dimension: 400) == 0)
        #expect(RubberBand.offset(for: -50, dimension: 400) == -RubberBand.offset(for: 50, dimension: 400))
    }
}

struct ContentBoundsTests {
    @Test func coversPointsAndBoundsOnAllLevels() {
        let catalog = LocationCatalog(
            locations: [
                Location(id: 1, kind: .poi, slug: "a", title: "A", point: LevelPoint(levelID: 1, point: MapPoint(x: 10, y: 20))),
                Location(
                    id: 2, kind: .area, slug: "b", title: "B",
                    point: LevelPoint(levelID: 2, point: MapPoint(x: 50, y: 50)),
                    bounds: MapRect(minX: 40, minY: 45, maxX: 70, maxY: 90)
                ),
                Location(id: 3, kind: .level, slug: "c", title: "Level"),
            ],
            groups: []
        )
        #expect(catalog.contentBounds == MapRect(minX: 10, minY: 20, maxX: 70, maxY: 90))
    }

    @Test func isNilWithoutPoints() {
        #expect(LocationCatalog(locations: [], groups: []).contentBounds == nil)
    }
}
