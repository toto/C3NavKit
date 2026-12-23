import Testing
@testable import C3NavCore

struct GridTests {
    let grid = MapSettings.Grid(rows: [0, 10, 20, 30], cols: [100, 150, 200], invertX: false, invertY: false)

    @Test func lettersRunFromTheLeftAndNumbersFromTheBottom() {
        #expect(grid.columnBands.map(\.label) == ["A", "B"])
        #expect(grid.rowBands.map(\.label) == ["1", "2", "3"])
        #expect(grid.cells.map(\.name) == ["A1", "A2", "A3", "B1", "B2", "B3"])
        #expect(grid.cell(named: "b3")?.bounds == MapRect(minX: 150, minY: 20, maxX: 200, maxY: 30))
        #expect(grid.bounds == MapRect(minX: 100, minY: 0, maxX: 200, maxY: 30))
    }

    @Test func invertedGridsCountFromTheOtherSide() {
        let grid = MapSettings.Grid(rows: [30, 20, 10, 0], cols: [200, 150, 100], invertX: true, invertY: true)
        #expect(grid.columnLines == [100, 150, 200])
        #expect(grid.cell(named: "A1")?.bounds == MapRect(minX: 150, minY: 20, maxX: 200, maxY: 30))
        #expect(grid.cell(named: "B3")?.bounds == MapRect(minX: 100, minY: 0, maxX: 150, maxY: 10))
    }

    @Test func swappedGridsNumberColumnsAndLetterRows() {
        let grid = MapSettings.Grid(rows: [0, 10, 20, 30], cols: [100, 150, 200], invertY: true, swapAxes: true)
        #expect(grid.columnBands.map(\.label) == ["1", "2"])
        #expect(grid.rowBands.map(\.label) == ["A", "B", "C"])
        #expect(grid.cell(named: "2a")?.bounds == MapRect(minX: 150, minY: 20, maxX: 200, maxY: 30))
        #expect(grid.cell(at: MapPoint(x: 160, y: 5))?.name == "2C")
        #expect(grid.cell(named: "A2") == nil)
    }

    @Test func findsTheSquareAtAPoint() {
        #expect(grid.cell(at: MapPoint(x: 160, y: 15))?.name == "B2")
        #expect(grid.cell(at: MapPoint(x: 50, y: 15)) == nil)
        #expect(grid.cell(named: "C1") == nil)
    }

    @Test func gridsWithoutSquaresHaveNoBounds() {
        let grid = MapSettings.Grid(rows: [0], cols: [], invertX: false, invertY: false)
        #expect(grid.bounds == nil)
        #expect(grid.cells.isEmpty)
    }

    @Test func scaleBarsShowRoundDistances() {
        // 120 pt are 120 m, 30 m and 0.94 m.
        #expect(MapScale(pointsPerMeter: 1).meters == 100)
        #expect(MapScale(pointsPerMeter: 4).meters == 20)
        #expect(MapScale(pointsPerMeter: 128).meters == 0.5)
        #expect(MapScale(pointsPerMeter: 4).width == 80)
    }
}
