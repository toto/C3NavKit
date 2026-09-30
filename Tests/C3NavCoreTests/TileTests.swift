import CoreGraphics
import Foundation
import Testing
@testable import C3NavCore

struct TileSchemeTests {
    let scheme = TileScheme.c3nav

    @Test func tileRectAtZoomZero() {
        // Tile 0/-1 is the first tile above the x axis.
        #expect(scheme.rect(for: TileCoordinate(level: 1, z: 0, x: 0, y: -1)) == MapRect(minX: 0, minY: 0, maxX: 256, maxY: 256))
    }

    @Test func tileRectAtHigherZoom() {
        #expect(scheme.rect(for: TileCoordinate(level: 1, z: 2, x: 3, y: -5)) == MapRect(minX: 192, minY: 256, maxX: 256, maxY: 320))
    }

    @Test func tilesCoveringExactTile() {
        let tiles = scheme.tiles(covering: MapRect(minX: 0, minY: 0, maxX: 256, maxY: 256), zoom: 0, level: 1)
        #expect(tiles == [TileCoordinate(level: 1, z: 0, x: 0, y: -1)])
    }

    @Test func tilesCoveringStraddlingRect() {
        let tiles = scheme.tiles(covering: MapRect(minX: -10, minY: 250, maxX: 10, maxY: 260), zoom: 0, level: 1)
        #expect(Set(tiles) == [
            TileCoordinate(level: 1, z: 0, x: -1, y: -2),
            TileCoordinate(level: 1, z: 0, x: 0, y: -2),
            TileCoordinate(level: 1, z: 0, x: -1, y: -1),
            TileCoordinate(level: 1, z: 0, x: 0, y: -1),
        ])
    }

    @Test(arguments: [-2, 0, 3, 5])
    func coveringTilesContainRect(zoom: Int) {
        let rect = MapRect(minX: 30, minY: 85, maxX: 330, maxY: 260)
        let tiles = scheme.tiles(covering: rect, zoom: zoom, level: 1)
        #expect(!tiles.isEmpty)
        #expect(tiles.allSatisfy { scheme.rect(for: $0).intersects(rect) })
    }

    @Test(arguments: [(-10.0, -2), (0.4, 0), (2.6, 3), (9.0, 5)])
    func tileZoomIsRoundedAndClamped(zoom: Double, expected: Int) {
        #expect(scheme.tileZoom(for: zoom) == expected)
    }
}

struct TileURLTemplateTests {
    let tile = TileCoordinate(level: 1, z: 2, x: 3, y: -5)
    let server = URL(string: "https://tiles.39c3.c3nav.de/")!

    @Test func png() {
        #expect(TileURLTemplate.png.url(for: tile, tileServer: server).absoluteString == "https://tiles.39c3.c3nav.de/1/2/3/-5.png")
    }

    @Test func webp() {
        #expect(TileURLTemplate.webp(theme: 0).url(for: tile, tileServer: server).absoluteString == "https://tiles.39c3.c3nav.de/1/2/3/-5/0.webp")
    }
}

struct MapViewportTests {
    let size = CGSize(width: 400, height: 200)

    @Test func screenAndMapPointsRoundTrip() {
        let viewport = MapViewport(center: MapPoint(x: 100, y: 50), zoom: 1)
        let point = MapPoint(x: 120, y: 40)
        let screen = viewport.screenPoint(for: point, in: size)
        #expect(screen == CGPoint(x: 240, y: 120))
        #expect(viewport.mapPoint(for: screen, in: size) == point)
    }

    @Test func panningMovesCenterAgainstDrag() {
        let viewport = MapViewport(center: MapPoint(x: 100, y: 50), zoom: 1)
        // Dragging right and up by 20 × 10 pt reveals what's left and below, 10 × 5 m away.
        #expect(viewport.panned(by: CGSize(width: 20, height: -10)).center == MapPoint(x: 90, y: 45))
    }

    @Test func zoomingKeepsAnchorInPlace() {
        let viewport = MapViewport(center: MapPoint(x: 100, y: 50), zoom: 0)
        let anchor = CGPoint(x: 300, y: 100)
        let zoomed = viewport.zoomed(to: 1, keeping: anchor, in: size)
        #expect(zoomed == MapViewport(center: MapPoint(x: 150, y: 50), zoom: 1))
        #expect(zoomed.screenPoint(for: viewport.mapPoint(for: anchor, in: size), in: size) == anchor)
    }

    @Test func fittingShowsWholeRect() {
        let rect = MapRect(minX: 0, minY: 0, maxX: 800, maxY: 200)
        let viewport = MapViewport.fitting(rect, in: size, padding: 0)
        #expect(viewport.center == MapPoint(x: 400, y: 100))
        #expect(viewport.zoom == -1)
        #expect(viewport.visibleRect(in: size) == MapRect(minX: 0, minY: -100, maxX: 800, maxY: 300))
    }
}
