#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import C3NavCore
@testable import C3NavKit

/// The scale bar moves with what covers the map, but never resizes the map: the map's size and
/// safe area move the scale bar in turn, so that would go on forever.
@MainActor
struct ScaleBarLayoutTests {
    let manifest = MapManifest(
        bounds: MapRect(minX: 0, minY: 0, maxX: 1200, maxY: 1200),
        settings: MapSettings(initialBounds: MapRect(minX: 0, minY: 0, maxX: 300, maxY: 150), initialLevel: 1, grid: nil, tileServer: nil),
        levels: [Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 0)],
        tileServer: URL(string: "https://tiles.example.com/")!
    )

    /// What is left of the map above a keyboard, with a sheet or the keyboard covering all of it or most.
    @Test(arguments: [0, 280, 300, 600] as [CGFloat])
    func showingTheScaleKeepsTheMapsSize(coveredBottom: CGFloat) {
        let size = CGSize(width: 340, height: 300)
        let model = C3NavMapModel(instance: URL(string: "https://example.com")!, storage: .disabled)
        model.apply(manifest)
        model.showsScale = true
        model.setContentInsets(EdgeInsets(top: 0, leading: 0, bottom: coveredBottom, trailing: 0), animated: false)

        let view = NSHostingView(rootView: C3NavMapView(model: model).frame(width: size.width, height: size.height))
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()

        #expect(model.viewSize == size)
    }
}
#endif
