import CoreGraphics
import Foundation
import Observation
import SwiftUI
import Testing
@testable import C3NavCore
@testable import C3NavKit

/// Favorites as an app might keep them.
@MainActor
@Observable
private final class FavoritesStore {
    var ids: Set<Int> = []
}

@MainActor
struct FavoritesModelTests {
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

    private func makeModel(
        loaded: Bool = true,
        makeMarker: @escaping C3NavMapModel.MarkerProvider = MapMarker.init(location:catalog:)
    ) -> C3NavMapModel {
        let model = C3NavMapModel(client: C3NavClient(baseURL: URL(string: "https://example.com")!), storage: .disabled, makeMarker: makeMarker)
        model.updateViewSize(CGSize(width: 340, height: 600))
        model.apply(manifest)
        if loaded {
            model.apply(catalog)
        }
        return model
    }

    private func markerIDs(_ model: C3NavMapModel, level: Int) -> [Int] {
        model.markers(onLevel: level).map(\.id).sorted()
    }

    private func marker(_ model: C3NavMapModel, id: Int) -> MapMarker? {
        [1, 2].flatMap { model.markers(onLevel: $0) }.first { $0.id == id }
    }

    /// Lets scheduled main actor work run until `condition` holds, or gives up.
    private func settle(until condition: () -> Bool) async {
        for _ in 0..<100 where !condition() {
            await Task.yield()
        }
    }

    // MARK: - Favorites

    @Test func favoritesAreFlagged() {
        let model = makeModel()
        #expect(marker(model, id: 1)?.isFavorite == false)
        model.favoriteLocationIDs = [1]
        #expect(marker(model, id: 1)?.isFavorite == true)
        #expect(marker(model, id: 2)?.isFavorite == false)
        model.favoriteLocationIDs = []
        #expect(marker(model, id: 1)?.isFavorite == false)
    }

    @Test func unlabelledFavoritesAreShownAtAnyZoom() throws {
        let model = makeModel()
        #expect(markerIDs(model, level: 2).isEmpty)
        model.favoriteLocationIDs = [4]
        let favorite = try #require(marker(model, id: 4))
        #expect(favorite.style == .pin)
        #expect(favorite.minZoom <= -10 && favorite.maxZoom >= 10)
        #expect(model.markerPlacements(onLevel: 2, atZoom: -2).map(\.id) == [4])

        // The bar is labelled from zoom 3; as a favorite, from further out.
        model.favoriteLocationIDs = [1]
        #expect(model.markerPlacements(onLevel: 1, atZoom: 0).map(\.id).contains(1))
    }

    @Test func favoriteLabelsBecomePins() {
        let model = makeModel()
        #expect(marker(model, id: 2)?.style == .label)
        model.favoriteLocationIDs = [2]
        #expect(marker(model, id: 2)?.style == .pin)
    }

    @Test func filtersApplyToFavorites() {
        let model = makeModel()
        model.favoriteLocationIDs = [1, 4]
        model.locationFilter = .only(Self.wc)
        #expect(markerIDs(model, level: 1) == [3])
        #expect(marker(model, id: 4)?.isFavorite == true)
        model.locationFilter = .hiding(Self.wc)
        #expect(markerIDs(model, level: 1) == [1, 2])
        #expect(markerIDs(model, level: 2).isEmpty)
    }

    @Test func unknownFavoritesAreIgnored() {
        let model = makeModel()
        model.favoriteLocationIDs = [99]
        #expect(markerIDs(model, level: 1) == [1, 2])
        #expect(markerIDs(model, level: 2).isEmpty)
    }

    @Test func favoritesSetBeforeLocationsLoad() {
        let model = makeModel(loaded: false)
        model.favoriteLocationIDs = [4]
        model.apply(catalog)
        #expect(marker(model, id: 4)?.isFavorite == true)
    }

    @Test func markersForListsAreFlagged() {
        let model = makeModel()
        model.favoriteLocationIDs = [3]
        #expect(model.marker(for: Self.wcDownstairs)?.isFavorite == true)
        #expect(model.marker(for: Self.barLocation)?.isFavorite == false)
    }

    @Test func selectedFavoriteIsFlagged() throws {
        let model = makeModel()
        model.favoriteLocationIDs = [4]
        model.locationFilter = .only(Self.bar)
        model.select(Self.wcUpstairsWest, animated: false)
        let placement = try #require(model.markerPlacements(onLevel: 2, atZoom: 3).first { $0.id == 4 })
        #expect(placement.marker.isFavorite)
    }

    // MARK: - Showing locations

    @Test func showingLocationsFiltersAndFramesThem() {
        let model = makeModel()
        model.selectedLevelID = 1
        model.show([Self.barLocation, Self.wcUpstairsWest, Self.wcUpstairsEast], animated: false)
        #expect(model.locationFilter == .only(locationIDs: [1, 4, 5]))
        // The current level has one of them.
        #expect(model.selectedLevelID == 1)
        #expect(model.viewport == MapViewport(center: MapPoint(x: 50, y: 50), zoom: 3.5))

        model.selectedLevelID = 2
        model.show([Self.wcDownstairs, Self.hall, Self.wcUpstairsWest], animated: false)
        #expect(model.selectedLevelID == 2)
        model.show([Self.wcDownstairs, Self.hall], animated: false)
        #expect(model.selectedLevelID == 1)
        #expect(markerIDs(model, level: 1) == [2, 3])
    }

    @Test func showingNoLocations() {
        let model = makeModel()
        model.selectedLevelID = 2
        let viewport = model.viewport
        model.show([Location](), animated: false)
        #expect(model.locationFilter == .only(locationIDs: []))
        #expect(model.selectedLevelID == 2)
        #expect(model.viewport == viewport)
        #expect(markerIDs(model, level: 1).isEmpty)
    }

    // MARK: - Marker refresh

    @Test func markersFollowObservableStateTheProviderReads() async {
        let store = FavoritesStore()
        let model = makeModel { location, catalog in
            guard var marker = MapMarker(location: location, catalog: catalog) else { return nil }
            marker.rank = store.ids.contains(location.id) ? 1 : 0
            return marker
        }
        #expect(marker(model, id: 1)?.rank == 0)
        store.ids.insert(1)
        await settle { marker(model, id: 1)?.rank == 1 }
        #expect(marker(model, id: 1)?.rank == 1)
    }

    @Test func changesAreCoalesced() async {
        let store = FavoritesStore()
        var builds = 0
        let model = makeModel { location, catalog in
            if location.id == 1 { builds += 1 }
            _ = store.ids
            return MapMarker(location: location, catalog: catalog)
        }
        #expect(builds == 1)
        store.ids.insert(1)
        store.ids.insert(2)
        store.ids.insert(3)
        await settle { builds > 1 }
        // Give any extra rebuild a chance to happen.
        for _ in 0..<20 { await Task.yield() }
        #expect(builds == 2)
    }

    @Test func unrelatedChangesDontRebuildMarkers() async {
        var builds = 0
        let model = makeModel { location, catalog in
            if location.id == 1 { builds += 1 }
            return MapMarker(location: location, catalog: catalog)
        }
        model.selectedLevelID = 2
        model.select(Self.hall, animated: false)
        model.zoom(by: 1)
        for _ in 0..<20 { await Task.yield() }
        #expect(builds == 1)
    }

    @Test func replacingTheProvider() {
        let model = makeModel()
        model.favoriteLocationIDs = [4]
        model.markerProvider = { _, _ in nil }
        #expect(markerIDs(model, level: 1).isEmpty)
        // Favorites are still shown.
        #expect(markerIDs(model, level: 2) == [4])
    }

    @Test func invalidatingMarkers() {
        nonisolated(unsafe) var hidesBar = false
        let model = makeModel { location, catalog in
            hidesBar && location.id == 1 ? nil : MapMarker(location: location, catalog: catalog)
        }
        #expect(model.markerPlacements(onLevel: 1, atZoom: 4).map(\.id).contains(1))
        hidesBar = true
        model.invalidateMarkers()
        #expect(markerIDs(model, level: 1) == [2])
        #expect(!model.markerPlacements(onLevel: 1, atZoom: 4).map(\.id).contains(1))
    }

    @Test func invalidatingBeforeLocationsLoad() {
        let model = makeModel(loaded: false)
        model.invalidateMarkers()
        #expect(markerIDs(model, level: 1).isEmpty)
    }

    // MARK: - Badges

    @Test func standardBadgeIsAStarOnFavorites() {
        var marker = MapMarker(id: 1, levelID: 1, point: .zero, title: "Bar")
        #expect(MarkerStyle.standard.badge(marker) == nil)
        marker.isFavorite = true
        #expect(MarkerStyle.standard.badge(marker) == .favorite)
        #expect(MarkerStyle.standardBadge(for: marker)?.symbolName == "star.fill")
        #expect(MarkerStyle(badge: { _ in nil }).badge(marker) == nil)
    }

    @Test func badgeSymbolExists() {
        #expect(NSImage(systemSymbolName: MarkerBadge.favorite.symbolName, accessibilityDescription: nil) != nil)
    }
}
