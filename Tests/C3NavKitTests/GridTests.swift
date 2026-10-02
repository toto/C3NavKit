import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct GridTests {
    let manifest = MapManifest(
        bounds: MapRect(minX: 0, minY: 0, maxX: 1200, maxY: 1200),
        settings: MapSettings(
            initialBounds: MapRect(minX: 0, minY: 0, maxX: 300, maxY: 150),
            initialLevel: 1,
            grid: MapSettings.Grid(rows: [0, 50, 100, 150], cols: [0, 100, 200, 300], invertX: false, invertY: false),
            tileServer: nil
        ),
        levels: [Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 0)],
        tileServer: URL(string: "https://tiles.example.com/")!
    )

    private func makeModel() -> C3NavMapModel {
        let model = C3NavMapModel(instance: URL(string: "https://example.com")!, storage: .disabled)
        model.updateViewSize(CGSize(width: 464, height: 600))
        model.apply(manifest)
        return model
    }

    @Test func showingASquareFitsItIntoTheView() throws {
        let model = makeModel()
        let cell = try #require(model.grid?.cell(named: "B2"))
        model.show(cell, animated: false)
        // 100 m across 400 pt (464 pt minus 2 × 32 pt padding) is 4 pt/m, i.e. zoom 2.
        #expect(model.viewport == MapViewport(center: MapPoint(x: 150, y: 75), zoom: 2))
    }

    @Test func showingASquareKeepsItClearOfContentInsets() throws {
        let model = makeModel()
        model.setContentInsets(EdgeInsets(top: 0, leading: 0, bottom: 200, trailing: 0), animated: false)
        let cell = try #require(model.grid?.cell(named: "B2"))
        model.show(cell, animated: false)
        // Centered in the upper 400 pt: 100 pt above the view's center, 25 m at 4 pt/m.
        #expect(model.viewport == MapViewport(center: MapPoint(x: 150, y: 50), zoom: 2))
    }

    @Test func instancesWithoutAGridHaveNone() {
        let model = C3NavMapModel(instance: URL(string: "https://example.com")!, storage: .disabled)
        #expect(model.grid == nil)
    }
}
