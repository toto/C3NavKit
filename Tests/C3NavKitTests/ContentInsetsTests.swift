import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct ContentInsetsTests {
    let manifest = MapManifest(
        bounds: MapRect(minX: 0, minY: 0, maxX: 1200, maxY: 1200),
        settings: MapSettings(initialBounds: MapRect(minX: 0, minY: 0, maxX: 300, maxY: 150), initialLevel: 1, grid: nil, tileServer: nil),
        levels: [Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 0)],
        tileServer: URL(string: "https://tiles.example.com/")!
    )
    /// Near the bottom of the venue (−30…330 × −30…180 with its margin).
    let stage = Location(
        id: 1, kind: .poi, slug: "stage", title: "Stage",
        labelSettings: LabelSettings(),
        point: LevelPoint(levelID: 1, point: MapPoint(x: 150, y: 0))
    )
    let sheet = EdgeInsets(top: 0, leading: 0, bottom: 400, trailing: 0)

    /// 340 × 600 pt at 1 pt/m: the venue (210 m tall) fits on screen with room to spare.
    private func makeModel() -> C3NavMapModel {
        let model = C3NavMapModel(instance: URL(string: "https://example.com")!, storage: .disabled)
        model.updateViewSize(CGSize(width: 340, height: 600))
        model.apply(manifest)
        model.apply(LocationCatalog(locations: [stage], groups: []))
        model.setViewport(MapViewport(center: MapPoint(x: 150, y: 75), zoom: 0))
        return model
    }

    private func screenPoint(_ model: C3NavMapModel) -> CGPoint {
        model.viewport.screenPoint(for: stage.point!.point, in: model.viewSize)
    }

    @Test func selectingCentersAboveTheSheet() {
        let model = makeModel()
        model.setContentInsets(sheet, animated: false)
        model.select(stage, animated: false, zoom: 0)
        // Above the sheet (the top 200 pt). Not quite centered there, as the venue's edge
        // (30 m below the stage) stops the map at the sheet.
        #expect(screenPoint(model) == CGPoint(x: 170, y: 170))
    }

    @Test func panningLimitsAccountForTheSheet() {
        let tallSheet = EdgeInsets(top: 0, leading: 0, bottom: 480, trailing: 0)
        let model = makeModel()
        model.select(stage, animated: false, zoom: 0, insets: tallSheet)
        // Not told about the sheet, the limits keep the whole venue in the whole view, so
        // the stage stays under the sheet.
        #expect(screenPoint(model).y > 120)

        model.setContentInsets(tallSheet, animated: false)
        model.select(stage, animated: false, zoom: 0)
        #expect(screenPoint(model).y < 120)
    }

    @Test func revealsTheSelectionWhenTheSheetCoversIt() {
        let model = makeModel()
        model.selectedLocationID = stage.id
        #expect(screenPoint(model).y > 200)

        model.setContentInsets(sheet, animated: false)
        #expect(screenPoint(model).y <= 200 - 30)
        #expect(model.viewport.zoom == 0)
    }

    @Test func pointPickerReachesTheVenuesCorners() {
        let model = makeModel()
        model.setContentInsets(sheet, animated: false)
        // At 4 pt/m, the 340 × 200 pt above the sheet show 85 × 50 m, their middle 50 m
        // above the view's center. This puts that middle on the venue's corner (−30, −30).
        let corner = MapViewport(center: MapPoint(x: -30, y: -80), zoom: 2)
        model.setViewport(corner)
        // Normally the venue fills the part above the sheet, which keeps its middle 42.5 m and
        // 25 m inside the corner of the venue (−30, −30).
        #expect(model.centerPoint?.point.x == 12.5)
        #expect(model.centerPoint?.point.y == -5)

        model.pointPickerDidAppear()
        model.setViewport(corner)
        // With a picker, its pin above the sheet reaches the corner.
        #expect(model.centerPoint?.point.x == -30)
        #expect(model.centerPoint?.point.y == -30)

        model.pointPickerDidDisappear()
        // Back within the usual bounds.
        #expect(model.viewport.center.x == 12.5)
    }

    @Test func revealDoesNothingWhenVisible() {
        let model = makeModel()
        model.selectedLocationID = stage.id
        let before = model.viewport
        model.revealSelectedLocation(animated: false)
        #expect(model.viewport == before)
    }
}
