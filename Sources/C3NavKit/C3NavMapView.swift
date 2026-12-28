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
    @Environment(\.displayScale) private var displayScale
    @Environment(\.c3navMapAppearance) private var appearance
    @Environment(\.colorScheme) private var interfaceColorScheme
    @Environment(\.c3navShowsLevelPicker) private var showsLevelPicker
    @Environment(\.c3navLevelPickerEdge) private var preferredLevelPickerEdge
    /// Where folds run through the map, e.g. on a foldable phone.
    @State private var folds: [CGRect] = []
    /// Where the controls are: the map's safe area.
    @State private var safeAreaSize = CGSize.zero
    @State private var levelPickerWidth: CGFloat = 0

    public init(model: C3NavMapModel) {
        self.model = model
    }

    public var body: some View {
        // A new model (e.g. another instance) starts over: its own gesture state, and
        // the view's size and insets measured again for it.
        content
            .id(ObjectIdentifier(model))
    }

    @ViewBuilder private var content: some View {
        // Light or dark for the map and everything on it.
        let colorScheme = appearance.colorScheme(in: interfaceColorScheme)
        ZStack {
            Color.c3navBackground(colorScheme)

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
                    mapLayers(manifest: manifest, tiles: tiles, levelID: levelID, isDark: colorScheme == .dark)
                }
            }
        }
        // Measured here, inside of `ignoresSafeArea`: the size the map is drawn at,
        // including what's beneath bars and, on the Mac, an inspector.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            model.updateViewSize(size)
        }
        .clipped()
        // The map continues beneath bars and the like; the model keeps the venue and
        // selections out from under them.
        .ignoresSafeArea(.container)
        // Controls stay inside the safe area.
        .overlay(alignment: levelPickerEdge == .leading ? .topLeading : .topTrailing) {
            if showsLevelPicker, let manifest = model.manifest {
                LevelPicker(levels: manifest.selectableLevels, selection: $model.selectedLevelID, highlights: model.routeLevelHighlights) {
                    model.showVenue()
                }
                    .padding()
                    // The venue is framed next to the picker, not beneath it.
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        levelPickerWidth = width
                        updateControlInsets()
                    }
            }
        }
        .onGeometryChange(for: [CGRect].self) { proxy in
            Self.folds(in: proxy)
        } action: { folds in
            self.folds = folds
            updateControlInsets()
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            safeAreaSize = size
            updateControlInsets()
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets in
            model.updateSafeAreaInsets(insets)
        }
        .task {
            await model.load()
        }
        .environment(\.colorScheme, colorScheme)
    }

    // MARK: - Level picker

    /// The picker is on the edge set with ``SwiftUICore/View/c3navLevelPickerEdge(_:)``. By default
    /// it is on the trailing side, unless the map is next to a fold: through it, or at its edge,
    /// e.g. with another app on the other side of the fold.
    private var levelPickerEdge: HorizontalEdge {
        if let preferredLevelPickerEdge { return preferredLevelPickerEdge }
        // A point more, for a fold right at the edge.
        let map = CGRect(origin: .zero, size: safeAreaSize).insetBy(dx: -1, dy: -1)
        return folds.contains { $0.intersects(map) } ? .leading : .trailing
    }

    /// The venue is framed next to the picker, not beneath it.
    private func updateControlInsets() {
        model.updateControlInsets(levelPickerEdge == .leading
            ? EdgeInsets(top: 0, leading: levelPickerWidth, bottom: 0, trailing: 0)
            : EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: levelPickerWidth))
    }

    /// The folds of the display within `proxy`'s frame, in its coordinates.
    nonisolated private static func folds(in proxy: GeometryProxy) -> [CGRect] {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 27.1, *) {
            // Also while the device is open flat, when the regions are inactive: the crease is
            // still there.
            return proxy.reservedRegions(kind: .division, options: .includeInactive)
                .map(\.frame)
        }
        #endif
        return []
    }

    // MARK: - Tiles and markers

    private func mapLayers(manifest: MapManifest, tiles: TileStore, levelID: Int, isDark: Bool) -> some View {
        // While the model animates the camera, redraw every frame at the viewport of the
        // moment. Gestures go on the container, so dragging works when it starts on a
        // marker too.
        TimelineView(.animation(paused: !model.isAnimating)) { context in
            mapContent(viewport: model.presentedViewport(at: context.date), manifest: manifest, tiles: tiles, levelID: levelID, isDark: isDark)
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
            model.droppedPin = nil
        }
        .onLongPress(isEnabled: model.allowsDroppingPins) { location in
            model.dropPin(at: location)
        }
        .secondaryClick(isEnabled: model.allowsDroppingPins) { location in
            model.dropPin(at: location)
        }
        .scrollWheelNavigation(model: model)
    }

    private func mapContent(viewport: MapViewport, manifest: MapManifest, tiles: TileStore, levelID: Int, isDark: Bool) -> some View {
        let scheme = model.tileScheme
        // Request tiles at the display's pixel density, so they stay sharp on Retina screens.
        func neededTiles(for viewport: MapViewport) -> [TileCoordinate] {
            let tileZoom = scheme.tileZoom(for: viewport.zoom + log2(displayScale))
            let visibleRect = viewport.visibleRect(in: model.viewSize).intersection(manifest.bounds)
            return visibleRect.map { scheme.tiles(covering: $0, zoom: tileZoom, level: levelID) } ?? []
        }
        let visibleTiles = neededTiles(for: viewport)
        // While animating, also load the destination's tiles right away.
        let destinationTiles = model.isAnimating ? neededTiles(for: model.viewport).filter { !visibleTiles.contains($0) } : []
        let requestedTiles = visibleTiles + destinationTiles

        // Only this level's tiles, coarsest first so that tiles from other zooms fill the
        // gaps. While a newly selected level loads, the plain background shows rather than
        // the previous level, which would be misleading.
        let drawableTiles = tiles.images
            .filter { tile, _ in tile.level == levelID }
            .sorted { $0.key.z < $1.key.z }
            .map { (tile: $0.key, image: $0.value) }

        return ZStack {
            TileCanvas(viewport: viewport, tiles: drawableTiles, scheme: scheme)
            if model.showsGrid, let grid = manifest.settings.grid {
                GridLayer(viewport: viewport, grid: grid, insets: model.coveredInsets)
            }
            if let directions = model.directions, let route = directions.route {
                RouteLine(viewport: viewport, route: route, currentStep: directions.currentStep, levelID: levelID)
            }
            if let position = model.userPosition {
                GeometryReader { proxy in
                    UserPositionAccuracy(viewport: viewport, position: position, levelID: levelID, size: proxy.size)
                }
            }
            if model.showsMarkers {
                // Placed in the size the tiles are drawn at, so the two always line up.
                GeometryReader { proxy in
                    MarkerLayer(viewport: viewport, model: model, levelID: levelID, size: proxy.size)
                }
            }
            if let position = model.userPosition {
                GeometryReader { proxy in
                    UserPositionDot(viewport: viewport, position: position, levelID: levelID, size: proxy.size, onTap: model.onUserPositionTap)
                }
            }
            if model.directions?.route != nil || model.droppedPin != nil {
                GeometryReader { proxy in
                    RouteAnnotations(viewport: viewport, model: model, levelID: levelID, size: proxy.size)
                }
            }
        }
        // An overlay, so it never makes the map larger, e.g. when a keyboard or a sheet covers
        // most of it. The map's size and safe area move the scale bar in turn, without end.
        .overlay(alignment: .bottomLeading) {
            if model.showsScale {
                ScaleBar(pointsPerMeter: viewport.pointsPerMeter)
                    .padding(12)
                    .padding(model.coveredInsets)
                    .allowsHitTesting(false)
            }
        }
        .task(id: TileRequest(tiles: requestedTiles, isDark: isDark)) {
            tiles.isDark = isDark
            tiles.request(requestedTiles)
        }
    }

    private struct TileRequest: Hashable {
        let tiles: [TileCoordinate]
        let isDark: Bool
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

#Preview {
    C3NavMapView(model: C3NavMapModel(instance: URL(string: "https://39c3.c3nav.de")!))
}
