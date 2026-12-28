import C3NavKit
import SwiftUI

struct ContentView: View {
    @State private var instance = Instance.default
    @State private var model: C3NavMapModel
    @State private var favorites = Favorites(instance: Instance.default.url)
    @AppStorage(OfflineSimulation.defaultsKey) private var simulatesOffline = false
    @AppStorage(PositioningSimulation.defaultsKey) private var simulatesPositioning = false
    @State private var positioning: ExplorerPositioning
    @State private var showsDebugInfo = true
    @State private var appearance = C3NavMapAppearance.automatic
    @State private var showsSearch = false
    @State private var showsOfflineMap = false
    /// A search result to select once the search sheet is gone.
    @State private var pendingSelection: Location?
    /// A category picked in search, to show once the search sheet is gone.
    @State private var pendingGroup: LocationGroup?
    /// Favorites picked in search, to show once the search sheet is gone.
    @State private var pendingFavorites: [Location]?
    @State private var routePreferences = RoutePreferences(instance: Instance.default.url)
    /// Which endpoint of the directions is being searched for.
    @State private var endpointSearch: C3NavDirections.EndpointRole?
    /// Which endpoint is picked by moving the map, while that's going on.
    @State private var choosingOnMap: C3NavDirections.EndpointRole?
    /// How far the bottom panel and the step cards cover the map.
    @State private var panelHeight: CGFloat = 0
    @State private var pagerBottom: CGFloat = 0
    @State private var panelDetent = PanelKind.details.defaultDetent
    /// Until when the route is framed again as the panel settles, e.g. after switching
    /// between the overview and step mode, which resizes the panel.
    @State private var reframesRouteUntil: Date?

    init() {
        let model = Self.makeModel(for: Instance.default)
        _model = State(initialValue: model)
        _positioning = State(initialValue: ExplorerPositioning(model: model, simulated: PositioningSimulation.isEnabled))
    }

    var body: some View {
        NavigationStack {
            C3NavMapView(model: model)
                .c3navMapAppearance(appearance)
                // The scale bar is in the bottom leading corner.
                .overlay(alignment: .topLeading) {
                    if showsDebugInfo {
                        DebugOverlay(model: model)
                            .padding()
                    }
                }
                .overlay(alignment: .bottom) {
                    if choosingOnMap == nil {
                        VStack(spacing: 8) {
                            if positioning.isLive {
                                LivePositionChip(positioning: positioning) {
                                    model.showUserPosition()
                                }
                            }
                            FilterBanner(model: model, favorites: favorites)
                        }
                        .padding(.bottom, 8)
                    }
                }
                // While following the route: the step cards, which the map follows.
                .overlay(alignment: .top) {
                    stepPager
                }
                // "Choose on Map": a pin in the middle, and buttons to set or cancel.
                .overlay {
                    chooseOnMapOverlay
                }
                .animation(.default, value: isInStepMode)
                // Search in a sheet, so the keyboard never moves or covers the map.
                .sheet(isPresented: $showsOfflineMap) {
                    NavigationStack {
                        C3NavOfflineMapView(offlineMap: model.offlineMap, venueName: instance.name)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Done") { showsOfflineMap = false }
                                }
                            }
                    }
                    #if os(macOS)
                    .frame(minWidth: 380, minHeight: 320)
                    #endif
                }
                .sheet(isPresented: $showsSearch, onDismiss: selectPendingSearchResult) {
                    LocationSearchSheet(model: model, favorites: favorites, instanceName: instance.name) { location in
                        pendingSelection = location
                        showsSearch = false
                    } showGroup: { group in
                        pendingGroup = group
                        showsSearch = false
                    } showFavorites: { locations in
                        pendingFavorites = locations
                        showsSearch = false
                    }
                }
                .sheet(item: $endpointSearch) { role in
                    EndpointSearchSheet(role: role, model: model, favorites: favorites, preferences: routePreferences) { endpoint in
                        pick(endpoint, as: role)
                        endpointSearch = nil
                    } chooseOnMap: {
                        // Right away, so the directions panel doesn't come back in between.
                        choosingOnMap = role
                        endpointSearch = nil
                    }
                }
                .locationDetails(isPresented: showsPanel, content: panel)
                .onChange(of: model.selectedLocationID) {
                    if model.selectedLocationID != nil {
                        model.revealSelectedLocation()
                    }
                }
                .onChange(of: panelKind) {
                    if let panelKind {
                        panelDetent = panelKind.defaultDetent
                    }
                    if panelKind == .directions || panelKind == .steps {
                        reframesRouteUntil = .now + 1
                    }
                }
                .onChange(of: showsPanel.wrappedValue) {
                    if !showsPanel.wrappedValue {
                        panelHeight = 0
                        updateContentInsets()
                    }
                }
                .alert("Position Unavailable", isPresented: Binding {
                    positioning.failure != nil
                } set: { isPresented in
                    if !isPresented { positioning.failure = nil }
                }) {
                    Button("OK") {}
                } message: {
                    Text(positioning.failure ?? "")
                }
                .navigationTitle(instance.name)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { toolbar }
        }
        .onChange(of: instance) {
            model = Self.makeModel(for: instance)
            positioning.reset(model: model, simulated: simulatesPositioning)
            model.userPosition = positioning.position
            favorites = Favorites(instance: instance.url)
            routePreferences = RoutePreferences(instance: instance.url)
            model.favoriteLocationIDs = favorites.ids
        }
        .onChange(of: favorites.ids, initial: true) {
            model.favoriteLocationIDs = favorites.ids
        }
        .onChange(of: simulatesOffline) {
            Task { await model.load() }
        }
        // The map shows the last position found, with its accuracy circle.
        .onChange(of: positioning.position) {
            model.userPosition = positioning.position
        }
        .onChange(of: simulatesPositioning) {
            positioning.reset(model: model, simulated: simulatesPositioning)
        }
        .onChange(of: model.manifest, initial: true) {
            PositioningSimulation.setArea(model.manifest.flatMap(PositioningSimulation.Area.init))
        }
    }
}

extension ContentView {
    /// What the bottom panel (an inspector on the Mac) shows, topmost first: a selected
    /// location, a dropped pin, or directions. Like in Maps, closing a location's details
    /// during directions goes back to the directions.
    enum PanelKind: Hashable {
        case details
        case pin
        case directions
        case steps

        var detents: Set<PresentationDetent> {
            switch self {
            case .details: [.height(230), .medium, .large]
            case .pin: [.height(260)]
            case .directions: [.height(320), .medium, .large]
            case .steps: [.height(110)]
            }
        }

        /// Up to which detent the map stays usable behind the sheet.
        var interactiveDetent: PresentationDetent {
            switch self {
            case .details, .directions: .medium
            case .pin, .steps: defaultDetent
            }
        }

        var defaultDetent: PresentationDetent {
            switch self {
            case .details: .height(230)
            case .pin: .height(260)
            case .directions: .height(320)
            case .steps: .height(110)
            }
        }
    }

    private var panelKind: PanelKind? {
        if model.selectedLocation != nil { return .details }
        if model.droppedPin != nil { return .pin }
        if let directions = model.directions {
            if case .step = directions.mode { return .steps }
            return .directions
        }
        return nil
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Search", systemImage: "magnifyingglass") {
                showsSearch = true
            }
            .keyboardShortcut("f")
        }
        ToolbarItem(placement: .navigation) {
            Button("Directions", systemImage: "arrow.triangle.turn.up.right.diamond") {
                model.selectedLocationID = nil
                model.startDirections(to: nil, options: routePreferences.options)
                endpointSearch = .destination
            }
            .keyboardShortcut("d")
        }
        ToolbarItemGroup {
            Button("Zoom Out", systemImage: "minus.magnifyingglass") {
                model.zoom(by: -1, animated: true)
            }
            .disabled(model.viewport.zoom <= model.minimumZoom)
            Button("Zoom In", systemImage: "plus.magnifyingglass") {
                model.zoom(by: 1, animated: true)
            }
            .disabled(model.viewport.zoom >= model.zoomRange.upperBound)
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Where Am I?", systemImage: "location") {
                Task {
                    if let position = await positioning.requestPosition() {
                        model.userPosition = position
                        model.showUserPosition()
                    }
                }
            }
            .disabled(positioning.isLocating || model.manifest == nil)
            .keyboardShortcut("l")
        }
        ToolbarItem(placement: .primaryAction) {
            Menu("Options", systemImage: "ellipsis.circle") {
                Picker("Instance", selection: $instance) {
                    ForEach(Instance.known) { instance in
                        Text(instance.name).tag(instance)
                    }
                }
                Picker("Map Appearance", selection: $appearance) {
                    Text("Automatic").tag(C3NavMapAppearance.automatic)
                    Text("Light").tag(C3NavMapAppearance.light)
                    Text("Dark").tag(C3NavMapAppearance.dark)
                }
                Button("Offline Map…", systemImage: "arrow.down.circle") {
                    showsOfflineMap = true
                }
                if let grid = model.grid {
                    Menu("Jump to Grid Square", systemImage: "scope") {
                        ForEach(grid.columnBands) { column in
                            Menu(column.label) {
                                ForEach(grid.rowBands) { row in
                                    let cell = MapSettings.Grid.Cell(column: column, row: row)
                                    Button(cell.name) {
                                        model.showsGrid = true
                                        model.show(cell)
                                    }
                                }
                            }
                        }
                    }
                    Toggle("Grid", systemImage: "squareshape.split.3x3", isOn: $model.showsGrid)
                }
                CategoryMenu(model: model)
                Toggle("Scale", systemImage: "ruler", isOn: $model.showsScale)
                Toggle("Markers", systemImage: "mappin.and.ellipse", isOn: $model.showsMarkers)
                Toggle("Marker Frames", systemImage: "rectangle.dashed", isOn: $model.showsMarkerFrames)
                Toggle("Debug Info", systemImage: "ladybug", isOn: $showsDebugInfo)
                Toggle("Simulate Offline", systemImage: "wifi.slash", isOn: $simulatesOffline)
                Picker("Position Source", systemImage: "location.magnifyingglass", selection: $positioning.source) {
                    Text("Beacons").tag(ExplorerPositioning.Source.beacons)
                    Text("GPS").tag(ExplorerPositioning.Source.gps)
                }
                .pickerStyle(.menu)
                #if !os(visionOS)
                if positioning.source == .gps {
                    Toggle("Use Wi-Fi", systemImage: "wifi", isOn: $positioning.usesWiFi)
                }
                #endif
                Toggle("Live Position", systemImage: "location.circle", isOn: $positioning.isLive)
                Toggle("Simulate Beacons", systemImage: "dot.radiowaves.left.and.right", isOn: $simulatesPositioning)
            }
        }
    }

    /// Whether other UI takes the panel's place.
    private var isPanelCovered: Bool {
        showsSearch || showsOfflineMap || endpointSearch != nil || choosingOnMap != nil
    }

    private var isInStepMode: Bool {
        panelKind == .steps
    }

    @ViewBuilder
    private var stepPager: some View {
        if let directions = model.directions, case .step = directions.mode {
            C3NavRouteStepPager(directions: directions)
                .frame(maxWidth: 600)
                .padding(.horizontal)
                .padding(.top, 8)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom in
                    pagerBottom = bottom
                    updateContentInsets()
                }
                .onDisappear {
                    pagerBottom = 0
                    updateContentInsets()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var chooseOnMapOverlay: some View {
        if let role = choosingOnMap {
            C3NavMapPointPicker(model: model, prompt: Text(role == .origin ? "Move the map to set the start" : "Move the map to set the destination"))
                .overlay(alignment: .bottom) {
                    HStack {
                        Button("Cancel") {
                            choosingOnMap = nil
                        }
                        .buttonStyle(.bordered)
                        Button(role == .origin ? "Set Start" : "Set Destination") {
                            if let point = model.centerPoint {
                                pick(.point(point), as: role)
                            }
                            choosingOnMap = nil
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.centerPoint == nil)
                    }
                    .controlSize(.large)
                    .padding()
                    .background(.regularMaterial, in: .capsule)
                    .padding(.bottom, 24)
                }
        }
    }

    /// Shown while there's something to show and no other sheet is up. Closing it closes
    /// what it shows.
    private var showsPanel: Binding<Bool> {
        Binding {
            panelKind != nil && !isPanelCovered
        } set: { isPresented in
            // Only closing it by hand closes what it shows, not hiding it for other UI.
            guard !isPresented, !isPanelCovered else { return }
            switch panelKind {
            case .details: model.selectedLocationID = nil
            case .pin: model.droppedPin = nil
            case .directions, .steps: model.endDirections()
            case nil: break
            }
        }
    }

    @ViewBuilder
    private func panel() -> some View {
        Group {
            if let location = model.selectedLocation {
                LocationDetailSheet(location: location, model: model, favorites: favorites) { linked in
                    if linked.kind == .level {
                        // Levels have no point to show; switch to them instead.
                        model.selectedLevelID = linked.id
                    } else {
                        model.select(linked)
                    }
                } startDirections: {
                    startDirections(to: location)
                }
            } else if let pin = model.droppedPin {
                DroppedPinSheet(pin: pin, model: model) { role in
                    use(pin, as: role)
                }
            } else if let directions = model.directions {
                DirectionsSheet(directions: directions, preferences: routePreferences) { role in
                    endpointSearch = role
                }
            }
        }
        #if os(iOS)
        .presentationDetents(panelKind?.detents ?? [.medium], selection: $panelDetent)
        // Keep the map usable behind the small and medium sheet.
        .presentationBackgroundInteraction(.enabled(upThrough: panelKind?.interactiveDetent ?? .medium))
        .interactiveDismissDisabled(isInStepMode)
        // Tell the map what the sheet covers, so the selection and route stay visible above it.
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height + proxy.safeAreaInsets.bottom
        } action: { height in
            // A dismissed sheet still reports its height while it slides away.
            guard showsPanel.wrappedValue else { return }
            panelHeight = height
            updateContentInsets()
        }
        #endif
    }

    /// Tells the map what the panel and the step cards cover. While following the route,
    /// the current step is framed again in what's left.
    private func updateContentInsets() {
        let insets = EdgeInsets(top: pagerBottom > 0 ? pagerBottom + 8 : 0, leading: 0, bottom: panelHeight, trailing: 0)
        guard insets != model.contentInsets else { return }
        model.setContentInsets(insets)
        guard let directions = model.directions else { return }
        if case .step = directions.mode {
            directions.frame()
        } else if let until = reframesRouteUntil, until > .now {
            directions.frame()
        }
    }

    // MARK: Directions

    /// Directions to a location, asking where from.
    private func startDirections(to location: Location) {
        model.selectedLocationID = nil
        model.startDirections(to: .location(location), options: routePreferences.options)
        endpointSearch = .origin
    }

    /// Directions from or to a dropped pin, or a new start or destination for the
    /// directions in progress.
    private func use(_ pin: DroppedPoint, as role: C3NavDirections.EndpointRole) {
        model.droppedPin = nil
        if model.directions != nil {
            pick(.point(pin), as: role)
        } else {
            model.startDirections(
                to: role == .destination ? .point(pin) : nil,
                from: role == .origin ? .point(pin) : nil,
                options: routePreferences.options
            )
            if role == .origin {
                routePreferences.addRecentOrigin(.point(pin))
            }
            endpointSearch = role == .origin ? .destination : .origin
        }
    }

    private func pick(_ endpoint: RouteEndpoint, as role: C3NavDirections.EndpointRole) {
        let directions = model.directions ?? model.startDirections(to: nil, options: routePreferences.options)
        directions.setEndpoint(endpoint, for: role)
        if role == .origin {
            routePreferences.addRecentOrigin(endpoint)
        }
    }

    private func selectPendingSearchResult() {
        if let group = pendingGroup {
            pendingGroup = nil
            model.selectedLocationID = nil
            model.show(group)
        }
        if let locations = pendingFavorites {
            pendingFavorites = nil
            model.selectedLocationID = nil
            model.show(locations)
        }
        guard let location = pendingSelection else { return }
        pendingSelection = nil
        model.select(location)
    }

    /// Requests can be failed on purpose, and positioning can be simulated.
    static func makeClient(for instance: Instance) -> C3NavClient {
        C3NavClient(baseURL: instance.url, credentials: instance.credentials, session: OfflineSimulation.session)
    }

    /// Map data is stored on disk (the default), and requests can be failed on purpose.
    static func makeModel(for instance: Instance) -> C3NavMapModel {
        let model = C3NavMapModel(client: makeClient(for: instance))
        model.allowsDroppingPins = true
        return model
    }
}

/// A c3nav deployment. Each event gets its own subdomain.
struct Instance: Identifiable, Hashable {
    let name: String
    let url: URL

    var id: URL { url }

    static let known = [
        Instance(name: "40C3", url: URL(string: "https://40c3.c3nav.de")!),
        Instance(name: "39C3", url: URL(string: "https://39c3.c3nav.de")!),
        Instance(name: "38C3", url: URL(string: "https://38c3.c3nav.de")!),
        Instance(name: "37C3", url: URL(string: "https://37c3.c3nav.de")!),
    ]

    static let `default` = known[0]

    /// HTTP Basic credentials for staging instances, from `Credentials.plist` next to this
    /// file. That file is gitignored: it maps hosts to dictionaries with `user` and
    /// `password`, e.g. `40c3.c3nav.de` → { user: …, password: … }.
    var credentials: C3NavClient.Credentials? {
        guard let host = url.host(), let entry = Self.storedCredentials[host],
              let user = entry["user"], let password = entry["password"]
        else { return nil }
        return C3NavClient.Credentials(user: user, password: password)
    }

    private static let storedCredentials: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "Credentials", withExtension: "plist"),
              let data = try? Data(contentsOf: url)
        else { return [:] }
        return (try? PropertyListDecoder().decode([String: [String: String]].self, from: data)) ?? [:]
    }()
}

/// Finds locations and categories on all levels. Picking a location selects it and moves
/// the map there; picking a category shows only its locations. Without a query, it lists
/// all categories.
private struct LocationSearchSheet: View {
    let model: C3NavMapModel
    let favorites: Favorites
    let instanceName: String
    let select: (Location) -> Void
    let showGroup: (LocationGroup) -> Void
    let showFavorites: ([Location]) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let results = model.searchLocations(query, limit: 50)
            let groups = query.isEmpty ? model.filterGroups : model.searchGroups(query, limit: 5)
            let favoriteLocations = query.isEmpty ? favorites.locations(in: model.locations) : []
            List {
                if !favoriteLocations.isEmpty {
                    Section {
                        ForEach(favoriteLocations) { location in
                            Button {
                                select(location)
                            } label: {
                                SearchResultRow(location: location, model: model)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        HStack {
                            Text("Favorites")
                            Spacer()
                            Button("Show on Map") {
                                showFavorites(favoriteLocations)
                            }
                            .font(.subheadline)
                        }
                    }
                }
                if !groups.isEmpty {
                    Section("Categories") {
                        ForEach(groups) { group in
                            Button {
                                showGroup(group)
                            } label: {
                                GroupRow(group: group, count: model.locations(in: group).count)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !results.isEmpty {
                    Section("Locations") {
                        ForEach(results) { location in
                            Button {
                                select(location)
                            } label: {
                                SearchResultRow(location: location, model: model)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .overlay {
                if !query.isEmpty && results.isEmpty && groups.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .searchable(text: $query, prompt: "Search \(instanceName)")
            .autocorrectionDisabled()
            .navigationTitle("Search")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 480)
        #endif
    }
}

/// A search result with the same icon as its pin on the map.
private struct SearchResultRow: View {
    let location: Location
    let model: C3NavMapModel

    var body: some View {
        HStack(spacing: 12) {
            C3NavLocationIcon(location: location, model: model, size: 30)
            VStack(alignment: .leading) {
                Text(location.title)
                Text(location.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A category with the icon its locations' pins have, and how many locations it has.
private struct GroupRow: View {
    let group: LocationGroup
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            C3NavLocationIcon(group: group, size: 30)
            Text(group.title)
            Spacer()
            Text(count, format: .number)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .contentShape(.rect)
    }
}

/// Hides and shows categories of locations on the map.
private struct CategoryMenu: View {
    let model: C3NavMapModel

    var body: some View {
        Menu("Categories", systemImage: "line.3.horizontal.decrease.circle") {
            Button("Show All") {
                model.locationFilter = .all
            }
            .disabled(model.locationFilter == .all)
            Divider()
            ForEach(model.filterGroups) { group in
                Toggle(group.title, isOn: Binding {
                    model.locationFilter.shows(group)
                } set: { isShown in
                    model.locationFilter = model.locationFilter.setting(group, shown: isShown)
                })
            }
        }
        #if !os(macOS)
        // Stays open, to switch several categories at once.
        .menuActionDismissBehavior(.disabled)
        #endif
    }
}

/// Says which categories are shown or hidden, with a button to show everything again.
private struct FilterBanner: View {
    let model: C3NavMapModel
    let favorites: Favorites

    var body: some View {
        if let text {
            Button {
                model.locationFilter = .all
            } label: {
                Label(text, systemImage: "xmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.plain)
            #if os(visionOS)
            .background(.regularMaterial, in: .capsule)
            #else
            .glassEffect(.regular.interactive(), in: .capsule)
            #endif
            .padding(.horizontal)
        }
    }

    private var text: String? {
        switch model.locationFilter {
        case .all:
            return nil
        case .only(let groupIDs, let locationIDs):
            var titles = model.filterGroups.filter { groupIDs.contains($0.id) }.map(\.title)
            if !locationIDs.isEmpty {
                titles.append(locationIDs.isSubset(of: favorites.ids) ? "Favorites" : "\(locationIDs.count) locations")
            }
            return titles.isEmpty ? "Showing nothing" : "Only \(titles.formatted(.list(type: .and)))"
        case .hiding(let groupIDs):
            return groupIDs.count == 1
                ? "Hiding \(model.filterGroups.first { groupIDs.contains($0.id) }?.title ?? "1 category")"
                : "Hiding \(groupIDs.count) categories"
        }
    }
}

/// Shows the raw viewport state while exploring the component.
private struct DebugOverlay: View {
    let model: C3NavMapModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("level \(model.selectedLevel?.title ?? "–")")
            Text("zoom \(model.viewport.zoom, format: .number.precision(.fractionLength(2))) (min \(model.minimumZoom, format: .number.precision(.fractionLength(2))))")
            Text("center \(model.viewport.center.x, format: .number.precision(.fractionLength(1))), \(model.viewport.center.y, format: .number.precision(.fractionLength(1)))")
            if let levelID = model.selectedLevelID {
                let zoom = model.viewport.zoom
                let candidates = model.markers(onLevel: levelID).filter { $0.isVisible(atZoom: zoom) }.count
                Text("markers \(model.markerPlacements(onLevel: levelID, atZoom: zoom).count) of \(candidates)")
            }
            if model.refreshError != nil {
                Text("offline: showing stored data")
            }
            if let location = model.selectedLocation {
                Text("selected \(location.title)")
                Text(location.subtitle)
            }
        }
        .font(.caption.monospaced())
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}

#Preview {
    ContentView()
}

private extension View {
    /// An inspector on the Mac, a sheet elsewhere (a bottom sheet on iPhone and iPad).
    @ViewBuilder
    func locationDetails<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(macOS)
        inspector(isPresented: isPresented) {
            content()
                .inspectorColumnWidth(min: 280, ideal: 340)
        }
        #else
        sheet(isPresented: isPresented, content: content)
        #endif
    }
}
