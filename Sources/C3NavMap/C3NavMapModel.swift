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
    public var viewport = MapViewport(center: .zero, zoom: 0)
    public var zoomRange: ClosedRange<Double> = -4...6

    /// Loaded tile images. Created once the manifest (and with it the tile server) is known.
    private(set) var tiles: TileStore?

    /// Size of the view displaying this model; see ``updateViewSize(_:)``.
    private(set) var viewSize: CGSize = .zero

    @ObservationIgnored private var needsInitialFit = true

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
            let manifest = try await client.manifest()
            tiles = TileStore(template: tileTemplate, tileServer: manifest.tileServer, session: client.session)
            if selectedLevelID == nil {
                selectedLevelID = manifest.initialLevel?.id
            }
            phase = .loaded(manifest)
            fitInitialBoundsIfNeeded()
        } catch {
            phase = .failed(error)
        }
    }

    // MARK: - Camera

    /// Zooms in (positive `delta`) or out around the center of the view.
    public func zoom(by delta: Double) {
        var viewport = viewport
        viewport.zoom += delta
        setViewport(viewport)
    }

    /// Moves and zooms the map so that `rect` is fully visible.
    public func show(_ rect: MapRect, padding: Double = 20) {
        guard viewSize != .zero else { return }
        setViewport(.fitting(rect, in: viewSize, padding: padding))
    }

    /// Sets the viewport, keeping zoom within ``zoomRange`` and the center within the map.
    func setViewport(_ newValue: MapViewport) {
        var newValue = newValue
        newValue.zoom = min(max(newValue.zoom, zoomRange.lowerBound), zoomRange.upperBound)
        if let bounds = manifest?.bounds {
            newValue.center.x = min(max(newValue.center.x, bounds.minX), bounds.maxX)
            newValue.center.y = min(max(newValue.center.y, bounds.minY), bounds.maxY)
        }
        viewport = newValue
    }

    /// Called by ``C3NavMapView`` whenever its size changes.
    func updateViewSize(_ size: CGSize) {
        viewSize = size
        fitInitialBoundsIfNeeded()
    }

    private func fitInitialBoundsIfNeeded() {
        guard needsInitialFit, viewSize != .zero, let manifest else { return }
        needsInitialFit = false
        show(manifest.initialBounds)
    }
}
