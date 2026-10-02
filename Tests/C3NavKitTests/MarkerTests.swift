import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import C3NavCore
@testable import C3NavKit

struct MarkerStyleTests {
    @Test(arguments: MarkerStyle.sfSymbolNames.sorted { $0.key < $1.key })
    func symbolExists(materialName: String, sfSymbolName: String) {
        #expect(NSImage(systemSymbolName: sfSymbolName, accessibilityDescription: nil) != nil, "\(materialName) → \(sfSymbolName)")
    }

    @Test func unknownIconsFallBackToPin() {
        let marker = MapMarker(id: 1, levelID: 1, point: .zero, title: "?", icon: "not_a_material_icon")
        #expect(MarkerStyle.standardSymbolName(for: marker) == "mappin")
    }

    @Test(arguments: ["#A0F998", "#FAF0C7", "#99CEFF", "#FFB0AF", "#D3ABE3", "#ffddba", "#FFFFFF"])
    func labelTextIsReadableOnTheMap(groupHex: String) throws {
        let pin = MarkerStyle.pinColor(fromGroupColor: try #require(SRGBColor(hex: groupHex)))
        let resolved = Color.Resolved(red: Float(pin.red), green: Float(pin.green), blue: Float(pin.blue))
        let text = MarkerStyle.readableTextColor(for: resolved)

        func luminance(_ color: Color.Resolved) -> Float {
            0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue
        }
        let mapGrey = Color.Resolved(red: 220 / 255, green: 220 / 255, blue: 220 / 255)
        let contrast = (luminance(mapGrey) + 0.05) / (luminance(text) + 0.05)
        #expect(contrast >= 7, "contrast \(contrast) for \(groupHex)")
    }

    @Test(arguments: ["#A0F998", "#FAF0C7", "#99CEFF", "#FFB0AF", "#D3ABE3", "#ffddba", "#FFFFFF"])
    func labelTextIsReadableOnTheDarkMap(groupHex: String) throws {
        let pin = MarkerStyle.pinColor(fromGroupColor: try #require(SRGBColor(hex: groupHex)))
        let resolved = Color.Resolved(red: Float(pin.red), green: Float(pin.green), blue: Float(pin.blue))
        let text = MarkerStyle.readableTextColor(for: resolved, onDarkMap: true)

        func luminance(_ color: Color.Resolved) -> Float {
            0.2126 * color.linearRed + 0.7152 * color.linearGreen + 0.0722 * color.linearBlue
        }
        let floor = TilePalette.dark(try #require(SRGBColor(hex: "#eeeeee")))
        let darkFloor = Color.Resolved(red: Float(floor.red), green: Float(floor.green), blue: Float(floor.blue))
        let contrast = (luminance(text) + 0.05) / (luminance(darkFloor) + 0.05)
        #expect(contrast >= 7, "contrast \(contrast) for \(groupHex)")
    }

    @Test func darkTextColorsStayAsTheyAre() {
        let dark = Color.Resolved(red: 0.05, green: 0.1, blue: 0.2)
        #expect(MarkerStyle.readableTextColor(for: dark) == dark)
    }

    @Test func pinColorKeepsHueButIsVivid() throws {
        let pastel = try #require(SRGBColor(hex: "#D3ABE3"))  // "Bar" on 39C3
        let pin = MarkerStyle.pinColor(fromGroupColor: pastel).hsb
        #expect(abs(pin.hue - pastel.hsb.hue) < 1e-9)
        #expect(pin.saturation >= 0.5)
        #expect(pin.brightness <= 0.8)
    }
}

@MainActor
struct MarkerMetricsTests {
    @Test func shortLabelsStayOnOneLine() {
        let marker = MapMarker(id: 1, levelID: 1, point: .zero, title: "Bar")
        let footprint = MarkerMetrics.footprint(for: marker, isSelected: false)
        let size = footprint.labelSize ?? .zero
        #expect(footprint.iconDiameter == Double(MarkerMetrics.iconDiameter))
        #expect(size.width > 10)
        #expect(size.height < 20)
    }

    @Test func longLabelsWrapToTwoLinesAtMost() throws {
        let marker = MapMarker(id: 1, levelID: 1, point: .zero, title: String(repeating: "Chaos Computer Club ", count: 5))
        let font = MarkerMetrics.labelFont(for: marker, isSelected: false)
        let size = MarkerMetrics.measure(marker.title, font: font)
        let oneLine = MarkerMetrics.measure("Chaos", font: font)
        #expect(size.width <= font.maxWidth)
        #expect(size.height == oneLine.height * 2)
    }
}

@MainActor
struct MapModelMarkerTests {
    /// Entries captured from https://39c3.c3nav.de (trimmed), as in C3NavCoreTests.
    static let json = """
        [
          {"locationtype": "level", "id": 1, "slug": "level-0", "title": "Level 0", "subtitle": "Level",
           "effective_icon": "layers", "effective_label_settings": null, "label_override": null, "groups": []},
          {"locationtype": "area", "id": 579, "slug": "heaven", "title": "Heaven", "subtitle": "Area, K7-M9, Hall X, Level 1",
           "effective_icon": "cloud_queue", "effective_label_settings": {"min_zoom": 1.2, "max_zoom": 10.0, "font_size": 20},
           "label_override": null, "groups": [630, 633], "point": [2, 202.42, 191.32], "bounds": [[189.0, 175.0], [216.0, 208.0]]},
          {"locationtype": "poi", "id": 631, "slug": "gate-h2", "title": "Gate H2: Delivery West/Hall H", "subtitle": "Gate",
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

    @Test func markersAreGroupedByLevel() {
        let model = C3NavMapModel(instance: URL(string: "https://example.com")!)
        model.apply(catalog)
        #expect(model.markers(onLevel: 1).map(\.id).sorted() == [6, 631])
        #expect(model.markers(onLevel: 2).map(\.id) == [579])
    }

    @Test func markerProviderCanFilterAndRank() {
        let model = C3NavMapModel(client: C3NavClient(baseURL: URL(string: "https://example.com")!)) { location, catalog in
            guard location.kind == .poi, var marker = MapMarker(location: location, catalog: catalog) else { return nil }
            marker.rank = 1
            return marker
        }
        model.apply(catalog)
        #expect(model.markers(onLevel: 1).map(\.id) == [631])
        #expect(model.markers(onLevel: 1).first?.rank == 1)
    }

    @Test func placementsRespectZoomRangesAndSelection() {
        let model = C3NavMapModel(instance: URL(string: "https://example.com")!)
        model.apply(catalog)
        // The gate only shows from zoom 2.6; "Hall H" is a label shown from far out, up to zoom 1.8.
        #expect(model.markerPlacements(onLevel: 1, atZoom: 1).map(\.id) == [6])
        #expect(model.markerPlacements(onLevel: 1, atZoom: 2).isEmpty)
        #expect(model.markerPlacements(onLevel: 1, atZoom: 3).map(\.id) == [631])

        model.selectedLocationID = 631
        #expect(model.markerPlacements(onLevel: 1, atZoom: 1).first?.id == 631)
        #expect(model.selectedLocation?.slug == "gate-h2")
    }

    /// Talks to the real server. Run with `C3NAV_LIVE_TESTS=1 swift test`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["C3NAV_LIVE_TESTS"] != nil))
    func liveLayoutsHaveNoOverlaps() async throws {
        let client = C3NavClient(baseURL: URL(string: "https://39c3.c3nav.de")!)
        let model = C3NavMapModel(client: client)
        model.apply(try await client.locations())
        for zoom in stride(from: -1.0, through: 5, by: 0.5) {
            let placements = model.markerPlacements(onLevel: 1, atZoom: zoom)
            let scale = pow(2, zoom)
            let frames = placements.map { $0.frame.offsetBy(dx: $0.marker.point.x * scale, dy: -$0.marker.point.y * scale) }
            for (i, a) in frames.enumerated() {
                for b in frames[(i + 1)...] {
                    #expect(!a.intersects(b), "overlap at zoom \(zoom)")
                }
            }
        }
    }
}
