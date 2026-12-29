import C3NavCore
import CoreGraphics
import Foundation
import Observation
import SwiftUI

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

    /// Decides which locations get a marker and how. Return `nil` to leave one out.
    ///
    /// Markers are made again when observable state the provider reads changes, e.g. an
    /// `@Observable` store of favorites. Only read state that changes rarely: each change
    /// goes through all locations. For other state, call ``C3NavMapModel/invalidateMarkers()``.
    public typealias MarkerProvider = @MainActor (Location, LocationCatalog) -> MapMarker?

    public let client: C3NavClient
    public let tileTemplate: TileURLTemplate
    public let tileScheme: TileScheme
    public let markerLayoutEngine: MarkerLayoutEngine

    public private(set) var phase: Phase = .idle
    public var selectedLevelID: Int?
    /// The visible area. Change it with ``setViewport(_:)``, ``zoom(by:)`` or ``show(_:padding:)``.
    public private(set) var viewport = MapViewport(center: .zero, zoom: 0)
    /// Hard limits for the zoom. Zooming out is further limited by ``minimumZoom``.
    public var zoomRange: ClosedRange<Double> = -4...6
    /// How flings slow down.
    public var deceleration = Deceleration()

    /// The camera move in progress. ``viewport`` already holds where it ends.
    private(set) var viewportAnimation: ViewportAnimation?
    /// How small the venue may get when zooming out, relative to the view: at `0.5` it
    /// still spans at least half of the view's width or height.
    public var minimumContentScale: Double = 0.5

    /// Loaded tile images. Created once the manifest (and with it the tile server) is known.
    private(set) var tiles: TileStore?

    /// Size of the view displaying the map, e.g. to tell whether a point is visible.
    public private(set) var viewSize: CGSize = .zero

    /// While `true`, the map keeps the initial bounds framed when the view resizes.
    /// Cleared as soon as anyone moves the map.
    @ObservationIgnored private var followsInitialBounds = true

    // MARK: Markers

    /// All locations. Loaded after the map itself; see ``loadLocations()``.
    public private(set) var locations: LocationCatalog?
    /// Why locations couldn't be loaded. The map works without them, just without markers.
    public private(set) var locationsError: (any Error)?
    /// The location whose marker is highlighted and always shown. Tapping a marker
    /// selects it; tapping the map elsewhere clears the selection. Selecting a location
    /// removes the ``droppedPin``.
    public var selectedLocationID: Int? {
        didSet {
            if selectedLocationID != nil {
                droppedPin = nil
                locationSelectionCount += 1
            }
        }
    }
    /// Counts each time a location is selected, also the one already selected again, e.g. by
    /// tapping its marker once more: to bring its details back to the front.
    public private(set) var locationSelectionCount = 0
    public var showsMarkers = true
    /// Which categories of locations get markers: all, only some groups ("just the WCs")
    /// or all but some ("no assemblies"). See ``filterGroups`` for the groups to offer and
    /// ``show(_:animated:)`` to also move the map to a group.
    ///
    /// With ``LocationFilter/only(groupIDs:locationIDs:)``, every location of the groups,
    /// and every listed location, gets a marker at any zoom, also ones c3nav doesn't label
    /// or the marker provider leaves out. The selected location is always shown, whatever
    /// the filter.
    public var locationFilter = LocationFilter.all {
        didSet {
            if locationFilter != oldValue {
                updateMarkers()
            }
        }
    }
    /// The person's favorite locations, by ``Location/id``. Their markers are flagged
    /// ``MapMarker/isFavorite``, shown at any zoom (also where c3nav doesn't label them)
    /// and come before others; the standard ``MarkerStyle`` gives them a star.
    /// ``locationFilter`` still applies to them.
    ///
    /// The model doesn't store favorites: keep them in your app, per instance, and set
    /// them here. IDs that aren't in ``locations`` are ignored.
    public var favoriteLocationIDs: Set<Int> = [] {
        didSet {
            if favoriteLocationIDs != oldValue {
                updateMarkers()
            }
        }
    }
    /// Outlines the space each marker reserves, for debugging the layout.
    public var showsMarkerFrames = false
    /// Shows the coordinate grid's lines, column and row labels, if the instance
    /// has a ``grid``.
    public var showsGrid = false
    /// Shows a scale bar in the bottom leading corner.
    public var showsScale = false

    private var markersByLevel: [Int: [MapMarker]] = [:]
    /// Decides which locations get a marker and how; see ``MarkerProvider``. Setting it
    /// makes the markers again.
    @ObservationIgnored public var markerProvider: MarkerProvider {
        didSet { updateMarkers() }
    }
    /// Whether the markers are going to be made again because state the marker provider
    /// read changed.
    @ObservationIgnored private var isMarkerUpdateScheduled = false
    @ObservationIgnored private var placementCache: [PlacementKey: [MarkerPlacement]] = [:]
    @ObservationIgnored private var footprintCache: [FootprintKey: MarkerFootprint] = [:]
    /// A location selected before the map could show it; moved to once it can.
    @ObservationIgnored private var pendingFocus: Focus?

    private struct Focus {
        let location: Location
        let zoom: Double?
        let insets: EdgeInsets
    }

    private struct PlacementKey: Hashable {
        let levelID: Int
        let zoomStep: Int
        let selectedID: Int?
        let endpointIDs: [Int]
    }

    private struct FootprintKey: Hashable {
        let markerID: Int
        let isSelected: Bool
    }

    /// Where map data is kept between launches.
    public enum Storage: Sendable {
        /// In Application Support, per instance; see ``C3NavStore/persistent(for:)``.
        case persistent
        /// In a database file at this URL.
        case file(URL)
        /// In memory only, e.g. for previews and tests.
        case inMemory
        /// Not kept: everything comes from the network.
        case disabled
    }

    public let storage: Storage

    public init(
        client: C3NavClient,
        storage: Storage = .persistent,
        tileTemplate: TileURLTemplate = .png,
        tileScheme: TileScheme = .c3nav,
        markerLayoutEngine: MarkerLayoutEngine = MarkerLayoutEngine(),
        makeMarker: @escaping MarkerProvider = MapMarker.init(location:catalog:)
    ) {
        self.client = client
        self.storage = storage
        self.tileTemplate = tileTemplate
        self.tileScheme = tileScheme
        self.markerLayoutEngine = markerLayoutEngine
        self.markerProvider = makeMarker
    }

    /// Convenience for guest access to an instance, e.g. `https://39c3.c3nav.de`.
    public convenience init(instance: URL, storage: Storage = .persistent) {
        self.init(client: C3NavClient(baseURL: instance), storage: storage)
    }

    /// The store behind ``storage``, opened on first use rather than in `init`, so creating
    /// a model has no side effects. `nil` without storage, or if it can't be opened.
    public var store: C3NavStore? {
        if let openedStore {
            return openedStore
        }
        let store: C3NavStore?
        switch storage {
        case .persistent: store = try? C3NavStore.persistent(for: client.baseURL)
        case .file(let url): store = try? C3NavStore(fileURL: url)
        case .inMemory: store = try? C3NavStore(fileURL: nil)
        case .disabled: store = nil
        }
        openedStore = store
        return store
    }

    @ObservationIgnored private var openedStore: C3NavStore?

    private var cache: C3NavCache? {
        store.map { C3NavCache(client: client, store: $0) }
    }

    public var manifest: MapManifest? {
        if case .loaded(let manifest) = phase { manifest } else { nil }
    }

    public var selectedLevel: Level? {
        manifest?.levels.first { $0.id == selectedLevelID }
    }

    // MARK: - Loading

    /// Loads the map, then the locations for markers.
    ///
    /// Stored data is shown right away; then each part is refreshed from the network if it
    /// changed. Offline, the map works from stored data, and only fails if there is none.
    /// Calling this again refreshes what's shown.
    public func load() async {
        if case .loading = phase { return }
        if manifest == nil {
            phase = .loading
            if mapVersion == nil, let stored = await store?.value(for: Self.mapVersionKey) {
                setMapVersion(stored)
            }
            await offlineMap.restore()
            if let cached = await cache?.cachedManifest() {
                apply(cached)
                if let locations = await cache?.cachedLocations() {
                    apply(locations)
                }
                projection = await cache?.cachedProjection()
            }
        }

        do {
            async let version = client.mapVersion()
            if let fresh = try await refreshedManifest() {
                apply(fresh)
            }
            let currentVersion = try await version
            setMapVersion(currentVersion)
            try? await store?.setValue(currentVersion, for: Self.mapVersionKey)
            refreshError = nil
        } catch {
            refreshError = error
            if manifest == nil {
                phase = Task.isCancelled ? .idle : .failed(error)
                return
            }
        }
        // The map works without it.
        async let projection = try? loadProjection()
        await loadLocations()
        _ = await projection
    }

    /// Converts GPS coordinates to map coordinates, on instances that say how; see
    /// ``C3NavGPSPositioning``. Loaded with the map and stored for offline use. `nil` until
    /// then, and on instances without one.
    public private(set) var projection: MapProjection?

    /// Loads (or refreshes) the ``projection``. ``load()`` does this too.
    ///
    /// - Returns: The projection, or `nil` if the instance has none.
    /// - Throws: The client's errors. ``projection`` stays what it was then.
    @discardableResult
    public func loadProjection() async throws -> MapProjection? {
        let current = if let cache {
            try await cache.currentProjection()
        } else {
            try await client.projection()
        }
        if projection != current {
            projection = current
        }
        return current
    }

    /// Downloads the venue for offline use.
    public var offlineMap: OfflineMap {
        if let existingOfflineMap {
            return existingOfflineMap
        }
        let offlineMap = OfflineMap(model: self)
        existingOfflineMap = offlineMap
        return offlineMap
    }

    @ObservationIgnored private var existingOfflineMap: OfflineMap?

    /// The current map data version (see ``C3NavClient/mapVersion()``), or the last known
    /// one. Stored tiles from other versions are re-checked when shown.
    public private(set) var mapVersion: String?

    private static let mapVersionKey = "mapVersion"

    private func setMapVersion(_ version: String) {
        mapVersion = version
        tiles?.mapVersion = version
    }

    /// Why the latest refresh failed, e.g. while offline. The map keeps showing stored
    /// data meanwhile.
    public private(set) var refreshError: (any Error)?

    /// Loads (or refreshes) the locations shown as markers and searched.
    public func loadLocations() async {
        if locations == nil, let cached = await cache?.cachedLocations() {
            apply(cached)
        }
        do {
            if let fresh = try await refreshedLocations() {
                apply(fresh)
            }
            locationsError = nil
        } catch {
            // Stored locations are still shown.
            locationsError = locations == nil ? error : nil
            refreshError = error
        }
    }

    /// The manifest from the network, or `nil` if the stored one is still current.
    private func refreshedManifest() async throws -> MapManifest? {
        if let cache {
            return try await cache.refreshedManifest()
        }
        return try await client.manifest()
    }

    private func refreshedLocations() async throws -> LocationCatalog? {
        if let cache {
            return try await cache.refreshedLocations()
        }
        return try await client.locations()
    }

    /// Starts showing markers for the catalog's locations.
    func apply(_ catalog: LocationCatalog) {
        locations = catalog
        updateMarkers()
        // The venue is known now, which narrows where the map can be panned.
        if viewportAnimation == nil {
            viewport = constrained(viewport)
        }
    }

    /// Makes the markers again, e.g. after state the marker provider depends on changed.
    /// Changes to observable state the provider reads are picked up without this; see
    /// ``MarkerProvider``.
    public func invalidateMarkers() {
        updateMarkers()
    }

    /// Makes the markers for the locations ``locationFilter`` lets through.
    private func updateMarkers() {
        placementCache = [:]
        footprintCache = [:]
        guard let catalog = locations else { return }
        let filter = locationFilter
        let favoriteIDs = favoriteLocationIDs
        var showsUnlabelled = false
        if case .only = filter {
            showsUnlabelled = true
        }
        let makeMarker = markerProvider
        let markers = withObservationTracking {
            catalog.locations.compactMap { location -> MapMarker? in
                guard filter.includes(location, in: catalog) else { return nil }
                let isFavorite = favoriteIDs.contains(location.id)
                guard showsUnlabelled || isFavorite else { return makeMarker(location, catalog) }
                // Asked for by category, or a favorite: shown from any distance, labelled
                // by c3nav or not.
                var marker = makeMarker(location, catalog) ?? MapMarker(anyLocation: location, catalog: catalog)
                marker?.minZoom = -10
                marker?.maxZoom = 10
                if marker?.style == .label {
                    marker?.style = .pin
                }
                marker?.isFavorite = isFavorite
                return marker
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.scheduleMarkerUpdate() }
        }
        markersByLevel = Dictionary(grouping: markers, by: \.levelID)
    }

    /// Makes the markers again once the current changes are done, so several changes to
    /// what the marker provider reads make them only once.
    private func scheduleMarkerUpdate() {
        guard !isMarkerUpdateScheduled else { return }
        isMarkerUpdateScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            isMarkerUpdateScheduled = false
            updateMarkers()
        }
    }

    /// Starts showing a loaded manifest, or an updated one.
    func apply(_ manifest: MapManifest) {
        guard manifest != self.manifest else { return }
        if tiles == nil || self.manifest?.tileServer != manifest.tileServer {
            let loader = C3NavTileLoader(client: client, store: store, template: tileTemplate, tileServer: manifest.tileServer)
            tiles = TileStore(loader: loader, mapVersion: mapVersion)
        }
        if selectedLevelID == nil {
            selectedLevelID = manifest.initialLevel?.id
        }
        phase = .loaded(manifest)
        if followsInitialBounds {
            fitInitialBounds()
        }
        focusPendingLocation()
        directions?.mapDidChange()
    }

    // MARK: - Search and selection

    public var selectedLocation: Location? {
        selectedLocationID.flatMap { locations?.location(id: $0) }
    }

    /// Finds locations on all levels, ranked like the c3nav website ranks them. Empty until
    /// ``locations`` are loaded. See ``LocationCatalog/search(_:limit:)``.
    public func searchLocations(_ query: String, limit: Int = 50) -> [Location] {
        locations?.search(query, limit: limit) ?? []
    }

    // MARK: Groups

    /// The categories to offer for ``locationFilter``, e.g. as toggles or chips: the
    /// instance's searchable groups that have locations on the map. Empty until
    /// ``locations`` are loaded. See ``LocationCatalog/filterGroups``.
    public var filterGroups: [LocationGroup] {
        locations?.filterGroups ?? []
    }

    /// Finds groups like "WC" or "Bar", to offer next to ``searchLocations(_:limit:)``'s
    /// results; pass one to ``show(_:animated:)``. See ``LocationCatalog/searchGroups(_:limit:)``.
    public func searchGroups(_ query: String, limit: Int = 10) -> [LocationGroup] {
        locations?.searchGroups(query, limit: limit) ?? []
    }

    /// The group's locations on the map, on all levels, e.g. for a list. Includes
    /// locations that have no marker of their own.
    public func locations(in group: LocationGroup) -> [Location] {
        locations?.locations(in: group) ?? []
    }

    /// Shows only a group's locations (see ``locationFilter``) and moves the map to frame
    /// them: the ones on the current level, or, if it has none, on the level with the most.
    /// Set ``locationFilter`` back to `.all` to show everything again.
    public func show(_ group: LocationGroup, animated: Bool = true) {
        locationFilter = .only(group)
        frame(locations(in: group), animated: animated)
    }

    /// Shows only these locations, e.g. favorites (see ``locationFilter``), and moves the
    /// map to frame them, like ``show(_:animated:)-(LocationGroup,_)`` does for a group.
    /// Set ``locationFilter`` back to `.all` to show everything again.
    public func show(_ locations: some Collection<Location>, animated: Bool = true) {
        locationFilter = .only(locationIDs: Set(locations.map(\.id)))
        frame(locations, animated: animated)
    }

    /// Moves the map to frame locations: the ones on the current level, or, if it has
    /// none, on the level with the most.
    private func frame(_ locations: some Collection<Location>, animated: Bool) {
        let points = locations.compactMap(\.point)
        let countsByLevel = Dictionary(points.map { ($0.levelID, 1) }, uniquingKeysWith: +)
        let currentLevelID = selectedLevelID.flatMap { countsByLevel[$0] == nil ? nil : $0 }
        guard let levelID = currentLevelID
            ?? countsByLevel.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key })?.key
        else { return }
        selectedLevelID = levelID

        let bounds = points.filter { $0.levelID == levelID }.reduce(nil) { bounds, point -> MapRect? in
            let rect = MapRect(min: point.point, max: point.point)
            return bounds.map { $0.union(rect) } ?? rect
        }
        guard let bounds, viewSize.width > 0, viewSize.height > 0 else { return }
        // Room for the pins and labels around the outermost points; a lone location is
        // shown like a selected one.
        setViewport(viewport(fitting: bounds, padding: 60, maximumZoom: 3.5, avoidingControls: true), animated: animated)
    }

    /// Selects a location, switches to its level and moves the map to it.
    ///
    /// The selected location's marker is always shown, whatever the zoom. If the map isn't
    /// on screen yet, it moves there as soon as it is.
    ///
    /// - Parameters:
    ///   - zoom: The zoom to show the location at. By default, areas with bounds are
    ///     fitted into the view, and points are shown at zoom 3.5 or closer.
    ///   - insets: Parts of the view covered by your UI, e.g. a sheet. The location is
    ///     centered in the rest. Defaults to ``contentInsets``.
    public func select(_ location: Location, animated: Bool = true, zoom: Double? = nil, insets: EdgeInsets? = nil) {
        selectedLocationID = location.id
        guard let point = location.point else { return }
        selectedLevelID = point.levelID

        let focus = Focus(location: location, zoom: zoom, insets: insets.map(covered(by:)) ?? coveredInsets)
        guard let target = viewport(for: focus) else {
            pendingFocus = focus
            return
        }
        pendingFocus = nil
        if animated {
            followsInitialBounds = false
            animate(to: constrained(target), curve: .easeInOut(duration: 0.6))
        } else {
            setViewport(target)
        }
    }

    /// The viewport showing a focused location, or `nil` if the map isn't ready for it.
    private func viewport(for focus: Focus) -> MapViewport? {
        guard manifest != nil, viewSize.width > 0, viewSize.height > 0, let point = focus.location.point?.point else { return nil }

        let insets = focus.insets
        let visibleSize = CGSize(
            width: max(viewSize.width - insets.leading - insets.trailing, 1),
            height: max(viewSize.height - insets.top - insets.bottom, 1)
        )
        var zoom: Double
        if let requested = focus.zoom {
            zoom = requested
        } else if let bounds = focus.location.bounds, bounds.width > 0, bounds.height > 0 {
            zoom = min(MapViewport.fitting(bounds, in: visibleSize, padding: 32).zoom, 4.5)
        } else {
            zoom = max(viewport.zoom, 3.5)
        }
        zoom = clampedZoom(zoom)

        // Put the point in the middle of the visible part of the view.
        let scale = pow(2, zoom)
        let offset = CGPoint(x: (insets.leading - insets.trailing) / 2, y: (insets.top - insets.bottom) / 2)
        return MapViewport(center: MapPoint(x: point.x - offset.x / scale, y: point.y + offset.y / scale), zoom: zoom)
    }

    private func focusPendingLocation() {
        guard let focus = pendingFocus, let target = viewport(for: focus) else { return }
        pendingFocus = nil
        setViewport(target)
    }

    // MARK: - Directions

    /// The directions shown on the map, if any; see ``startDirections(to:from:options:)``.
    public private(set) var directions: C3NavDirections?

    /// Starts walking directions, replacing any in progress, and returns them. The route is
    /// calculated once both endpoints are set; until then, let people pick the missing one.
    ///
    /// While directions are shown, the endpoints' markers are always shown, whatever the
    /// ``locationFilter``, and tapping the map doesn't end them: call ``endDirections()``.
    @discardableResult
    public func startDirections(to destination: RouteEndpoint?, from origin: RouteEndpoint? = nil, options: RouteOptions = RouteOptions()) -> C3NavDirections {
        directions?.cancel()
        let directions = C3NavDirections(model: self, origin: origin, destination: destination, options: options)
        self.directions = directions
        return directions
    }

    /// Stops showing directions. The map stays where it is.
    public func endDirections() {
        directions?.cancel()
        directions = nil
    }

    /// Computes routes for ``directions``, keeping them in ``store`` for offline use.
    public var router: C3NavRouter {
        C3NavRouter(client: client, store: store)
    }

    /// The IDs of the directions' endpoints that are locations.
    private var directionsEndpointIDs: [Int] {
        [directions?.origin, directions?.destination].compactMap { endpoint in
            if case .location(let location) = endpoint { location.id } else { nil }
        }
    }

    /// How the levels relate to the shown route, e.g. to mark them in a level picker.
    public var routeLevelHighlights: [Int: LevelHighlight] {
        guard let route = directions?.route else { return [:] }
        var highlights = Dictionary(route.levelIDs.map { ($0, LevelHighlight.visited) }, uniquingKeysWith: { first, _ in first })
        if let last = route.segments.last?.levelID {
            highlights[last] = .destination
        }
        if let first = route.segments.first?.levelID {
            highlights[first] = .origin
        }
        return highlights
    }

    /// Moves and zooms the map to show `rect` in the part of the view that isn't covered,
    /// next to the map's controls.
    func frame(_ rect: MapRect, padding: Double, maximumZoom: Double, animated: Bool) {
        setViewport(viewport(fitting: rect, padding: padding, maximumZoom: maximumZoom, avoidingControls: true), animated: animated)
    }

    // MARK: User position

    /// Where the device is, e.g. ``C3NavBeaconPositioning/position`` or
    /// ``C3NavGPSPositioning/position``. The map shows it as
    /// a dot with a translucent circle as large as its ``C3NavPosition/precision``, like
    /// Maps does, and faded on other levels. `nil` shows nothing.
    public var userPosition: C3NavPosition?

    /// Called when the person taps the dot at ``userPosition``, e.g. to show details about
    /// it. While `nil`, the dot lets taps through to the map.
    public var onUserPositionTap: (@MainActor () -> Void)?

    /// Switches to the level of ``userPosition`` and moves the map to it, with its
    /// accuracy circle in view.
    public func showUserPosition(animated: Bool = true) {
        guard let position = userPosition else { return }
        selectedLevelID = position.levelID
        let radius = max(position.precision ?? 0, 10)
        let point = position.point
        frame(MapRect(minX: point.x - radius, minY: point.y - radius, maxX: point.x + radius, maxY: point.y + radius), padding: 40, maximumZoom: 3.5, animated: animated)
    }

    /// Moves the map so ``userPosition`` is visible and not covered by your UI (see
    /// ``contentInsets``), keeping the zoom. Does nothing if it's already in view.
    public func revealUserPosition(animated: Bool = true) {
        guard let position = userPosition,
              !isInView(position.point, onLevel: position.levelID) else { return }
        selectedLevelID = position.levelID
        let insets = coveredInsets
        let current = viewport.screenPoint(for: position.point, in: viewSize)
        setViewport(viewport.panned(by: CGSize(
            width: insets.leading + (viewSize.width - insets.leading - insets.trailing) / 2 - current.x,
            height: insets.top + (viewSize.height - insets.top - insets.bottom) / 2 - current.y
        )), animated: animated)
    }

    // MARK: Dropped pins

    /// Whether a long press on the map (or a secondary click on the Mac) drops a pin; see
    /// ``droppedPin``. Off by default.
    public var allowsDroppingPins = false

    /// A point the person picked on the map, e.g. to get directions from or to it. Tapping
    /// the map elsewhere or selecting a location removes it. Dropping a pin deselects the
    /// selected location.
    public var droppedPin: DroppedPoint? {
        didSet {
            if droppedPin != nil {
                selectedLocationID = nil
            }
        }
    }

    /// The point at a position in the view, on the selected level, as a pin to drop.
    /// `nil` before the map is loaded, or on an intermediate level.
    public func droppablePoint(at screenPoint: CGPoint) -> DroppedPoint? {
        guard let manifest, let level = selectedLevel, !level.isIntermediate, viewSize != .zero else { return nil }
        let point = presentedViewport().mapPoint(for: screenPoint, in: viewSize)
        return DroppedPoint(point: point, level: level, grid: manifest.settings.grid)
    }

    /// The point under the center of the part of the map that isn't covered by your UI or
    /// bars, on the selected level: where ``C3NavMapPointPicker`` shows its pin.
    public var centerPoint: DroppedPoint? {
        let insets = coveredInsets
        return droppablePoint(at: CGPoint(
            x: insets.leading + (viewSize.width - insets.leading - insets.trailing) / 2,
            y: insets.top + (viewSize.height - insets.top - insets.bottom) / 2
        ))
    }

    /// How many ``C3NavMapPointPicker``s are shown. While one is, panning lets its pin reach
    /// every point of the venue, even near its edges, rather than keeping the venue across
    /// the whole visible map.
    @ObservationIgnored private var pointPickerCount = 0

    /// Called by ``C3NavMapPointPicker`` when it appears.
    func pointPickerDidAppear() {
        pointPickerCount += 1
    }

    /// Called by ``C3NavMapPointPicker`` when it disappears. With the last one gone, the map
    /// moves back within its usual bounds.
    func pointPickerDidDisappear() {
        pointPickerCount = max(0, pointPickerCount - 1)
        guard pointPickerCount == 0, viewportAnimation == nil else { return }
        let settled = constrained(viewport)
        if settled != viewport {
            animate(to: settled, curve: .easeOut(duration: 0.35))
        }
    }

    /// Called by ``C3NavMapView`` on a long press.
    func dropPin(at screenPoint: CGPoint) {
        guard allowsDroppingPins, let point = droppablePoint(at: screenPoint) else { return }
        droppedPin = point
        ignoresTapEndingPress = true
    }

    /// Whether the current touch dropped a pin. Lifting the finger right after that still counts
    /// as a tap, which must not remove the pin again.
    @ObservationIgnored private var ignoresTapEndingPress = false

    /// Called by ``C3NavMapView`` as soon as a finger or mouse button goes down.
    func touchDidBegin() {
        ignoresTapEndingPress = false
    }

    /// Whether a tap is one of its own, not the end of the long press that dropped a pin.
    private func acceptsTap() -> Bool {
        defer { ignoresTapEndingPress = false }
        return !ignoresTapEndingPress
    }

    /// Called by ``C3NavMapView`` on a tap beside the markers.
    func mapTapped() {
        guard acceptsTap() else { return }
        selectedLocationID = nil
        droppedPin = nil
    }

    /// Called by ``C3NavMapView`` on a tap on a marker.
    func markerTapped(locationID: Int) {
        guard acceptsTap() else { return }
        selectedLocationID = locationID
    }

    // MARK: - Location details

    /// The stored details for a location, to show right away; see ``details(for:)``.
    public func storedDetails(for location: Location) async -> LocationDetails? {
        await cache?.cachedDetails(id: location.id)
    }

    /// Everything c3nav says about a location, translated into the app's language. Stored
    /// for offline use; when offline, returns the stored details if there are any.
    public func details(for location: Location) async throws -> LocationDetails {
        guard let cache else {
            return try await client.locationDetails(id: location.id)
        }
        do {
            if let fresh = try await cache.refreshedDetails(id: location.id) {
                return fresh
            }
        } catch {
            if let stored = await cache.cachedDetails(id: location.id) {
                return stored
            }
            throw error
        }
        guard let stored = await cache.cachedDetails(id: location.id) else {
            throw C3NavError.invalidResponse
        }
        return stored
    }

    /// How a location looks on the map: its pin's icon and colors. Also for locations
    /// without a pin of their own, e.g. for lists, headers or search results.
    public func marker(for location: Location) -> MapMarker? {
        var marker = locations.flatMap { MapMarker(anyLocation: location, catalog: $0) }
            ?? MapMarker(anyLocation: location, catalog: LocationCatalog(locations: [], groups: []))
        marker?.isFavorite = favoriteLocationIDs.contains(location.id)
        return marker
    }

    /// The location's page on the c3nav website, for sharing.
    public func shareURL(for location: Location) -> URL {
        location.shareURL(instance: client.baseURL)
    }

    // MARK: - Markers

    public func markers(onLevel levelID: Int) -> [MapMarker] {
        markersByLevel[levelID] ?? []
    }

    /// The markers shown on a level at a zoom, and where their parts go.
    ///
    /// Layouts are computed per 0.1 zoom step, rounding down, and cached. A layout has no
    /// overlaps at any zoom above the one it was computed for (see ``MarkerLayoutEngine``),
    /// so rounding down never lets markers overlap.
    public func markerPlacements(onLevel levelID: Int, atZoom zoom: Double) -> [MarkerPlacement] {
        // Read the observed inputs before the cache lookup, so every caller observes them
        // and updates when markers or the selection change.
        var markers = markers(onLevel: levelID)
        let selectedID = selectedLocationID
        let endpointIDs = directionsEndpointIDs
        let key = PlacementKey(levelID: levelID, zoomStep: Int((zoom * 10).rounded(.down)), selectedID: selectedID, endpointIDs: endpointIDs)
        if let cached = placementCache[key] {
            return cached
        }

        // The selected location and the directions' endpoints are always shown: give them
        // a marker if they have none (like locations c3nav doesn't label, or ones the
        // filter leaves out), and show them as pins, as a selected label would look like
        // any other.
        for id in [selectedID].compactMap(\.self) + endpointIDs where !markers.contains(where: { $0.id == id }) {
            if let catalog = locations, let location = catalog.location(id: id),
               location.point?.levelID == levelID, var marker = MapMarker(anyLocation: location, catalog: catalog) {
                marker.isFavorite = favoriteLocationIDs.contains(id)
                marker.minZoom = -10
                marker.maxZoom = 10
                markers.append(marker)
            }
        }
        for id in [selectedID].compactMap(\.self) + endpointIDs {
            if let index = markers.firstIndex(where: { $0.id == id }), markers[index].style == .label {
                markers[index].style = .pin
            }
        }

        let footprints = Dictionary(
            markers.map { ($0.id, footprint(for: $0, isSelected: $0.id == selectedID)) },
            uniquingKeysWith: { first, _ in first }
        )
        let placements = markerLayoutEngine.layout(markers, zoom: Double(key.zoomStep) / 10, selectedID: selectedID) {
            footprints[$0.id]!
        }
        if placementCache.count >= 64 {
            placementCache.removeAll()
        }
        placementCache[key] = placements
        return placements
    }

    private func footprint(for marker: MapMarker, isSelected: Bool) -> MarkerFootprint {
        let key = FootprintKey(markerID: marker.id, isSelected: isSelected)
        if let cached = footprintCache[key] {
            return cached
        }
        let footprint = MarkerMetrics.footprint(for: marker, isSelected: isSelected)
        footprintCache[key] = footprint
        return footprint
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
            let fittingZoom = MapViewport.fitting(manifest.initialBounds, in: framingSize, padding: 0).zoom
            minimum = max(minimum, fittingZoom + log2(minimumContentScale))
        }
        return min(minimum, zoomRange.upperBound)
    }

    /// Where the view's center may be at `zoom`, so that the venue (where locations are,
    /// and the initial view, with a 10 % margin) covers the part of the view not covered
    /// by ``contentInsets`` or the safe area, or stays fully in it where it's smaller. Until locations are
    /// loaded, the center just stays on the map. While a ``C3NavMapPointPicker`` is shown,
    /// only its pin, in the middle of that part, has to stay on the venue.
    private func centerRange(atZoom zoom: Double) -> (x: ClosedRange<Double>, y: ClosedRange<Double>)? {
        guard let manifest else { return nil }
        guard let content = locations?.contentBounds else {
            let bounds = manifest.bounds
            return (bounds.minX...bounds.maxX, bounds.minY...bounds.maxY)
        }
        let bounds = manifest.venueBounds(contentBounds: content)
        let pointsPerMeter = pow(2, zoom)
        let insets = coveredInsets
        // The uncovered part of the view, in meters from its center (y pointing up).
        var left = (insets.leading - viewSize.width / 2) / pointsPerMeter
        var right = (viewSize.width / 2 - insets.trailing) / pointsPerMeter
        var bottom = (insets.bottom - viewSize.height / 2) / pointsPerMeter
        var top = (viewSize.height / 2 - insets.top) / pointsPerMeter
        if pointPickerCount > 0 {
            // Just the pin: the middle of the uncovered part.
            left = (left + right) / 2
            right = left
            bottom = (bottom + top) / 2
            top = bottom
        }
        return (
            Self.centerRange(from: bounds.minX, to: bounds.maxX, visibleFrom: left, to: right),
            Self.centerRange(from: bounds.minY, to: bounds.maxY, visibleFrom: bottom, to: top)
        )
    }

    /// Along one axis, where the visible part spans `center + lower … center + upper`:
    /// inside the venue if the venue is larger, around it if it's smaller.
    private static func centerRange(from minimum: Double, to maximum: Double, visibleFrom lower: Double, to upper: Double) -> ClosedRange<Double> {
        let first = minimum - lower
        let second = maximum - upper
        return first <= second ? first...second : second...first
    }

    /// Parts of the map covered by your UI, e.g. a bottom sheet or a sidebar. Selecting
    /// centers locations in the rest, and panning keeps the venue in the rest.
    public private(set) var contentInsets = EdgeInsets()

    /// The safe area of ``C3NavMapView``, e.g. what bars cover. The view draws the map
    /// beneath it and reports it here, so the model treats it like ``contentInsets``.
    public private(set) var safeAreaInsets = EdgeInsets()

    /// Everything covering the map: along each edge, the larger of ``contentInsets`` and
    /// ``safeAreaInsets`` (both are measured from the view's edges, so they overlap).
    var coveredInsets: EdgeInsets {
        covered(by: contentInsets)
    }

    private func covered(by insets: EdgeInsets) -> EdgeInsets {
        EdgeInsets(
            top: max(insets.top, safeAreaInsets.top),
            leading: max(insets.leading, safeAreaInsets.leading),
            bottom: max(insets.bottom, safeAreaInsets.bottom),
            trailing: max(insets.trailing, safeAreaInsets.trailing)
        )
    }

    /// What ``C3NavMapView``'s own controls (the level picker) take up inside the safe area.
    private(set) var controlInsets = EdgeInsets()

    /// What the whole venue has to stay clear of when it's framed: the safe area and the
    /// map's controls. Panning and selections only avoid ``coveredInsets``: the controls
    /// are small, and the map may pass beneath them.
    private var framingInsets: EdgeInsets {
        EdgeInsets(
            top: safeAreaInsets.top + controlInsets.top,
            leading: safeAreaInsets.leading + controlInsets.leading,
            bottom: safeAreaInsets.bottom + controlInsets.bottom,
            trailing: safeAreaInsets.trailing + controlInsets.trailing
        )
    }

    /// The part of the view the whole venue is framed in.
    private var framingSize: CGSize {
        let insets = framingInsets
        return CGSize(
            width: max(viewSize.width - insets.leading - insets.trailing, 1),
            height: max(viewSize.height - insets.top - insets.bottom, 1)
        )
    }

    /// Tells the model which parts of the map your UI covers; see ``contentInsets``. If the
    /// selected location ends up covered, the map moves it into view.
    public func setContentInsets(_ insets: EdgeInsets, animated: Bool = true) {
        guard insets != contentInsets else { return }
        contentInsets = insets
        guard viewportAnimation == nil else { return }
        let constrained = constrained(viewport)
        if constrained != viewport {
            if animated {
                animate(to: constrained, curve: .easeInOut(duration: 0.3))
            } else {
                viewport = constrained
            }
        }
        revealSelectedLocation(animated: animated)
    }

    /// Moves the map so the selected location is visible and not covered by your UI (see
    /// ``contentInsets``), keeping the zoom. Does nothing if it's already in view.
    public func revealSelectedLocation(animated: Bool = true) {
        guard let location = selectedLocation, let point = location.point else { return }
        guard !isInView(point.point, onLevel: point.levelID) else { return }
        select(location, animated: animated, zoom: viewport.zoom)
    }

    /// Whether a point is on the level shown, in the part of the map your UI doesn't cover.
    private func isInView(_ point: MapPoint, onLevel levelID: Int) -> Bool {
        let insets = coveredInsets
        let uncovered = CGRect(
            x: insets.leading,
            y: insets.top,
            width: viewSize.width - insets.leading - insets.trailing,
            height: viewSize.height - insets.top - insets.bottom
        ).insetBy(dx: 30, dy: 30)
        return levelID == selectedLevelID
            && uncovered.contains(viewport.screenPoint(for: point, in: viewSize))
    }

    /// The viewport on screen at `date`: ``viewport``, or somewhere on the way there while
    /// the map is animating.
    public func presentedViewport(at date: Date = .now) -> MapViewport {
        viewportAnimation?.viewport(at: date) ?? viewport
    }

    /// Whether the map is moving on its own, e.g. gliding after a fling.
    public var isAnimating: Bool {
        viewportAnimation != nil
    }

    /// Zooms in (positive `delta`) or out around the center of the view.
    public func zoom(by delta: Double, animated: Bool = false) {
        if !animated {
            stopAnimation()
        }
        var viewport = viewport
        viewport.zoom += delta
        setViewport(viewport, animated: animated)
    }

    /// Zooms in (positive `delta`) or out, keeping the map point under `anchor` (a point
    /// in the view) in place.
    public func zoom(by delta: Double, around anchor: CGPoint, animated: Bool = false) {
        if !animated {
            stopAnimation()
        }
        setViewport(viewport.zoomed(to: clampedZoom(viewport.zoom + delta), keeping: anchor, in: viewSize), animated: animated)
    }

    /// Moves the map as if its content were dragged by `translation` points.
    public func pan(by translation: CGSize) {
        stopAnimation()
        setViewport(viewport.panned(by: translation))
    }

    /// Keeps the map moving after a drag released at `velocity` (points per second),
    /// slowing down like a scroll view; see ``deceleration``.
    public func fling(velocity: CGSize) {
        let speed = hypot(velocity.width, velocity.height)
        let distance = deceleration.distance(forSpeed: speed)
        guard distance > 0 else { return }
        let translation = CGSize(width: velocity.width / speed * distance, height: velocity.height / speed * distance)
        followsInitialBounds = false
        animate(to: constrained(viewport.panned(by: translation)), curve: .decelerate(deceleration, speed: speed))
    }

    /// Moves and zooms the map so that `rect` is fully visible.
    public func show(_ rect: MapRect, padding: Double = 20, animated: Bool = false) {
        guard viewSize != .zero else { return }
        setViewport(.fitting(rect, in: viewSize, padding: padding), animated: animated)
    }

    /// The instance's coordinate grid (the "A1", "B2" squares), if it has one. Known once
    /// the map is loaded.
    public var grid: MapSettings.Grid? {
        manifest?.settings.grid
    }

    /// Moves and zooms the map to a grid square, fitting it into the part of the view
    /// that isn't covered by ``contentInsets`` or the safe area.
    public func show(_ cell: MapSettings.Grid.Cell, animated: Bool = true) {
        guard viewSize.width > 0, viewSize.height > 0 else { return }
        setViewport(viewport(fitting: cell.bounds, padding: 32), animated: animated)
    }

    /// The viewport fitting `rect` into the part of the view that isn't covered by
    /// ``contentInsets`` or the safe area (or, if asked, the map's controls), as far as
    /// the zoom limits allow.
    func viewport(fitting rect: MapRect, padding: Double, maximumZoom: Double = .infinity, avoidingControls: Bool = false) -> MapViewport {
        var insets = coveredInsets
        if avoidingControls {
            let framing = framingInsets
            insets = EdgeInsets(
                top: max(insets.top, framing.top),
                leading: max(insets.leading, framing.leading),
                bottom: max(insets.bottom, framing.bottom),
                trailing: max(insets.trailing, framing.trailing)
            )
        }
        let visibleSize = CGSize(
            width: max(viewSize.width - insets.leading - insets.trailing, 1),
            height: max(viewSize.height - insets.top - insets.bottom, 1)
        )
        var target = MapViewport.fitting(rect, in: visibleSize, padding: padding)
        target.zoom = clampedZoom(min(target.zoom, maximumZoom))
        let scale = target.pointsPerMeter
        target.center.x -= (insets.leading - insets.trailing) / 2 / scale
        target.center.y += (insets.top - insets.bottom) / 2 / scale
        return target
    }

    /// Moves the map, keeping the zoom between ``minimumZoom`` and the upper end of
    /// ``zoomRange``, and the view on the venue. Gestures stop animated moves wherever the
    /// map is at that moment.
    public func setViewport(_ newValue: MapViewport, animated: Bool = false) {
        followsInitialBounds = false
        let target = constrained(newValue)
        if animated {
            animate(to: target, curve: .easeInOut(duration: 0.4))
        } else {
            viewportAnimation = nil
            viewport = target
        }
    }

    /// Stops a running animation where the map currently is, e.g. when the user touches it.
    public func stopAnimation() {
        stopAnimation(at: .now)
    }

    func stopAnimation(at date: Date) {
        guard let animation = viewportAnimation else { return }
        viewport = animation.viewport(at: date)
        viewportAnimation = nil
    }

    /// Animates from the viewport on screen to `target`, which ``viewport`` is set to right
    /// away, so tiles and markers for the destination load during the move.
    func animate(to target: MapViewport, curve: ViewportAnimation.Curve, start: Date = .now) {
        let animation = ViewportAnimation(from: presentedViewport(at: start), to: target, start: start, curve: curve)
        viewport = target
        guard animation.duration > 0 else {
            viewportAnimation = nil
            return
        }
        viewportAnimation = animation
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(animation.duration))
            if self?.viewportAnimation?.id == animation.id {
                self?.viewportAnimation = nil
            }
        }
    }

    // MARK: Gestures

    /// Moves the map while dragging. Past the pan bounds, it follows with increasing
    /// resistance, like a scroll view.
    func drag(to newValue: MapViewport) {
        followsInitialBounds = false
        viewportAnimation = nil
        viewport = constrained(newValue, rubberBanding: true)
    }

    /// Ends a drag or pinch: springs back if pulled past the edge, and otherwise glides on
    /// at `velocity`.
    func endDrag(velocity: CGSize) {
        let settled = constrained(viewport)
        if settled != viewport {
            animate(to: settled, curve: .easeOut(duration: 0.35))
        } else {
            fling(velocity: velocity)
        }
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
        focusPendingLocation()
        directions?.mapDidChange()
    }

    /// Called by ``C3NavMapView`` whenever its safe area changes.
    func updateSafeAreaInsets(_ insets: EdgeInsets) {
        guard insets != safeAreaInsets else { return }
        safeAreaInsets = insets
        if followsInitialBounds {
            fitInitialBounds()
        } else {
            viewport = constrained(viewport)
        }
        focusPendingLocation()
    }

    /// Called by ``C3NavMapView`` whenever the room its controls take up changes.
    func updateControlInsets(_ insets: EdgeInsets) {
        guard insets != controlInsets else { return }
        controlInsets = insets
        if followsInitialBounds {
            fitInitialBounds()
        } else {
            viewport = constrained(viewport)
        }
    }

    private func fitInitialBounds() {
        guard let fitted = initialViewport else { return }
        viewportAnimation = nil
        viewport = fitted
    }

    /// The viewport framing the whole venue, as the map initially shows it.
    private var initialViewport: MapViewport? {
        guard viewSize != .zero, let manifest else { return nil }
        // Fit the venue between the bars and next to the controls, and center it there
        // rather than in the view.
        let insets = framingInsets
        var fitted = MapViewport.fitting(manifest.initialBounds, in: framingSize)
        let scale = fitted.pointsPerMeter
        fitted.center.x -= (insets.leading - insets.trailing) / 2 / scale
        fitted.center.y += (insets.top - insets.bottom) / 2 / scale
        return constrained(fitted)
    }

    /// Moves and zooms the map back to the whole venue, as it's initially shown. Like
    /// then, the venue stays framed when the view resizes, until the map is moved again.
    public func showVenue(animated: Bool = true) {
        guard let fitted = initialViewport else { return }
        setViewport(fitted, animated: animated)
        followsInitialBounds = true
    }

    private func constrained(_ viewport: MapViewport, rubberBanding: Bool = false) -> MapViewport {
        var viewport = viewport
        viewport.zoom = clampedZoom(viewport.zoom)
        guard let range = centerRange(atZoom: viewport.zoom) else { return viewport }
        if rubberBanding {
            let scale = viewport.pointsPerMeter
            viewport.center.x = Self.rubberBanded(viewport.center.x, within: range.x, scale: scale, dimension: viewSize.width)
            viewport.center.y = Self.rubberBanded(viewport.center.y, within: range.y, scale: scale, dimension: viewSize.height)
        } else {
            viewport.center.x = min(max(viewport.center.x, range.x.lowerBound), range.x.upperBound)
            viewport.center.y = min(max(viewport.center.y, range.y.lowerBound), range.y.upperBound)
        }
        return viewport
    }

    /// Lets `value` past `range` by a rubber-banded amount; see ``RubberBand``.
    private static func rubberBanded(_ value: Double, within range: ClosedRange<Double>, scale: Double, dimension: Double) -> Double {
        if value > range.upperBound {
            return range.upperBound + RubberBand.offset(for: (value - range.upperBound) * scale, dimension: dimension) / scale
        }
        if value < range.lowerBound {
            return range.lowerBound - RubberBand.offset(for: (range.lowerBound - value) * scale, dimension: dimension) / scale
        }
        return value
    }
}
