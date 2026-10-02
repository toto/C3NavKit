import Foundation
import Testing
@testable import C3NavCore

/// Decodes entries captured from https://39c3.c3nav.de (trimmed).
struct LocationTests {
    static let json = """
        [
          {"locationtype": "level", "id": 1, "slug": "level-0", "title": "Level 0", "subtitle": "Level",
           "effective_icon": "layers", "effective_label_settings": null, "label_override": null, "groups": []},
          {"locationtype": "area", "id": 579, "slug": "heaven", "title": "Heaven", "subtitle": "Area, K7-M9, Hall X, Level 1",
           "effective_icon": "cloud_queue", "effective_label_settings": {"min_zoom": 1.2, "max_zoom": 10.0, "font_size": 20},
           "label_override": null, "groups": [630, 633], "point": [2, 202.42, 191.32], "bounds": [[189.0, 175.0], [216.0, 208.0]]},
          {"locationtype": "poi", "id": 631, "space": 6, "slug": "gate-h2", "title": "Gate H2: Delivery West/Hall H", "subtitle": "Gate",
           "effective_icon": "door_front", "effective_label_settings": {"min_zoom": 2.6, "max_zoom": 10.0, "font_size": 16},
           "label_override": "Gate H2", "groups": [786], "geometry": null, "point": [1, 51.15, 189.34]},
          {"locationtype": "space", "id": 6, "slug": "hall-h", "title": "Hall H", "subtitle": "Space",
           "effective_icon": null, "effective_label_settings": {"min_zoom": -10.0, "max_zoom": 1.8, "font_size": 24},
           "label_override": "", "groups": [], "point": [1, 149.46, 112.26]},
          {"locationtype": "locationgroup", "id": 786, "slug": "gate", "title": "Gate", "category": 6, "priority": 0,
           "hierarchy": 0, "color": null, "effective_icon": "door_front", "locations": [631]},
          {"locationtype": "locationgroup", "id": 630, "slug": "important", "title": "Important", "category": 1, "priority": 150,
           "hierarchy": 0, "color": null, "effective_icon": null, "locations": [579]},
          {"locationtype": "locationgroup", "id": 633, "slug": "sky", "title": "Sky", "category": 4, "priority": 1,
           "hierarchy": 0, "color": "#99CEFF", "effective_icon": null, "locations": [579]},
          {"locationtype": "dynamiclocation", "id": 9999, "slug": "somewhere", "title": "Somewhere"}
        ]
        """

    let catalog: LocationCatalog

    init() throws {
        catalog = try C3NavClient.makeDecoder().decode(LocationCatalog.self, from: Data(Self.json.utf8))
    }

    @Test func decodesLocationsAndGroupsAndSkipsUnknownTypes() {
        #expect(catalog.locations.map(\.id) == [1, 579, 631, 6])
        #expect(catalog.groups.map(\.id) == [786, 630, 633])
    }

    @Test func decodesLocationDetails() throws {
        let gate = try #require(catalog.location(id: 631))
        #expect(gate.kind == .poi)
        #expect(gate.labelOverride == "Gate H2")
        #expect(gate.icon == "door_front")
        #expect(gate.point == LevelPoint(levelID: 1, point: MapPoint(x: 51.15, y: 189.34)))
        #expect(gate.labelSettings == LabelSettings(minZoom: 2.6, maxZoom: 10, fontSize: 16))
        #expect(catalog.groups(of: gate).map(\.title) == ["Gate"])
        #expect(gate.spaceID == 6)
        // Spaces aren't in a space themselves.
        #expect(catalog.locations.first { $0.kind == .space }?.spaceID == nil)
    }

    @Test func emptyLabelOverrideMeansNone() {
        #expect(catalog.location(id: 6)?.labelOverride == nil)
    }

    @Test func decodesGroupColors() {
        #expect(catalog.group(id: 633)?.color == SRGBColor(hex: "#99CEFF"))
        #expect(catalog.group(id: 630)?.color == nil)
    }

    @Test func markersForLabelledLocationsOnly() throws {
        let markers = catalog.locations.compactMap { MapMarker(location: $0, catalog: catalog) }
        // The level has no point or label settings.
        #expect(markers.map(\.id) == [579, 631, 6])

        let gate = try #require(markers.first { $0.id == 631 })
        #expect(gate.title == "Gate H2")
        #expect(gate.style == .pin)
        #expect(gate.levelID == 1)
        #expect(gate.minZoom == 2.6)

        let hall = try #require(markers.first { $0.id == 6 })
        #expect(hall.title == "Hall H")
        #expect(hall.style == .label)
    }

    @Test func markerTakesPriorityFromMostImportantGroupAndColorFromMostImportantColoredOne() throws {
        let heaven = try #require(catalog.location(id: 579).flatMap { MapMarker(location: $0, catalog: catalog) })
        #expect(heaven.groupPriority == 150)
        #expect(heaven.groupColor == SRGBColor(hex: "#99CEFF"))
    }
}

struct SRGBColorTests {
    @Test(arguments: ["#FAF0C7", "#faf0c7", "FAF0C7"])
    func parsesHex(hex: String) {
        #expect(SRGBColor(hex: hex) == SRGBColor(red: 250 / 255, green: 240 / 255, blue: 199 / 255))
    }

    @Test func parsesShortHex() {
        #expect(SRGBColor(hex: "#0f0") == SRGBColor(red: 0, green: 1, blue: 0))
    }

    @Test(arguments: ["", "#12345", "#GGGGGG"])
    func rejectsInvalidHex(hex: String) {
        #expect(SRGBColor(hex: hex) == nil)
    }

    @Test(arguments: ["#D3ABE3", "#FFB0AF", "#C9EDDB", "#99CEFF", "#808080"])
    func hsbRoundTrips(hex: String) throws {
        let color = try #require(SRGBColor(hex: hex))
        let hsb = color.hsb
        let roundTripped = SRGBColor(hue: hsb.hue, saturation: hsb.saturation, brightness: hsb.brightness)
        #expect(abs(roundTripped.red - color.red) < 1e-9)
        #expect(abs(roundTripped.green - color.green) < 1e-9)
        #expect(abs(roundTripped.blue - color.blue) < 1e-9)
    }
}

struct MarkerOrderTests {
    private func marker(_ id: Int, minZoom: Double = 0, maxZoom: Double = 10, groupPriority: Int = 0, fontSize: Double = 16, rank: Int = 0) -> MapMarker {
        MapMarker(id: id, levelID: 1, point: .zero, title: "\(id)", minZoom: minZoom, maxZoom: maxZoom, fontSize: fontSize, groupPriority: groupPriority, rank: rank)
    }

    @Test func orderFollowsDocumentedKeys() {
        let zoom = 3.0
        let expected = [
            marker(9, minZoom: 5),                      // selected, even though not visible yet
            marker(8, minZoom: 3, rank: 1),             // higher rank
            marker(7, minZoom: -10),                    // lowest minZoom
            marker(6, minZoom: 1, groupPriority: 100),  // then group priority…
            marker(5, minZoom: 1, fontSize: 20),        // …then font size…
            marker(2, minZoom: 1),                      // …then id
            marker(3, minZoom: 1),
        ]
        let sorted = expected.shuffled().sorted { $0.precedes($1, atZoom: zoom, selectedID: 9) }
        #expect(sorted.map(\.id) == expected.map(\.id))
    }
}
