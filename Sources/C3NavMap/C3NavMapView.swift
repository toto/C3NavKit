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

        // Draw every loaded tile that's on screen: the fallback level first, then this
        // level, each coarsest first so that tiles from other zooms fill the gaps.
        func drawOrder(_ tile: TileCoordinate) -> (Int, Int) {
            (tile.level == levelID ? 1 : 0, tile.z)
        }
        let drawableTiles = tiles.images
            .filter { tile, _ in
                (tile.level == levelID || tile.level == fallbackLevelID)
                    && visibleRect.map { scheme.rect(for: tile).intersects($0) } == true
            }
            .sorted { drawOrder($0.key) < drawOrder($1.key) }

        return Canvas { context, size in
            for (tile, image) in drawableTiles {
                let rect = viewport.screenRect(for: scheme.rect(for: tile), in: size)
                // Tiles overlap their neighbours by a pixel; draw that overlap too to avoid seams.
                let overscan = Double(image.cgImage.width) / scheme.tileSize
                let drawRect = CGRect(origin: rect.origin, size: CGSize(width: rect.width * overscan, height: rect.height * overscan))
                context.draw(Image(decorative: image.cgImage, scale: 1), in: drawRect)
            }
        }
        .contentShape(Rectangle())
        .gesture(panAndZoomGesture)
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

    // TODO: Scroll-wheel/trackpad panning on macOS, double-tap to zoom, momentum.
    private var panAndZoomGesture: some Gesture {
        SimultaneousGesture(DragGesture(minimumDistance: 1), MagnifyGesture())
            .onChanged { value in
                let start = gestureStart ?? model.viewport
                gestureStart = start
                var viewport = start

                if let magnify = value.second {
                    // Zoom around the pinch location: keep the map point under it in place.
                    let anchor = start.mapPoint(for: magnify.startLocation, in: model.viewSize)
                    viewport.zoom = start.zoom + log2(magnify.magnification)
                    let offset = CGPoint(
                        x: magnify.startLocation.x - model.viewSize.width / 2,
                        y: magnify.startLocation.y - model.viewSize.height / 2
                    )
                    viewport.center = MapPoint(
                        x: anchor.x - offset.x / viewport.pointsPerMeter,
                        y: anchor.y + offset.y / viewport.pointsPerMeter
                    )
                } else if let drag = value.first {
                    viewport.center.x -= drag.translation.width / viewport.pointsPerMeter
                    viewport.center.y += drag.translation.height / viewport.pointsPerMeter
                }

                model.setViewport(viewport)
            }
            .onEnded { _ in
                gestureStart = nil
            }
    }
}

extension Color {
    /// The grey c3nav draws outside of buildings.
    static let c3navBackground = Color(red: 0.87, green: 0.87, blue: 0.87)
}

#Preview {
    C3NavMapView(model: C3NavMapModel(instance: URL(string: "https://39c3.c3nav.de")!))
}
