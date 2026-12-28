import C3NavTestSupport
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct UserPositionTests {
    let position = C3NavPosition(id: "c:3:191.53:166.81", title: "Coordinates", levelID: 4, point: MapPoint(x: 191.53, y: 166.81), precision: 5)

    func makeModel() -> C3NavMapModel {
        let model = C3NavMapModel(client: FakeC3NavServer().client, storage: .inMemory)
        model.updateViewSize(CGSize(width: 400, height: 800))
        model.apply(MapManifest(
            bounds: MapRect(minX: 0, minY: 0, maxX: 400, maxY: 400),
            settings: MapSettings(initialBounds: MapRect(minX: 100, minY: 100, maxX: 300, maxY: 300), initialLevel: 1, grid: nil, tileServer: nil),
            levels: Fixtures.levels39C3,
            tileServer: URL(string: "https://tiles.example.com/")!
        ))
        return model
    }

    @Test func showsThePositionWithItsCircle() {
        let model = makeModel()
        model.userPosition = position
        model.showUserPosition(animated: false)

        #expect(model.selectedLevelID == 4)
        let visible = model.viewport.visibleRect(in: model.viewSize)
        // The whole circle is in view, and the map is zoomed in on it.
        #expect(visible.contains(MapPoint(x: 191.53 - 5, y: 166.81 - 5)))
        #expect(visible.contains(MapPoint(x: 191.53 + 5, y: 166.81 + 5)))
        #expect(model.viewport.zoom >= 3)
    }

    @Test func withoutAPositionNothingMoves() {
        let model = makeModel()
        let viewport = model.viewport
        model.showUserPosition(animated: false)
        #expect(model.viewport == viewport)
        #expect(model.selectedLevelID == 1)
    }

    @Test func revealsThePositionOnlyWhenOutOfView() {
        let model = makeModel()
        model.userPosition = position
        model.showUserPosition(animated: false)
        let viewport = model.viewport
        model.revealUserPosition(animated: false)
        #expect(model.viewport == viewport)

        // A sheet covers the dot: it moves to the middle of the rest, at the same zoom.
        model.setContentInsets(EdgeInsets(top: 0, leading: 0, bottom: 500, trailing: 0), animated: false)
        model.revealUserPosition(animated: false)
        let dot = model.viewport.screenPoint(for: position.point, in: model.viewSize)
        #expect(abs(dot.x - 200) < 0.01)
        #expect(abs(dot.y - 150) < 0.01)
        #expect(model.viewport.zoom == viewport.zoom)

        // From another level, it goes back to the position's.
        model.selectedLevelID = 1
        model.revealUserPosition(animated: false)
        #expect(model.selectedLevelID == 4)
    }

    @Test func circleIsAsLargeAsThePrecision() {
        // 5 m at zoom 3 (8 points per meter).
        #expect(accuracyRadius(of: position, pointsPerMeter: 8, dotSize: 20) == 40)
        // Hidden behind the dot when zoomed out.
        #expect(accuracyRadius(of: position, pointsPerMeter: 1, dotSize: 20) == nil)
        var unknown = position
        unknown.precision = nil
        #expect(accuracyRadius(of: unknown, pointsPerMeter: 8, dotSize: 20) == nil)
    }
}
