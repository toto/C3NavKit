import CoreGraphics
import Foundation
import Testing
@testable import C3NavCore

struct MarkerLayoutTests {
    let engine = MarkerLayoutEngine()

    private func footprint(_ marker: MapMarker) -> MarkerFootprint {
        // Title length stands in for label width.
        let labelSize = CGSize(width: min(Double(marker.title.count) * 7, 120), height: marker.title.count > 17 ? 29 : 15)
        return marker.style == .pin
            ? MarkerFootprint(iconDiameter: 24, labelSize: labelSize)
            : MarkerFootprint(iconDiameter: 0, labelSize: labelSize)
    }

    /// Screen frame of a placement at `zoom`, up to a translation.
    private func screenFrame(_ placement: MarkerPlacement, zoom: Double) -> CGRect {
        let scale = pow(2, zoom)
        return placement.frame.offsetBy(dx: placement.marker.point.x * scale, dy: -placement.marker.point.y * scale)
    }

    private func overlappingPairs(_ placements: [MarkerPlacement], zoom: Double) -> [(Int, Int)] {
        var pairs: [(Int, Int)] = []
        for (i, a) in placements.enumerated() {
            for b in placements[(i + 1)...] where screenFrame(a, zoom: zoom).intersects(screenFrame(b, zoom: zoom)) {
                pairs.append((a.id, b.id))
            }
        }
        return pairs
    }

    @Test func pinPrefersLabelOnTheRight() throws {
        let marker = MapMarker(id: 1, levelID: 1, point: .zero, title: "Bar")
        let placement = try #require(engine.layout([marker], zoom: 0, footprint: footprint).first)
        #expect(placement.labelPosition == .right)
        #expect(placement.iconFrame == CGRect(x: -12, y: -12, width: 24, height: 24))
        #expect(placement.labelFrame == CGRect(x: 16, y: -7.5, width: 21, height: 15))
    }

    @Test func labelStyleIsCenteredOnItsPoint() throws {
        let marker = MapMarker(id: 1, levelID: 1, point: .zero, title: "Hall H", style: .label)
        let placement = try #require(engine.layout([marker], zoom: 0, footprint: footprint).first)
        #expect(placement.iconFrame == nil)
        #expect(placement.labelFrame == CGRect(x: -21, y: -7.5, width: 42, height: 15))
    }

    @Test func laterPinMovesItsLabelOrHides() {
        // Covers x -12…51 at zoom 0: icon ±12, label "First" right of it.
        let first = MapMarker(id: 1, levelID: 1, point: .zero, title: "First")

        let farRight = MapMarker(id: 2, levelID: 1, point: MapPoint(x: 100, y: 0), title: "Second")
        #expect(engine.layout([first, farRight], zoom: 0, footprint: footprint).map(\.labelPosition) == [.right, .right])

        // Its label on the right would cover the first icon, so it goes left.
        let closeLeft = MapMarker(id: 2, levelID: 1, point: MapPoint(x: -40, y: 0), title: "Second")
        #expect(engine.layout([first, closeLeft], zoom: 0, footprint: footprint).map(\.labelPosition) == [.right, .left])

        let onTop = MapMarker(id: 2, levelID: 1, point: MapPoint(x: 1, y: 1), title: "Second")
        #expect(engine.layout([first, onTop], zoom: 0, footprint: footprint).map(\.id) == [1])
    }

    @Test func markersBelowMinZoomAreHiddenUnlessSelected() {
        let marker = MapMarker(id: 1, levelID: 1, point: .zero, title: "Later", minZoom: 3)
        #expect(engine.layout([marker], zoom: 2, footprint: footprint).isEmpty)
        #expect(engine.layout([marker], zoom: 2, selectedID: 1, footprint: footprint).map(\.id) == [1])
    }

    @Test func markersAboveMaxZoomAreHiddenUnlessSelected() {
        let hall = MapMarker(id: 1, levelID: 1, point: .zero, title: "Hall", minZoom: 0, maxZoom: 3)
        #expect(engine.layout([hall], zoom: 3, footprint: footprint).map(\.id) == [1])
        #expect(engine.layout([hall], zoom: 3.1, footprint: footprint).isEmpty)
        #expect(engine.layout([hall], zoom: 3.1, selectedID: 1, footprint: footprint).map(\.id) == [1])
    }

    @Test func markersPastMaxZoomLeaveTheirRoomToOthers() {
        // The hall's name sits right on a room, which only shows once the hall's name is gone.
        let hall = MapMarker(id: 1, levelID: 1, point: .zero, title: "Hall", minZoom: -10, maxZoom: 2)
        let room = MapMarker(id: 2, levelID: 1, point: .zero, title: "Room", minZoom: 1)
        #expect(engine.layout([hall, room], zoom: 1.5, footprint: footprint).map(\.id) == [1])
        #expect(engine.layout([hall, room], zoom: 2.5, footprint: footprint).map(\.id) == [2])
    }

    @Test func selectedMarkerWinsOverEverything() {
        let important = MapMarker(id: 1, levelID: 1, point: .zero, title: "Important", groupPriority: 200, rank: 5)
        let selected = MapMarker(id: 2, levelID: 1, point: MapPoint(x: 1, y: 0), title: "Selected")
        let placements = engine.layout([important, selected], zoom: 0, selectedID: 2, footprint: footprint)
        #expect(placements.map(\.id) == [2])
        #expect(placements[0].labelPosition == .right)
    }

    @Test func favoritesComeBeforeOtherSignals() {
        // Shown from further out and more important, but not a favorite.
        let important = MapMarker(id: 1, levelID: 1, point: .zero, title: "Important", minZoom: 0, groupPriority: 200)
        let favorite = MapMarker(id: 2, levelID: 1, point: MapPoint(x: 1, y: 0), title: "Favorite", minZoom: 2, isFavorite: true)
        #expect(engine.layout([important, favorite], zoom: 3, footprint: footprint).map(\.id) == [2])
    }

    @Test func rankAndSelectionComeBeforeFavorites() {
        let favorite = MapMarker(id: 1, levelID: 1, point: .zero, title: "Favorite", isFavorite: true)
        let ranked = MapMarker(id: 2, levelID: 1, point: MapPoint(x: 1, y: 0), title: "Ranked", rank: 1)
        #expect(engine.layout([favorite, ranked], zoom: 3, footprint: footprint).map(\.id) == [2])

        let selected = MapMarker(id: 3, levelID: 1, point: MapPoint(x: 1, y: 0), title: "Selected")
        #expect(engine.layout([favorite, selected], zoom: 3, selectedID: 3, footprint: footprint).map(\.id) == [3])
    }

    // MARK: - Properties, checked on random markers

    private func randomMarkers(count: Int, seed: UInt64) -> [MapMarker] {
        var random = SplitMix64(seed: seed)
        return (0..<count).map { id in
            let titleLength = Int.random(in: 2...40, using: &random)
            return MapMarker(
                id: id,
                levelID: 1,
                point: MapPoint(x: Double.random(in: 0...400, using: &random), y: Double.random(in: 0...200, using: &random)),
                title: String(repeating: "x", count: titleLength),
                style: Double.random(in: 0...1, using: &random) < 0.1 ? .label : .pin,
                minZoom: [-10, 0, 1.2, 2.6, 3.2].randomElement(using: &random)!,
                maxZoom: [1.8, 3, 10].randomElement(using: &random)!,
                fontSize: [13, 16, 20, 24].randomElement(using: &random)!,
                groupPriority: [0, 140, 180, 200].randomElement(using: &random)!,
                rank: Double.random(in: 0...1, using: &random) < 0.05 ? 1 : 0,
                isFavorite: Double.random(in: 0...1, using: &random) < 0.1
            )
        }
    }

    @Test(arguments: [0.0, 1.5, 2.6, 3.3, 4.5])
    func noOverlapsAtLayoutZoomOrAbove(zoom: Double) {
        let markers = randomMarkers(count: 500, seed: 1)
        let placements = engine.layout(markers, zoom: zoom, footprint: footprint)
        #expect(placements.count > 10)
        for laterZoom in [zoom, zoom + 0.09, zoom + 1] {
            let overlaps = overlappingPairs(placements, zoom: laterZoom)
            #expect(overlaps.isEmpty, "overlaps at zoom \(laterZoom): \(overlaps.prefix(5))")
        }
    }

    /// Strict priority: whenever a marker isn't shown with its best option, every better
    /// option collides with a marker that precedes it.
    @Test(arguments: [0.5, 2.0, 3.5])
    func markersOnlyGiveWayToMarkersBeforeThem(zoom: Double) {
        let markers = randomMarkers(count: 300, seed: 2)
        let selectedID = 42
        let placements = engine.layout(markers, zoom: zoom, selectedID: selectedID, footprint: footprint)
        let placedByID = Dictionary(uniqueKeysWithValues: placements.map { ($0.id, $0) })

        for marker in markers where marker.isVisible(atZoom: zoom) || marker.id == selectedID {
            let options = engine.options(for: marker, footprint: footprint(marker))
            let chosenIndex = placedByID[marker.id].flatMap { chosen in options.firstIndex(of: chosen) } ?? options.count
            let blockers = placements.filter { $0.marker.precedes(marker, atZoom: zoom, selectedID: selectedID) }
            for option in options[..<chosenIndex] {
                let frame = screenFrame(option, zoom: zoom).insetBy(dx: -engine.spacing, dy: -engine.spacing)
                let isBlocked = blockers.contains { screenFrame($0, zoom: zoom).intersects(frame) }
                #expect(isBlocked, "marker \(marker.id) could have used \(String(describing: option.labelPosition))")
            }
        }
    }

    @Test func layoutDoesNotDependOnInputOrder() {
        let markers = randomMarkers(count: 300, seed: 3)
        var random = SplitMix64(seed: 4)
        let layout = engine.layout(markers, zoom: 2.6, footprint: footprint)
        let shuffledLayout = engine.layout(markers.shuffled(using: &random), zoom: 2.6, footprint: footprint)
        #expect(layout == shuffledLayout)
    }
}

/// A small seedable random number generator, so property tests are reproducible.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
