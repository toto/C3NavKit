import CoreGraphics
import Foundation
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct CameraAnimationTests {
    let manifest = MapManifest(
        bounds: MapRect(minX: 0, minY: 0, maxX: 1200, maxY: 1200),
        settings: MapSettings(initialBounds: MapRect(minX: 0, minY: 0, maxX: 300, maxY: 150), initialLevel: 1, grid: nil, tileServer: nil),
        levels: [Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 0)],
        tileServer: URL(string: "https://tiles.example.com/")!
    )

    /// Shows the venue at zoom 0 (1 pt/m), centered on (150, 75).
    private func makeModel() -> C3NavMapModel {
        let model = C3NavMapModel(instance: URL(string: "https://example.com")!)
        model.updateViewSize(CGSize(width: 340, height: 600))
        model.apply(manifest)
        return model
    }

    @Test func flingGlidesOnAndSlowsToItsTarget() throws {
        let model = makeModel()
        let start = model.viewport
        // Dragging left at 1010 pt/s glides (1010 − 10) / 4 = 250 pt further, showing what's right.
        model.fling(velocity: CGSize(width: -1010, height: 0))
        #expect(model.viewport.center == MapPoint(x: 400, y: 75))

        let animation = try #require(model.viewportAnimation)
        #expect(model.presentedViewport(at: animation.start) == start)
        let quarter = model.presentedViewport(at: animation.start + animation.duration / 4).center.x
        let half = model.presentedViewport(at: animation.start + animation.duration / 2).center.x
        // Decelerating: most of the way is covered early.
        #expect(quarter - 150 > (half - 150) / 2)
        #expect(model.presentedViewport(at: animation.start + animation.duration + 0.01) == model.viewport)
    }

    @Test func showingTheVenueReturnsToTheInitialView() {
        let model = makeModel()
        let initial = model.viewport
        model.setViewport(MapViewport(center: MapPoint(x: 200, y: 100), zoom: 3))

        model.showVenue()
        #expect(model.isAnimating)
        #expect(model.viewport == initial)

        // Framed again, the venue follows the view's size.
        model.updateViewSize(CGSize(width: 680, height: 600))
        #expect(!model.isAnimating)
        #expect(model.viewport.zoom > initial.zoom)
        #expect(model.viewport.center == initial.center)
    }

    @Test func slowReleaseDoesNotGlide() {
        let model = makeModel()
        let start = model.viewport
        model.fling(velocity: CGSize(width: 5, height: 5))
        #expect(!model.isAnimating)
        #expect(model.viewport == start)
    }

    @Test func stoppingLeavesTheMapWhereItIsOnScreen() throws {
        let model = makeModel()
        model.fling(velocity: CGSize(width: -1010, height: 0))
        let animation = try #require(model.viewportAnimation)
        let midway = animation.start + animation.duration / 2
        let onScreen = model.presentedViewport(at: midway)

        model.stopAnimation(at: midway)
        #expect(!model.isAnimating)
        #expect(model.viewport == onScreen)
    }

    @Test func directMovesStopAnimations() {
        let model = makeModel()
        model.fling(velocity: CGSize(width: -1010, height: 0))
        model.pan(by: .zero)
        #expect(!model.isAnimating)
    }

    @Test func animatedZoomSetsTargetRightAway() {
        let model = makeModel()
        model.zoom(by: 1, animated: true)
        #expect(model.isAnimating)
        #expect(model.viewport.zoom == 1)
    }

    @Test func draggingPastTheEdgeRubberBandsThenSpringsBack() {
        let model = makeModel()
        var pulled = model.viewport
        pulled.center.x = -200  // 200 m (200 pt) past the left edge of the map
        model.drag(to: pulled)
        #expect(model.viewport.center.x < 0)
        #expect(model.viewport.center.x > -200)

        // Released past the edge: springs back rather than gliding further out.
        model.endDrag(velocity: CGSize(width: 2000, height: 0))
        #expect(model.isAnimating)
        #expect(model.viewport.center.x == 0)
    }

    @Test func releasingInsideTheEdgeGlides() {
        let model = makeModel()
        model.drag(to: model.viewport.panned(by: CGSize(width: -20, height: 0)))
        model.endDrag(velocity: CGSize(width: -1010, height: 0))
        #expect(model.isAnimating)
        #expect(model.viewport.center.x == 420)
    }

    @Test func panningIsLimitedToTheVenueOnceLocationsLoad() {
        let model = makeModel()
        model.apply(LocationCatalog(
            locations: [
                Location(id: 1, kind: .poi, slug: "a", title: "A", point: LevelPoint(levelID: 1, point: MapPoint(x: 50, y: 50))),
                Location(id: 2, kind: .poi, slug: "b", title: "B", point: LevelPoint(levelID: 1, point: MapPoint(x: 250, y: 120))),
            ],
            groups: []
        ))
        // Venue: the initial bounds contain the locations; with 10 % of 300 m around them,
        // −30…330 × −30…180. At 1 pt/m, the 340 × 600 pt view shows 340 × 600 m: wider
        // than the venue's 360 m, the view stays inside it; taller than its 210 m, the
        // venue stays inside the view.
        model.setViewport(MapViewport(center: MapPoint(x: 1000, y: 1000), zoom: 0))
        #expect(model.viewport.center == MapPoint(x: 160, y: 270))
        model.setViewport(MapViewport(center: MapPoint(x: -1000, y: -1000), zoom: 0))
        #expect(model.viewport.center == MapPoint(x: 140, y: -120))
    }
}
