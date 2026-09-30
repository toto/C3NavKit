import C3NavKit
import CoreGraphics
import Foundation
import Observation

/// State of a ``C3NavMapView``: which instance, level and area it shows.
///
/// Create one per map and keep it alive, e.g. in `@State`.
@MainActor
@Observable
public final class C3NavMapModel {
    public enum Phase {
        case idle
        case loading
        case loaded(MapManifest)
        case failed(any Error)
    }

    public let client: C3NavClient
    public let tileTemplate: TileURLTemplate
    public let tileScheme: TileScheme

    public private(set) var phase: Phase = .idle
    public var selectedLevelID: Int?
    /// The visible area. Change it with ``setViewport(_:)``, ``zoom(by:)`` or ``show(_:padding:)``.
    public private(set) var viewport = MapViewport(center: .zero, zoom: 0)
    /// Hard limits for the zoom. Zooming out is further limited by ``minimumZoom``.
    public var zoomRange: ClosedRange<Double> = -4...6
    /// How small the venue may get when zooming out, relative to the view: at `0.5` it
    /// still spans at least half of the view's width or height.
    public var minimumContentScale: Double = 0.5

    /// Loaded tile images. Created once the manifest (and with it the tile server) is known.
    private(set) var tiles: TileStore?

    /// Size of the view displaying this model; see ``updateViewSize(_:)``.
    private(set) var viewSize: CGSize = .zero

    /// While `true`, the map keeps the initial bounds framed when the view resizes.
    /// Cleared as soon as anyone moves the map.
    @ObservationIgnored private var followsInitialBounds = true

    public init(client: C3NavClient, tileTemplate: TileURLTemplate = .png, tileScheme: TileScheme = .c3nav) {
        self.client = client
        self.tileTemplate = tileTemplate
        self.tileScheme = tileScheme
    }

    /// Convenience for guest access to an instance, e.g. `https://39c3.c3nav.de`.
    public convenience init(instance: URL) {
        self.init(client: C3NavClient(baseURL: instance))
    }

    public var manifest: MapManifest? {
        if case .loaded(let manifest) = phase { manifest } else { nil }
    }

    public var selectedLevel: Level? {
        manifest?.levels.first { $0.id == selectedLevelID }
    }

    // MARK: - Loading

    /// Fetches the map manifest. Does nothing if it's already loaded or loading.
    public func load() async {
        switch phase {
        case .loading, .loaded: return
        case .idle, .failed: break
        }

        phase = .loading
        do {
            apply(try await client.manifest())
        } catch {
            phase = .failed(error)
        }
    }

    /// Starts showing a loaded manifest.
    func apply(_ manifest: MapManifest) {
        tiles = TileStore(template: tileTemplate, tileServer: manifest.tileServer, session: client.session)
        if selectedLevelID == nil {
            selectedLevelID = manifest.initialLevel?.id
        }
        phase = .loaded(manifest)
        if followsInitialBounds {
            fitInitialBounds()
        }
    }

    // MARK: - Camera

    /// The smallest zoom allowed at the current view size; see ``minimumContentScale``.
    ///
    /// This is based on the manifest's initial bounds rather than its bounds: instances
    /// frame the venue with the former, while the latter often include lots of empty
    /// space (on 39C3, a 1.1 km square around a 400 m venue).
    public var minimumZoom: Double {
        var minimum = zoomRange.lowerBound
        if let manifest, viewSize.width > 0, viewSize.height > 0 {
            let fittingZoom = MapViewport.fitting(manifest.initialBounds, in: viewSize, padding: 0).zoom
            minimum = max(minimum, fittingZoom + log2(minimumContentScale))
        }
        return min(minimum, zoomRange.upperBound)
    }

    /// Zooms in (positive `delta`) or out around the center of the view.
    public func zoom(by delta: Double) {
        var viewport = viewport
        viewport.zoom += delta
        setViewport(viewport)
    }

    /// Zooms in (positive `delta`) or out, keeping the map point under `anchor` (a point
    /// in the view) in place.
    public func zoom(by delta: Double, around anchor: CGPoint) {
        setViewport(viewport.zoomed(to: clampedZoom(viewport.zoom + delta), keeping: anchor, in: viewSize))
    }

    /// Moves the map as if its content were dragged by `translation` points.
    public func pan(by translation: CGSize) {
        setViewport(viewport.panned(by: translation))
    }

    /// Moves and zooms the map so that `rect` is fully visible.
    public func show(_ rect: MapRect, padding: Double = 20) {
        guard viewSize != .zero else { return }
        setViewport(.fitting(rect, in: viewSize, padding: padding))
    }

    /// Moves the map, keeping the zoom between ``minimumZoom`` and the upper end of
    /// ``zoomRange``, and the center within the map.
    public func setViewport(_ newValue: MapViewport) {
        followsInitialBounds = false
        viewport = constrained(newValue)
    }

    /// Limits `zoom` to what the current view size allows.
    func clampedZoom(_ zoom: Double) -> Double {
        min(max(zoom, minimumZoom), zoomRange.upperBound)
    }

    /// Called by ``C3NavMapView`` whenever its size changes.
    func updateViewSize(_ size: CGSize) {
        guard size != viewSize else { return }
        viewSize = size
        if followsInitialBounds {
            fitInitialBounds()
        } else {
            // Keep the center and scale, but respect the new minimum zoom.
            viewport = constrained(viewport)
        }
    }

    private func fitInitialBounds() {
        guard viewSize != .zero, let manifest else { return }
        viewport = constrained(.fitting(manifest.initialBounds, in: viewSize))
    }

    private func constrained(_ viewport: MapViewport) -> MapViewport {
        var viewport = viewport
        viewport.zoom = clampedZoom(viewport.zoom)
        if let bounds = manifest?.bounds {
            viewport.center.x = min(max(viewport.center.x, bounds.minX), bounds.maxX)
            viewport.center.y = min(max(viewport.center.y, bounds.minY), bounds.maxY)
        }
        return viewport
    }
}
