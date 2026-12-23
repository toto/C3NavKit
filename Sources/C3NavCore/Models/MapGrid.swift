import Foundation

extension MapSettings.Grid {
    /// A column or row of the grid: its label ("B" or "8") and the span it covers, in
    /// meters along its axis.
    public struct Band: Hashable, Sendable, Identifiable {
        public let label: String
        public let range: ClosedRange<Double>

        public var id: String { label }
    }

    /// A grid square, like "B8".
    public struct Cell: Hashable, Sendable, Identifiable {
        public let column: Band
        public let row: Band

        public init(column: Band, row: Band) {
            self.column = column
            self.row = row
        }

        public var name: String { column.label + row.label }
        public var id: String { name }

        public var bounds: MapRect {
            MapRect(minX: column.range.lowerBound, minY: row.range.lowerBound, maxX: column.range.upperBound, maxY: row.range.upperBound)
        }
    }

    /// Where the vertical grid lines are, in ascending order.
    public var columnLines: [Double] { cols.sorted() }

    /// Where the horizontal grid lines are, in ascending order.
    public var rowLines: [Double] { rows.sorted() }

    /// The area the grid covers, or `nil` if it has no squares.
    public var bounds: MapRect? {
        let columnLines = columnLines, rowLines = rowLines
        guard columnLines.count > 1, rowLines.count > 1 else { return nil }
        return MapRect(minX: columnLines[0], minY: rowLines[0], maxX: columnLines[columnLines.count - 1], maxY: rowLines[rowLines.count - 1])
    }

    /// The columns, "A" first, or "1" first if `swapAxes` is set. Like on the c3nav
    /// website, they run from the left, or from the right if `invertX` is set.
    public var columnBands: [Band] {
        let spans = Self.spans(between: columnLines)
        return (invertX ? spans.reversed() : spans).enumerated().map { index, range in
            Band(label: swapAxes ? String(index + 1) : Self.letters(for: index), range: range)
        }
    }

    /// The rows, "1" first, or "A" first if `swapAxes` is set. They run from the bottom,
    /// or from the top if `invertY` is set.
    public var rowBands: [Band] {
        let spans = Self.spans(between: rowLines)
        return (invertY ? spans.reversed() : spans).enumerated().map { index, range in
            Band(label: swapAxes ? Self.letters(for: index) : String(index + 1), range: range)
        }
    }

    /// All squares, column by column: "A1", "A2", …, "B1", …
    public var cells: [Cell] {
        let rowBands = rowBands
        return columnBands.flatMap { column in rowBands.map { Cell(column: column, row: $0) } }
    }

    /// The square containing `point`, or `nil` outside of the grid.
    public func cell(at point: MapPoint) -> Cell? {
        guard let column = columnBands.first(where: { $0.range.contains(point.x) }),
              let row = rowBands.first(where: { $0.range.contains(point.y) })
        else { return nil }
        return Cell(column: column, row: row)
    }

    /// The square with a name like "B8" ("8B" with `swapAxes`), as location details give it. Case-insensitive.
    public func cell(named name: String) -> Cell? {
        let name = name.trimmingCharacters(in: .whitespaces).uppercased()
        return cells.first { $0.name == name }
    }

    private static func spans(between lines: [Double]) -> [ClosedRange<Double>] {
        zip(lines, lines.dropFirst()).map { $0...$1 }
    }

    /// "A"…"Z", then "AA", "AB", … like spreadsheet columns.
    private static func letters(for index: Int) -> String {
        var index = index
        var letters = ""
        repeat {
            letters = String(UnicodeScalar(UInt8(65 + index % 26))) + letters
            index = index / 26 - 1
        } while index >= 0
        return letters
    }
}
