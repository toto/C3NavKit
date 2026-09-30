import CoreGraphics
import Foundation
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct MapModelTests {
    /// A 300 × 150 m venue in a much larger, mostly empty map, like real instances.
    let manifest = MapManifest(
        bounds: MapRect(minX: 0, minY: 0, maxX: 1200, maxY: 1200),
        settings: MapSettings(
            initialBounds: MapRect(minX: 0, minY: 0, maxX: 300, maxY: 150),
            initialLevel: 1,
            grid: nil,
            tileServer: nil
        ),
        levels: [Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 0)],
        tileServer: URL(string: "https://tiles.example.com/")!
    )

    private func makeModel(size: CGSize) -> C3NavMapModel {
        let model = C3NavMapModel(instance: URL(string: "https://example.com")!)
        model.updateViewSize(size)
        model.apply(manifest)
        return model
    }

    @Test func framesVenueInitially() {
        let model = makeModel(size: CGSize(width: 340, height: 600))
        // 300 m across 300 pt (340 pt minus 2 × 20 pt padding) is 1 pt/m, i.e. zoom 0.
        #expect(model.viewport == MapViewport(center: MapPoint(x: 150, y: 75), zoom: 0))
    }

    @Test func zoomingOutStopsWhenVenueSpansHalfTheView() {
        let model = makeModel(size: CGSize(width: 300, height: 600))
        model.zoom(by: -10)
        // The venue spans the whole width at zoom 0, and half of it at zoom -1.
        #expect(model.minimumZoom == -1)
        #expect(model.viewport.zoom == -1)
    }

    @Test func minimumZoomFollowsContentScale() {
        let model = makeModel(size: CGSize(width: 300, height: 600))
        model.minimumContentScale = 1
        #expect(model.minimumZoom == 0)
    }

    @Test func resizingBeforeInteractionKeepsVenueFramed() {
        let model = makeModel(size: CGSize(width: 340, height: 600))
        model.updateViewSize(CGSize(width: 640, height: 600))
        // 300 m across 600 pt is 2 pt/m, i.e. zoom 1.
        #expect(model.viewport == MapViewport(center: MapPoint(x: 150, y: 75), zoom: 1))
    }

    @Test func resizingAfterInteractionKeepsViewport() {
        let model = makeModel(size: CGSize(width: 340, height: 600))
        model.setViewport(MapViewport(center: MapPoint(x: 100, y: 100), zoom: 2))
        model.updateViewSize(CGSize(width: 640, height: 400))
        #expect(model.viewport == MapViewport(center: MapPoint(x: 100, y: 100), zoom: 2))
    }

    @Test func growingTheViewRaisesZoomToNewMinimum() {
        let model = makeModel(size: CGSize(width: 300, height: 600))
        model.zoom(by: -10)
        let center = model.viewport.center
        model.updateViewSize(CGSize(width: 1200, height: 600))
        // The venue now spans the whole width at zoom 2, so the minimum is zoom 1.
        #expect(model.viewport.zoom == 1)
        #expect(model.viewport.center == center)
    }

    @Test func zoomingAroundPointStopsAtMinimumWithPointInPlace() {
        let model = makeModel(size: CGSize(width: 300, height: 600))
        // Not too far from the center, or the center would leave the map and be clamped.
        let anchor = CGPoint(x: 200, y: 250)
        let anchorPoint = model.viewport.mapPoint(for: anchor, in: model.viewSize)
        model.zoom(by: -10, around: anchor)
        #expect(model.viewport.zoom == -1)
        let point = model.viewport.screenPoint(for: anchorPoint, in: model.viewSize)
        #expect(abs(point.x - anchor.x) < 1e-9 && abs(point.y - anchor.y) < 1e-9)
    }

    @Test func zoomIsCappedAtUpperLimit() {
        let model = makeModel(size: CGSize(width: 340, height: 600))
        model.zoom(by: 100)
        #expect(model.viewport.zoom == model.zoomRange.upperBound)
    }
}
