import Testing
@testable import C3NavCore

struct GridSquareTests {
    // Columns A–C are 10 m wide from x = 0, rows 1–2 are 10 m high from y = 0.
    let grid = MapSettings.Grid(rows: [0, 10, 20], cols: [0, 10, 20, 30])

    @Test func namesTheSquareOfAPoint() {
        #expect(grid.square(at: MapPoint(x: 5, y: 5)) == "A1")
        #expect(grid.square(at: MapPoint(x: 25, y: 15)) == "C2")
    }

    @Test func hasNoSquareOutsideTheGrid() {
        #expect(grid.square(at: MapPoint(x: -1, y: 5)) == nil)
        #expect(grid.square(at: MapPoint(x: 5, y: 20)) == nil)
    }

    @Test func invertedAxesCountFromTheOtherEnd() {
        let inverted = MapSettings.Grid(rows: [0, 10, 20], cols: [0, 10, 20, 30], invertX: true, invertY: true)
        #expect(inverted.square(at: MapPoint(x: 5, y: 5)) == "C2")
        #expect(inverted.squares(covering: MapRect(minX: 5, minY: 5, maxX: 25, maxY: 15)) == "A1-C2")
    }

    @Test func swappedAxesPutTheNumberFirst() {
        let swapped = MapSettings.Grid(rows: [0, 10, 20], cols: [0, 10, 20, 30], swapAxes: true)
        #expect(swapped.square(at: MapPoint(x: 25, y: 15)) == "3B")
        #expect(swapped.squares(covering: MapRect(minX: 5, minY: 5, maxX: 25, maxY: 15)) == "1A-3B")
        let bounds = MapRect(minX: 9, minY: 5, maxX: 15, maxY: 15)
        let area = Location(id: 1, kind: .area, slug: "a", title: "A", subtitle: "Assembly, 2A-2B, Hall Y, Level 2", bounds: bounds)
        #expect(swapped.squares(of: area) == "2A-2B")
        // Only columns are limited by the alphabet without swapped axes, only rows with them.
        let wide = MapSettings.Grid(rows: [0, 10], cols: (0...30).map { Double($0) * 10 }, swapAxes: true)
        #expect(wide.square(at: MapPoint(x: 295, y: 5)) == "30A")
    }

    @Test func namesTheSquaresOfARectangle() {
        #expect(grid.squares(covering: MapRect(minX: 5, minY: 5, maxX: 25, maxY: 15)) == "A1-C2")
        #expect(grid.squares(covering: MapRect(minX: 11, minY: 1, maxX: 19, maxY: 9)) == "B1")
        #expect(grid.squares(covering: MapRect(minX: 5, minY: 5, maxX: 35, maxY: 15)) == nil)
    }

    @Test func namesTheSquaresOfALocation() {
        let point = LevelPoint(levelID: 1, point: MapPoint(x: 15, y: 15))
        let area = Location(id: 1, kind: .area, slug: "a", title: "A", point: point, bounds: MapRect(minX: 5, minY: 5, maxX: 15, maxY: 15))
        let poi = Location(id: 2, kind: .poi, slug: "p", title: "P", point: point)
        #expect(grid.squares(of: area) == "A1-B2")
        #expect(grid.squares(of: poi) == "B2")
        #expect(grid.squares(of: Location(id: 3, kind: .level, slug: "l", title: "L")) == nil)
    }

    @Test func prefersTheSquaresNamedInTheSubtitle() {
        // Bounds are rounded outwards by the API, so they may reach into a square c3nav doesn't count.
        let bounds = MapRect(minX: 9, minY: 5, maxX: 15, maxY: 15)
        let area = Location(id: 1, kind: .area, slug: "a", title: "A", subtitle: "Assembly, B1-B2, Hall Y, Level 2", bounds: bounds)
        #expect(grid.squares(of: area) == "B1-B2")
        let poi = Location(id: 2, kind: .poi, slug: "p", title: "P", subtitle: "Gate, B8, Outside North, Level 0")
        #expect(grid.squares(of: poi) == "B8")
        // Room numbers and levels aren't squares.
        let room = Location(id: 3, kind: .space, slug: "s", title: "S", subtitle: "01.241, Space, Level 1", bounds: bounds)
        #expect(grid.squares(of: room) == "A1-B2")
    }
}

struct NearbyLocationsTests {
    private func location(_ id: Int, _ kind: Location.Kind = .poi, level: Int = 1, x: Double, canSearch: Bool = true, spaceID: Int? = nil) -> Location {
        Location(id: id, kind: kind, slug: "l\(id)", title: "L\(id)", point: LevelPoint(levelID: level, point: MapPoint(x: x, y: 0)), canSearch: canSearch, spaceID: spaceID)
    }

    @Test func listsTheClosestPlacesOnTheLevelNearestFirst() {
        let origin = location(1, x: 0, spaceID: 9)
        let catalog = LocationCatalog(locations: [
            location(2, x: 30),
            origin,
            location(3, x: -10),
            location(4, level: 2, x: 1),
            location(5, x: 2, canSearch: false),
            location(9, .space, x: 3),
            Location(id: 6, kind: .level, slug: "level", title: "Level"),
            location(7, .area, x: 20),
        ], groups: [])
        #expect(catalog.locations(near: origin).map(\.id) == [3, 7, 2])
        #expect(catalog.locations(near: origin, limit: 2).map(\.id) == [3, 7])
    }

    @Test func knowsNothingNearALocationWithoutAPoint() {
        let level = Location(id: 6, kind: .level, slug: "level", title: "Level")
        #expect(LocationCatalog(locations: [level, location(2, x: 0)], groups: []).locations(near: level).isEmpty)
    }
}
