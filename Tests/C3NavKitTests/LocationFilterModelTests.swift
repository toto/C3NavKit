import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct LocationFilterModelTests {
    let manifest = MapManifest(
        bounds: MapRect(minX: 0, minY: 0, maxX: 1200, maxY: 1200),
        settings: MapSettings(initialBounds: MapRect(minX: 0, minY: 0, maxX: 300, maxY: 150), initialLevel: 1, grid: nil, tileServer: nil),
        levels: [
            Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 0),
            Level(id: 2, slug: "level-1", title: "Level 1", shortLabel: "1", levelIndex: "1", baseAltitude: 5),
        ],
        tileServer: URL(string: "https://tiles.example.com/")!
    )

    static let wc = LocationGroup(id: 84, slug: "wc", title: "WC", icon: "wc")
    static let bar = LocationGroup(id: 177, slug: "bar", title: "Bar", priority: 186)

    /// Labelled, but only when zoomed in.
    static let barLocation = Location(
        id: 1, kind: .area, slug: "bar-1", title: "Bar", icon: "local_bar",
        labelSettings: LabelSettings(minZoom: 3),
        point: LevelPoint(levelID: 1, point: MapPoint(x: 50, y: 50)), groupIDs: [177]
    )
    /// A hall's name: a label without an icon.
    static let hall = Location(
        id: 2, kind: .space, slug: "hall", title: "Hall",
        labelSettings: LabelSettings(),
        point: LevelPoint(levelID: 1, point: MapPoint(x: 250, y: 120))
    )
    // WCs aren't labelled by c3nav.
    static let wcDownstairs = Location(id: 3, kind: .space, slug: "wc-1", title: "WC", icon: "wc", point: LevelPoint(levelID: 1, point: MapPoint(x: 100, y: 40)), groupIDs: [84])
    static let wcUpstairsWest = Location(id: 4, kind: .space, slug: "wc-2", title: "WC", icon: "wc", point: LevelPoint(levelID: 2, point: MapPoint(x: 100, y: 60)), groupIDs: [84])
    static let wcUpstairsEast = Location(id: 5, kind: .space, slug: "wc-3", title: "WC", icon: "wc", point: LevelPoint(levelID: 2, point: MapPoint(x: 200, y: 100)), groupIDs: [84])

    let catalog = LocationCatalog(
        locations: [barLocation, hall, wcDownstairs, wcUpstairsWest, wcUpstairsEast],
        groups: [wc, bar]
    )

    private func makeModel(makeMarker: @escaping C3NavMapModel.MarkerProvider = MapMarker.init(location:catalog:)) -> C3NavMapModel {
        let model = C3NavMapModel(client: C3NavClient(baseURL: URL(string: "https://example.com")!), storage: .disabled, makeMarker: makeMarker)
        model.updateViewSize(CGSize(width: 340, height: 600))
        model.apply(manifest)
        model.apply(catalog)
        return model
    }

    private func markerIDs(_ model: C3NavMapModel, level: Int) -> [Int] {
        model.markers(onLevel: level).map(\.id).sorted()
    }

    @Test func showsLabelledLocationsByDefault() {
        let model = makeModel()
        #expect(markerIDs(model, level: 1) == [1, 2])
        #expect(markerIDs(model, level: 2).isEmpty)
        #expect(model.filterGroups.map(\.slug) == ["bar", "wc"])
    }

    @Test func hidingRemovesAGroupsMarkers() {
        let model = makeModel()
        model.locationFilter = .hiding(Self.bar)
        #expect(markerIDs(model, level: 1) == [2])
        #expect(model.markerPlacements(onLevel: 1, atZoom: 4).map(\.id) == [2])

        model.locationFilter = .all
        #expect(markerIDs(model, level: 1) == [1, 2])
    }

    @Test func onlyAlsoShowsUnlabelledLocationsAtAnyZoom() {
        let model = makeModel()
        model.locationFilter = .only(Self.wc)
        #expect(markerIDs(model, level: 1) == [3])
        #expect(markerIDs(model, level: 2) == [4, 5])

        // The bar is labelled from zoom 3; asked for, it shows from further out.
        model.locationFilter = .only(Self.bar)
        #expect(model.markerPlacements(onLevel: 1, atZoom: 0).map(\.id) == [1])
    }

    @Test func onlyShowsLocationsTheMarkerProviderLeavesOut() {
        let model = makeModel { location, catalog in
            location.kind == .space ? nil : MapMarker(location: location, catalog: catalog)
        }
        #expect(markerIDs(model, level: 1) == [1])
        model.locationFilter = .only(Self.wc)
        #expect(markerIDs(model, level: 2) == [4, 5])
    }

    @Test func selectedLocationIsShownWhateverTheFilter() {
        let model = makeModel()
        model.locationFilter = .only(Self.wc)
        model.select(Self.hall, animated: false)
        #expect(model.markerPlacements(onLevel: 1, atZoom: 3).map(\.id).sorted() == [2, 3])
    }

    @Test func showingAGroupStaysOnTheLevelIfItHasLocations() {
        let model = makeModel()
        model.show(Self.wc, animated: false)
        #expect(model.locationFilter == .only(groupIDs: [84]))
        #expect(model.selectedLevelID == 1)
        // A lone location, shown like a selected one.
        #expect(model.viewport == MapViewport(center: MapPoint(x: 100, y: 40), zoom: 3.5))
    }

    @Test func showingAGroupSwitchesToTheLevelWithTheMostAndFramesThem() {
        let model = makeModel()
        model.show(Self.bar, animated: false)
        model.selectedLevelID = 2
        model.show(Self.bar, animated: false)
        #expect(model.selectedLevelID == 1)

        model.selectedLevelID = 2
        model.show(Self.wc, animated: false)
        #expect(model.selectedLevelID == 2)
        #expect(model.viewport.center == MapPoint(x: 150, y: 80))
        // 100 m across 220 pt (340 pt minus 2 × 60 pt padding).
        #expect(abs(model.viewport.zoom - log2(220.0 / 100)) < 1e-9)
    }

    @Test func groupsAreFoundBySearch() {
        let model = makeModel()
        #expect(model.searchGroups("wc").map(\.id) == [84])
        #expect(model.locations(in: Self.wc).map(\.id) == [3, 4, 5])
    }
}
