import C3NavCore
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
                    Label {
                        Text("Map Unavailable", bundle: .module)
                    } icon: {
                        Image(systemName: "map")
                    }
                } description: {
                    Text(error.localizedDescription)
                } actions: {
                    Button {
                        Task { await model.load() }
                    } label: {
                        Text("Try Again", bundle: .module)
                    }
                }
            case .loaded(let manifest):
                if let tiles = model.tiles, let levelID = model.selectedLevelID {
                    mapLayers(manifest: manifest, tiles: tiles, levelID: levelID)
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

    // MARK: - Tiles and markers

    private func mapLayers(manifest: MapManifest, tiles: TileStore, levelID: Int) -> some View {
        // While the model animates the camera, redraw every frame at the viewport of the
        // moment. Gestures go on the container, so dragging works when it starts on a
        // marker too.
        TimelineView(.animation(paused: !model.isAnimating)) { context in
            mapContent(viewport: model.presentedViewport(at: context.date), manifest: manifest, tiles: tiles, levelID: levelID)
        }
        .contentShape(Rectangle())
        .gesture(panAndZoomGesture)
        // Any touch stops the map gliding, like in a scroll view.
        .onTouchDown {
            model.stopAnimation()
        }
        .onTapGesture(count: 2) { location in
            model.zoom(by: 1, around: location, animated: true)
        }
        .onTapGesture {
            model.selectedLocationID = nil
        }
        .scrollWheelNavigation(model: model)
    }

    private func mapContent(viewport: MapViewport, manifest: MapManifest, tiles: TileStore, levelID: Int) -> some View {
        let scheme = model.tileScheme
        // Request tiles at the display's pixel density, so they stay sharp on Retina screens.
        func neededTiles(for viewport: MapViewport) -> [TileCoordinate] {
            let tileZoom = scheme.tileZoom(for: viewport.zoom + log2(displayScale))
            let visibleRect = viewport.visibleRect(in: model.viewSize).intersection(manifest.bounds)
            return visibleRect.map { scheme.tiles(covering: $0, zoom: tileZoom, level: levelID) } ?? []
        }
        let visibleTiles = neededTiles(for: viewport)
        let isLevelComplete = visibleTiles.allSatisfy { tiles.images[$0] != nil }
        // While animating, also load the destination's tiles right away.
        let destinationTiles = model.isAnimating ? neededTiles(for: model.viewport).filter { !visibleTiles.contains($0) } : []
        let requestedTiles = visibleTiles + destinationTiles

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

        return ZStack {
            TileCanvas(viewport: viewport, tiles: drawableTiles, scheme: scheme)
            if model.showsMarkers {
                MarkerLayer(viewport: viewport, model: model, levelID: levelID, size: model.viewSize)
            }
        }
        .task(id: requestedTiles) {
            tiles.request(requestedTiles)
        }
        .onChange(of: isLevelComplete ? levelID : nil, initial: true) { _, completeLevelID in
            if let completeLevelID {
                lastCompleteLevelID = completeLevelID
            }
        }
    }

    // MARK: - Gestures

    // TODO: Two-finger tap to zoom out, momentum after pinches.
    private var panAndZoomGesture: some Gesture {
        SimultaneousGesture(DragGesture(minimumDistance: 1), MagnifyGesture())
            .onChanged { value in
                let start: MapViewport
                if let gestureStart {
                    start = gestureStart
                } else {
                    model.stopAnimation()
                    start = model.viewport
                    gestureStart = start
                }

                if let magnify = value.second {
                    // Zoom around the pinch location. Clamp first, so it stays put at the limits.
                    let zoom = model.clampedZoom(start.zoom + log2(magnify.magnification))
                    model.setViewport(start.zoomed(to: zoom, keeping: magnify.startLocation, in: model.viewSize))
                } else if let drag = value.first {
                    model.drag(to: start.panned(by: drag.translation))
                }
            }
            .onEnded { value in
                gestureStart = nil
                // Glide on after plain drags only; after a pinch, the fingers' speed isn't a pan.
                let velocity = value.second == nil ? value.first?.velocity ?? .zero : .zero
                model.endDrag(velocity: velocity)
            }
    }
}

/// Draws tiles for a viewport. Also animates smoothly when an app changes the viewport
/// `withAnimation`, though the model's own animations can be interrupted more cleanly.
private struct TileCanvas: View, Animatable {
    var viewport: MapViewport
    let tiles: [(tile: TileCoordinate, image: TileImage)]
    let scheme: TileScheme

    nonisolated var animatableData: MapViewport.AnimatableData {
        get { viewport.animatableData }
        set { viewport.animatableData = newValue }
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
