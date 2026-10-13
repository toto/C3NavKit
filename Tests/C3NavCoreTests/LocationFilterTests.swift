import Foundation
import Testing
@testable import C3NavCore

struct LocationFilterTests {
    private static func location(_ id: Int, _ title: String, groups: [Int], level: Int? = 1) -> Location {
        Location(
            id: id,
            kind: .space,
            slug: "s:\(id)",
            title: title,
            point: level.map { LevelPoint(levelID: $0, point: .zero) },
            groupIDs: groups
        )
    }

    static let wc = LocationGroup(id: 84, slug: "wc", title: "WC", subtitle: "WC Group, 3 locations", categoryID: 5, searchTerms: "Toilette")
    static let wcForMen = LocationGroup(id: 86, slug: "wc-for-men", title: "WC for Men", categoryID: 5)
    static let bar = LocationGroup(id: 177, slug: "bar", title: "Bar", categoryID: 1, priority: 186)
    static let helpdesk = LocationGroup(id: 628, slug: "helpdesk", title: "Helpdesk", categoryID: 1, priority: 200)
    /// Only sets a color; c3nav doesn't offer it in search.
    static let backstage = LocationGroup(id: 203, slug: "g:203", title: "Backstage", categoryID: 4, canSearch: false)
    static let empty = LocationGroup(id: 626, slug: "bakery", title: "Bakery", categoryID: 1)

    static let mensWC = location(1, "WC Men", groups: [84, 86])
    static let allGenderWC = location(2, "WC", groups: [84], level: 2)
    static let unplacedWC = location(3, "WC Somewhere", groups: [84], level: nil)
    static let barLocation = location(4, "Bar", groups: [177, 203])
    static let hall = location(5, "Hall", groups: [])
    static let backstageRoom = location(6, "Room", groups: [203])

    let catalog = LocationCatalog(
        locations: [mensWC, allGenderWC, unplacedWC, barLocation, hall, backstageRoom],
        groups: [wc, wcForMen, bar, helpdesk, backstage, empty]
    )

    @Test func filterGroupsAreSearchableGroupsWithLocationsOnTheMap() {
        // By kind of group, then priority; no helpdesk (no locations), bakery or backstage.
        #expect(catalog.filterGroups.map(\.slug) == ["bar", "wc", "wc-for-men"])
        #expect(catalog.group(slug: "wc")?.id == 84)
        #expect(catalog.group(slug: "nope") == nil)
    }

    @Test func locationsInAGroupNeedAPoint() {
        #expect(catalog.locations(in: Self.wc).map(\.id) == [1, 2])
        #expect(catalog.locations(in: Self.empty).isEmpty)
    }

    @Test func searchFindsGroups() {
        #expect(catalog.searchGroups("wc").map(\.slug) == ["wc", "wc-for-men"])
        #expect(catalog.searchGroups("toilette").map(\.slug) == ["wc"])
        #expect(catalog.searchGroups("men").map(\.slug) == ["wc-for-men"])
        #expect(catalog.searchGroups("backstage").isEmpty)
        #expect(catalog.searchGroups("").isEmpty)
        #expect(catalog.searchGroups("wc", limit: 1).count == 1)
    }

    @Test func onlyShowsLocationsInAnyOfTheGroups() {
        let filter = LocationFilter.only(Self.wcForMen, Self.bar)
        #expect(catalog.locations.filter { filter.includes($0, in: catalog) }.map(\.id) == [1, 4])
        #expect(LocationFilter.only(groupIDs: []).includes(Self.hall, in: catalog) == false)
    }

    @Test func onlyShowsListedLocations() {
        let filter = LocationFilter.only(locationIDs: [2, 5])
        #expect(catalog.locations.filter { filter.includes($0, in: catalog) }.map(\.id) == [2, 5])
        #expect(LocationFilter.only(Self.hall) == .only(groupIDs: [], locationIDs: [5]))
        #expect(filter.shows(Self.hall, in: catalog))
        #expect(!filter.shows(Self.mensWC, in: catalog))
    }

    @Test func onlyCombinesGroupsAndLocations() {
        let filter = LocationFilter.only(groupIDs: [177], locationIDs: [5])
        #expect(catalog.locations.filter { filter.includes($0, in: catalog) }.map(\.id) == [4, 5])
    }

    @Test func togglingLocations() {
        var filter = LocationFilter.only(Self.wc).setting(Self.hall, shown: true)
        #expect(filter == .only(groupIDs: [84], locationIDs: [5]))
        // Toggling groups keeps the locations.
        filter = filter.setting(Self.bar, shown: true)
        #expect(filter == .only(groupIDs: [84, 177], locationIDs: [5]))
        #expect(filter.setting(Self.hall, shown: false) == .only(groupIDs: [84, 177]))

        // Single locations can't be hidden.
        #expect(LocationFilter.all.setting(Self.hall, shown: false) == .all)
        #expect(LocationFilter.hiding(Self.wc).setting(Self.hall, shown: true) == .hiding(Self.wc))
    }

    @Test func hidingKeepsLocationsWithAGroupStillShown() {
        // Also a plain WC, which is still shown.
        #expect(LocationFilter.hiding(Self.wcForMen).includes(Self.mensWC, in: catalog))
        #expect(!LocationFilter.hiding(Self.wcForMen, Self.wc).includes(Self.mensWC, in: catalog))
        #expect(!LocationFilter.hiding(Self.wc).includes(Self.allGenderWC, in: catalog))
    }

    @Test func hidingIgnoresGroupsThatCannotBeFilteredBy() {
        // The bar's color group can't be hidden, and doesn't keep the bar shown.
        #expect(!LocationFilter.hiding(Self.bar).includes(Self.barLocation, in: catalog))
        // Locations without a filter group are never hidden.
        let everything = LocationFilter.hiding(groupIDs: Set(catalog.groups.map(\.id)))
        #expect(everything.includes(Self.hall, in: catalog))
        #expect(everything.includes(Self.backstageRoom, in: catalog))
    }

    @Test func togglingGroups() {
        var filter = LocationFilter.all
        #expect(filter.shows(Self.bar))

        filter = filter.setting(Self.bar, shown: false)
        #expect(filter == .hiding(groupIDs: [177]))
        #expect(!filter.shows(Self.bar))
        #expect(filter.shows(Self.wc))

        filter = filter.setting(Self.wc, shown: false).setting(Self.bar, shown: true)
        #expect(filter == .hiding(groupIDs: [84]))
        #expect(filter.setting(Self.wc, shown: true) == .all)

        filter = LocationFilter.only(Self.wc).setting(Self.bar, shown: true)
        #expect(filter == .only(groupIDs: [84, 177]))
        #expect(filter.setting(Self.wc, shown: false) == .only(groupIDs: [177]))
    }

    @Test func decodesGroupSearchFields() throws {
        let json = #"[{"locationtype": "locationgroup", "id": 84, "slug": "wc", "effective_slug": "wc", "title": "WC", "subtitle": "WC Group, 44 locations", "can_search": false, "add_search": "Toilette", "category": 5, "locations": [91]}]"#
        let group = try #require(C3NavClient.decode(LocationCatalog.self, from: Data(json.utf8), path: "").groups.first)
        #expect(group.subtitle == "WC Group, 44 locations")
        #expect(group.searchTerms == "Toilette")
        #expect(!group.canSearch)
    }
}
