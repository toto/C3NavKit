import Foundation

/// Instance-wide display settings, from `/api/v2/map/settings/`.
public struct MapSettings: Hashable, Sendable, Decodable {
    /// The area the map should show when it first opens.
    public let initialBounds: MapRect?
    /// ID of the level the map should show when it first opens.
    public let initialLevel: Int?
    /// The optional coordinate grid (the "A1", "B2" squares on the web map).
    public let grid: Grid?
    /// Where tiles are served from. `nil` means the instance's own `/map/` path.
    public let tileServer: URL?

    public struct Grid: Hashable, Sendable, Decodable {
        public let rows: [Double]
        public let cols: [Double]
        public let invertX: Bool
        public let invertY: Bool

        public init(rows: [Double], cols: [Double], invertX: Bool = false, invertY: Bool = false) {
            self.rows = rows
            self.cols = cols
            self.invertX = invertX
            self.invertY = invertY
        }
    }
}

extension MapSettings.Grid {
    /// The name of the square a point is in, e.g. "H8": a letter for the column and a
    /// number for the row, like on the c3nav website. `nil` outside the grid.
    public func square(at point: MapPoint) -> String? {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        guard var column = Self.index(of: point.x, in: cols), var row = Self.index(of: point.y, in: rows) else { return nil }
        if invertX { column = cols.count - column }
        if invertY { row = rows.count - row }
        guard column <= letters.count else { return nil }
        return "\(letters[column - 1])\(row)"
    }

    /// The squares a rectangle covers, e.g. "H8-J9", or one square's name if it is
    /// within one. `nil` if it reaches beyond the grid.
    public func squares(covering rect: MapRect) -> String? {
        // The first square is the one whose name comes first, wherever it is on the map.
        let first = square(at: MapPoint(x: invertX ? rect.maxX : rect.minX, y: invertY ? rect.maxY : rect.minY))
        let last = square(at: MapPoint(x: invertX ? rect.minX : rect.maxX, y: invertY ? rect.minY : rect.maxY))
        guard let first, let last else { return nil }
        return first == last ? first : "\(first)-\(last)"
    }

    /// The squares a location is in, as c3nav names them in the location's subtitle
    /// ("Area, K7-M9, Hall X, Level 1"). Without them there, the square of its point, or
    /// those its bounds cover: the API rounds bounds outwards, so that can be a square
    /// more than c3nav says.
    public func squares(of location: Location) -> String? {
        let named = location.subtitle
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.wholeMatch(of: /[A-Z]\d+(-[A-Z]\d+)?/) != nil }
        if let named {
            return named
        }
        if let bounds = location.bounds, let squares = squares(covering: bounds) {
            return squares
        }
        return location.point.flatMap { square(at: $0.point) }
    }

    /// The 1-based index of the cell `value` is in, between the first and last of `lines`.
    private static func index(of value: Double, in lines: [Double]) -> Int? {
        let index = lines.count { $0 <= value }
        return index > 0 && index < lines.count ? index : nil
    }
}
