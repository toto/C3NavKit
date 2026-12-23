import Foundation
import Testing
@testable import C3NavCore

/// Decodes responses captured from https://39c3.c3nav.de (trimmed).
struct DecodingTests {
    private func decode<T: Decodable>(_ type: T.Type, from json: String) throws -> T {
        try C3NavClient.makeDecoder().decode(T.self, from: Data(json.utf8))
    }

    @Test func bounds() throws {
        struct Response: Decodable { let bounds: MapRect }
        let response = try decode(Response.self, from: #"{"bounds": [[-25.52, -14.87], [1133.87, 1133.87]]}"#)
        #expect(response.bounds == MapRect(minX: -25.52, minY: -14.87, maxX: 1133.87, maxY: 1133.87))
    }

    @Test func settings() throws {
        let settings = try decode(MapSettings.self, from: """
            {
              "initial_bounds": [[30.0, 85.0], [330.0, 260.0]],
              "initial_level": 1,
              "grid": {"rows": [81.3, 96.3], "cols": [35.0, 50.0, 65.0], "invert_x": false, "invert_y": false},
              "tile_server": "https://tiles.39c3.c3nav.de/"
            }
            """)
        #expect(settings.initialBounds == MapRect(minX: 30, minY: 85, maxX: 330, maxY: 260))
        #expect(settings.initialLevel == 1)
        #expect(settings.grid?.cols.count == 3)
        // Older instances don't send `swap_axes`.
        #expect(settings.grid?.swapAxes == false)
        #expect(settings.tileServer == URL(string: "https://tiles.39c3.c3nav.de/"))
    }

    @Test func gridWithSwappedAxes() throws {
        let grid = try decode(MapSettings.Grid.self, from: #"{"rows": [0, 10], "cols": [0, 10], "invert_x": false, "invert_y": true, "swap_axes": true}"#)
        #expect(grid.swapAxes)
        #expect(grid.invertY)
        #expect(!grid.invertX)
    }

    @Test func settingsWithoutOptionalFields() throws {
        let settings = try decode(MapSettings.self, from: #"{"initial_bounds": null, "initial_level": null, "grid": null, "tile_server": null}"#)
        #expect(settings.initialBounds == nil)
        #expect(settings.tileServer == nil)
    }

    @Test func levels() throws {
        let levels = try decode([Level].self, from: """
            [
              {"id": 1, "slug": "level-0", "title": "Level 0", "short_label": "0", "level_index": "0",
               "on_top_of": null, "base_altitude": 13.2, "default_height": 3.0, "icon": null},
              {"id": 79, "slug": "level-0-1", "title": "Level 0 → 1", "short_label": "0-1", "level_index": "0-1",
               "on_top_of": 1, "base_altitude": 14.2, "default_height": 3.0, "icon": null}
            ]
            """)
        #expect(levels.map(\.id) == [1, 79])
        #expect(levels[0].shortLabel == "0")
        #expect(!levels[0].isIntermediate)
        #expect(levels[1].isIntermediate)
    }

    @Test func manifestLevelSelection() {
        let levels = [
            Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 13.2),
            Level(id: 2, slug: "level-1", title: "Level 1", shortLabel: "1", levelIndex: "1", baseAltitude: 18.6),
            Level(id: 62, slug: "level--1", title: "Level -1", shortLabel: "-1", levelIndex: "-1", baseAltitude: 10),
            Level(id: 79, slug: "level-0-1", title: "Level 0 → 1", shortLabel: "0-1", levelIndex: "0-1", onTopOf: 1, baseAltitude: 14.2),
        ]
        let settings = MapSettings(initialBounds: nil, initialLevel: 2, grid: nil, tileServer: nil)
        let manifest = MapManifest(
            bounds: MapRect(minX: 0, minY: 0, maxX: 100, maxY: 100),
            settings: settings,
            levels: levels,
            tileServer: URL(string: "https://example.com/map/")!
        )
        #expect(manifest.selectableLevels.map(\.id) == [2, 1, 62])
        #expect(manifest.initialLevel?.id == 2)
        #expect(manifest.initialBounds == manifest.bounds)
    }
}
