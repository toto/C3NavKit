import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct SelectionTests {
    let manifest = MapManifest(
        bounds: MapRect(minX: 0, minY: 0, maxX: 1200, maxY: 1200),
        settings: MapSettings(initialBounds: MapRect(minX: 0, minY: 0, maxX: 300, maxY: 150), initialLevel: 1, grid: nil, tileServer: nil),
        levels: [
            Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 0),
            Level(id: 2, slug: "level-1", title: "Level 1", shortLabel: "1", levelIndex: "1", baseAltitude: 5),
        ],
        tileServer: URL(string: "https://tiles.example.com/")!
    )

    /// A point of interest upstairs.
    let poi = Location(id: 10, kind: .poi, slug: "bar", title: "Bar", point: LevelPoint(levelID: 2, point: MapPoint(x: 100, y: 80)))

    /// A 40 × 20 m area downstairs.
    let area = Location(
        id: 11,
        kind: .area,
        slug: "stage",
        title: "Stage",
        point: LevelPoint(levelID: 1, point: MapPoint(x: 200, y: 100)),
        bounds: MapRect(minX: 180, minY: 90, maxX: 220, maxY: 110)
    )

    private func makeModel() -> C3NavMapModel {
        let model = C3NavMapModel(instance: URL(string: "https://example.com")!)
        model.updateViewSize(CGSize(width: 340, height: 600))
        model.apply(manifest)
        return model
    }

    @Test func selectingSwitchesLevelAndCentersPoint() {
        let model = makeModel()
        model.select(poi, animated: false)
        #expect(model.selectedLocationID == 10)
        #expect(model.selectedLevelID == 2)
        #expect(model.viewport == MapViewport(center: MapPoint(x: 100, y: 80), zoom: 3.5))
    }

    @Test func tapEndingALongPressKeepsTheDroppedPin() {
        let model = makeModel()
        model.allowsDroppingPins = true
        let center = CGPoint(x: 170, y: 300)

        model.touchDidBegin()
        model.dropPin(at: center)
        model.mapTapped()
        #expect(model.droppedPin != nil)
        // The next tap removes it.
        model.touchDidBegin()
        model.mapTapped()
        #expect(model.droppedPin == nil)

        // The same on a marker, also when the long press didn't end with a tap.
        model.touchDidBegin()
        model.dropPin(at: center)
        model.markerTapped(locationID: 10)
        #expect(model.droppedPin != nil)
        #expect(model.selectedLocationID == nil)
        model.touchDidBegin()
        model.dropPin(at: center)
        model.touchDidBegin()
        model.markerTapped(locationID: 10)
        #expect(model.droppedPin == nil)
        #expect(model.selectedLocationID == 10)
    }

    @Test func selectingAnAreaFitsItsBounds() {
        let model = makeModel()
        model.select(area, animated: false)
        // 40 m across 276 pt (340 pt minus 2 × 32 pt padding).
        #expect(model.selectedLevelID == 1)
        #expect(model.viewport.center == MapPoint(x: 200, y: 100))
        #expect(abs(model.viewport.zoom - log2(276 / 40)) < 1e-9)
    }

    @Test func selectingUsesRequestedZoom() {
        let model = makeModel()
        model.select(area, animated: false, zoom: 2)
        #expect(model.viewport.zoom == 2)
    }

    @Test func selectingCentersInTheUncoveredPart() {
        let model = makeModel()
        // A sheet covers the bottom 300 pt, so the point goes 150 pt above the view center.
        model.select(poi, animated: false, zoom: 3, insets: EdgeInsets(top: 0, leading: 0, bottom: 300, trailing: 0))
        let screenPoint = model.viewport.screenPoint(for: MapPoint(x: 100, y: 80), in: model.viewSize)
        #expect(screenPoint == CGPoint(x: 170, y: 150))
    }

    @Test func selectingBeforeTheMapIsOnScreenMovesThereLater() {
        let model = C3NavMapModel(instance: URL(string: "https://example.com")!)
        model.apply(manifest)
        model.select(poi, animated: false)
        #expect(model.selectedLevelID == 2)

        model.updateViewSize(CGSize(width: 340, height: 600))
        #expect(model.viewport == MapViewport(center: MapPoint(x: 100, y: 80), zoom: 3.5))
        // Later resizes don't jump back to the initial bounds.
        model.updateViewSize(CGSize(width: 600, height: 340))
        #expect(model.viewport.center == MapPoint(x: 100, y: 80))
    }

    @Test func selectedLabelIsShownAsPin() throws {
        let model = makeModel()
        let hall = Location(
            id: 12,
            kind: .space,
            slug: "hall",
            title: "Hall",
            labelSettings: LabelSettings(),
            point: LevelPoint(levelID: 1, point: MapPoint(x: 150, y: 75))
        )
        model.apply(LocationCatalog(locations: [hall], groups: []))
        #expect(model.markerPlacements(onLevel: 1, atZoom: 1).first?.iconFrame == nil)

        model.select(hall, animated: false)
        let placement = try #require(model.markerPlacements(onLevel: 1, atZoom: 1).first)
        #expect(placement.marker.style == .pin)
        #expect(placement.iconFrame != nil)
    }

    @Test func selectedLocationWithoutMarkerGetsOne() throws {
        let model = makeModel()
        // No label settings, so no marker of its own.
        model.apply(LocationCatalog(locations: [poi], groups: []))
        #expect(model.markerPlacements(onLevel: 2, atZoom: 3).isEmpty)

        model.select(poi, animated: false)
        let placement = try #require(model.markerPlacements(onLevel: 2, atZoom: 3).first)
        #expect(placement.id == poi.id)
        #expect(placement.iconFrame != nil)
        // Only on its own level.
        #expect(model.markerPlacements(onLevel: 1, atZoom: 3).isEmpty)
    }

    @Test func searchFindsNothingUntilLocationsAreLoaded() {
        let model = makeModel()
        #expect(model.searchLocations("bar").isEmpty)
        model.apply(LocationCatalog(locations: [poi, area], groups: []))
        #expect(model.searchLocations("bar").map(\.id) == [10])
    }
}
