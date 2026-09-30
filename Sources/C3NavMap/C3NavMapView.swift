import C3NavKit
import SwiftUI

/// An interactive c3nav indoor map.
///
/// ```swift
/// @State private var model = C3NavMapModel(instance: URL(string: "https://39c3.c3nav.de")!)
///
/// var body: some View {
///     C3NavMapView(model: model)
/// }
/// ```
public struct C3NavMapView: View {
    @Bindable private var model: C3NavMapModel
    @State private var gestureStart: MapViewport?
    /// The last level whose visible tiles were all loaded.
    @State private var lastCompleteLevelID: Int?
    @Environment(\.displayScale) private var displayScale

    public init(model: C3NavMapModel) {
        self.model = model
    }

    public var body: some View {
        ZStack {
            Color.c3navBackground

            switch model.phase {
            case .idle, .loading:
                ProgressView()
            case .failed(let error):
                ContentUnavailableView {
                    Label("Map Unavailable", systemImage: "map")
                } description: {
                    Text(error.localizedDescription)
                } actions: {
                    Button("Try Again") {
                        Task { await model.load() }
                    }
                }
            case .loaded(let manifest):
                if let tiles = model.tiles, let levelID = model.selectedLevelID {
                    tileLayer(manifest: manifest, tiles: tiles, levelID: levelID)
                }
            }
        }
        .clipped()
        .overlay(alignment: .topTrailing) {
            if let manifest = model.manifest {
                LevelPicker(levels: manifest.selectableLevels, selection: $model.selectedLevelID)
                    .padding()
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            model.updateViewSize(size)
        }
        .task {
            await model.load()
        }
    }

    // MARK: - Tiles

    private func tileLayer(manifest: MapManifest, tiles: TileStore, levelID: Int) -> some View {
        let viewport = model.viewport
        let scheme = model.tileScheme
        // Request tiles at the display's pixel density, so they stay sharp on Retina screens.
        let tileZoom = scheme.tileZoom(for: viewport.zoom + log2(displayScale))
        let visibleRect = viewport.visibleRect(in: model.viewSize).intersection(manifest.bounds)
        let neededTiles = visibleRect.map { scheme.tiles(covering: $0, zoom: tileZoom, level: levelID) } ?? []
        let isLevelComplete = neededTiles.allSatisfy { tiles.images[$0] != nil }

        // After switching levels, keep showing the previous one underneath until the new
        // one has loaded. Tiles are opaque, so the new level's tiles simply cover it.
        let fallbackLevelID = lastCompleteLevelID == levelID ? nil : lastCompleteLevelID

        // Draw the fallback level first, then this level, each coarsest first so that tiles
        // from other zooms fill the gaps.
        func drawOrder(_ tile: TileCoordinate) -> (Int, Int) {
            (tile.level == levelID ? 1 : 0, tile.z)
        }
        let drawableTiles = tiles.images
            .filter { tile, _ in tile.level == levelID || tile.level == fallbackLevelID }
            .sorted { drawOrder($0.key) < drawOrder($1.key) }
            .map { (tile: $0.key, image: $0.value) }

        return TileCanvas(viewport: viewport, tiles: drawableTiles, scheme: scheme)
            .contentShape(Rectangle())
            .gesture(panAndZoomGesture)
            .onTapGesture(count: 2) { location in
                withAnimation(.easeInOut(duration: 0.3)) {
                    model.zoom(by: 1, around: location)
                }
            }
            .scrollWheelNavigation(model: model)
        .task(id: neededTiles) {
            tiles.request(neededTiles)
        }
        .onChange(of: isLevelComplete ? levelID : nil, initial: true) { _, completeLevelID in
            if let completeLevelID {
                lastCompleteLevelID = completeLevelID
            }
        }
    }

    // MARK: - Gestures

    // TODO: Momentum after drags, two-finger tap to zoom out.
    private var panAndZoomGesture: some Gesture {
        SimultaneousGesture(DragGesture(minimumDistance: 1), MagnifyGesture())
            .onChanged { value in
                let start = gestureStart ?? model.viewport
                gestureStart = start

                if let magnify = value.second {
                    // Zoom around the pinch location. Clamp first, so it stays put at the limits.
                    let zoom = model.clampedZoom(start.zoom + log2(magnify.magnification))
                    model.setViewport(start.zoomed(to: zoom, keeping: magnify.startLocation, in: model.viewSize))
                } else if let drag = value.first {
                    model.setViewport(start.panned(by: drag.translation))
                }
            }
            .onEnded { _ in
                gestureStart = nil
            }
    }
}

/// Draws tiles for a viewport, which animates smoothly when changed `withAnimation`.
private struct TileCanvas: View, Animatable {
    var viewport: MapViewport
    let tiles: [(tile: TileCoordinate, image: TileImage)]
    let scheme: TileScheme

    // Interpolate the scale and center × scale linearly, rather than zoom and center: then a
    // map point that has the same screen position before and after (like the location of a
    // double tap) keeps it throughout the animation.
    nonisolated var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get {
            let scale = viewport.pointsPerMeter
            return AnimatablePair(scale, AnimatablePair(viewport.center.x * scale, viewport.center.y * scale))
        }
        set {
            let scale = newValue.first
            viewport = MapViewport(
                center: MapPoint(x: newValue.second.first / scale, y: newValue.second.second / scale),
                zoom: log2(scale)
            )
        }
    }

    var body: some View {
        Canvas { context, size in
            let visibleRect = viewport.visibleRect(in: size)
            for (tile, image) in tiles {
                let tileRect = scheme.rect(for: tile)
                guard tileRect.intersects(visibleRect) else { continue }
                let rect = viewport.screenRect(for: tileRect, in: size)
                // Tiles overlap their neighbours by a pixel; draw that overlap too to avoid seams.
                let overscan = Double(image.cgImage.width) / scheme.tileSize
                let drawRect = CGRect(origin: rect.origin, size: CGSize(width: rect.width * overscan, height: rect.height * overscan))
                context.draw(Image(decorative: image.cgImage, scale: 1), in: drawRect)
            }
        }
    }
}

extension Color {
    /// The grey c3nav tiles use outside of buildings (#dcdcdc).
    static let c3navBackground = Color(.sRGB, red: 220 / 255, green: 220 / 255, blue: 220 / 255)
}

#Preview {
    C3NavMapView(model: C3NavMapModel(instance: URL(string: "https://39c3.c3nav.de")!))
}
