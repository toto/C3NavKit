import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import C3NavCore
@testable import C3NavKit

/// The map is drawn beneath the safe area (bars), but frames the venue and selections inside it.
@MainActor
struct SafeAreaTests {
    let manifest = MapManifest(
        bounds: MapRect(minX: 0, minY: 0, maxX: 1200, maxY: 1200),
        settings: MapSettings(initialBounds: MapRect(minX: 0, minY: 0, maxX: 300, maxY: 150), initialLevel: 1, grid: nil, tileServer: nil),
        levels: [Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 0)],
        tileServer: URL(string: "https://tiles.example.com/")!
    )
    let stage = Location(
        id: 1, kind: .poi, slug: "stage", title: "Stage",
        labelSettings: LabelSettings(),
        point: LevelPoint(levelID: 1, point: MapPoint(x: 150, y: 75))
    )
    /// A navigation bar and a tab bar.
    let bars = EdgeInsets(top: 100, leading: 0, bottom: 80, trailing: 0)
    let viewSize = CGSize(width: 340, height: 600)

    private func makeModel() -> C3NavMapModel {
        let model = C3NavMapModel(instance: URL(string: "https://example.com")!, storage: .disabled)
        model.updateViewSize(viewSize)
        model.updateSafeAreaInsets(bars)
        model.apply(manifest)
        return model
    }

    private func screenPoint(_ point: MapPoint, _ model: C3NavMapModel) -> CGPoint {
        model.viewport.screenPoint(for: point, in: model.viewSize)
    }

    @Test func initialViewIsCenteredBetweenTheBars() {
        let model = makeModel()
        // The middle of the venue, in the middle of the 420 pt between the bars.
        let center = screenPoint(MapPoint(x: 150, y: 75), model)
        #expect(abs(center.x - 170) < 0.001)
        #expect(abs(center.y - 310) < 0.001)
    }

    @Test func initialViewMatchesAViewAsLargeAsTheSafeArea() {
        let model = makeModel()
        let plain = C3NavMapModel(instance: URL(string: "https://example.com")!, storage: .disabled)
        plain.updateViewSize(CGSize(width: 340, height: 420))
        plain.apply(manifest)
        #expect(abs(model.viewport.zoom - plain.viewport.zoom) < 0.001)
        #expect(abs(model.minimumZoom - plain.minimumZoom) < 0.001)
    }

    @Test func initialViewLeavesTheLevelPickerClear() {
        let model = makeModel()
        model.updateControlInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 76))
        // The venue's right edge stays left of the picker, and the venue is centered in what's left.
        let rightEdge = screenPoint(MapPoint(x: 300, y: 75), model)
        #expect(rightEdge.x <= 340 - 76)
        let center = screenPoint(MapPoint(x: 150, y: 75), model)
        #expect(abs(center.x - 132) < 0.001)
        #expect(abs(center.y - 310) < 0.001)
    }

    @Test func selectingCentersBetweenTheBars() {
        let model = makeModel()
        model.apply(LocationCatalog(locations: [stage], groups: []))
        model.select(stage, animated: false, zoom: 2)
        #expect(screenPoint(stage.point!.point, model) == CGPoint(x: 170, y: 310))
    }

    @Test func aSheetTallerThanTheTabBarWins() {
        let model = makeModel()
        model.apply(LocationCatalog(locations: [stage], groups: []))
        // Measured from the view's bottom edge, like the safe area: they overlap, not add up.
        model.setContentInsets(EdgeInsets(top: 0, leading: 0, bottom: 300, trailing: 0), animated: false)
        model.select(stage, animated: false, zoom: 2)
        #expect(screenPoint(stage.point!.point, model) == CGPoint(x: 170, y: 200))
    }
}
