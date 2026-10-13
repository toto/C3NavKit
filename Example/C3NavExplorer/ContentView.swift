import C3NavKit
import SwiftUI

struct ContentView: View {
    @State private var instance = Instance.default
    @State private var model = makeModel(for: Instance.default)
    @State private var favorites = Favorites(instance: Instance.default.url)
    @AppStorage(OfflineSimulation.defaultsKey) private var simulatesOffline = false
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
                    FilterBanner(model: model, favorites: favorites)
                        .padding(.bottom, 8)
                }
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
                .locationDetails(isPresented: showsDetails, content: detailSheet)
                .onChange(of: model.selectedLocationID) {
                    if model.selectedLocationID == nil {
                        model.setContentInsets(EdgeInsets())
                    } else {
                        model.revealSelectedLocation()
                    }
                }
                .navigationTitle(instance.name)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button("Search", systemImage: "magnifyingglass") {
                            showsSearch = true
                        }
                        .keyboardShortcut("f")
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
                            Toggle("Favorites Only", systemImage: "star", isOn: showsFavoritesOnly)
                                .disabled(favorites.ids.isEmpty && !showsFavoritesOnly.wrappedValue)
                            Toggle("Scale", systemImage: "ruler", isOn: $model.showsScale)
                            Toggle("Markers", systemImage: "mappin.and.ellipse", isOn: $model.showsMarkers)
                            Toggle("Marker Frames", systemImage: "rectangle.dashed", isOn: $model.showsMarkerFrames)
                            Toggle("Debug Info", systemImage: "ladybug", isOn: $showsDebugInfo)
                            Toggle("Simulate Offline", systemImage: "wifi.slash", isOn: $simulatesOffline)
                        }
                    }
                }
        }
        .onChange(of: instance) {
            model = Self.makeModel(for: instance)
            favorites = Favorites(instance: instance.url)
            model.favoriteLocationIDs = favorites.ids
        }
        .onChange(of: favorites.ids, initial: true) { oldIDs, newIDs in
            model.favoriteLocationIDs = newIDs
            // Keep showing only favorites as they change.
            if model.locationFilter == .only(locationIDs: oldIDs) {
                model.locationFilter = .only(locationIDs: newIDs)
            }
        }
        .onChange(of: simulatesOffline) {
            Task { await model.load() }
        }
    }
}

extension ContentView {
    /// Whether the map shows only the favorites, without moving it like "Show on Map".
    private var showsFavoritesOnly: Binding<Bool> {
        Binding {
            model.locationFilter == .only(locationIDs: favorites.ids)
        } set: { isOn in
            model.locationFilter = isOn ? .only(locationIDs: favorites.ids) : .all
        }
    }

    /// Shown while a location is selected and no other sheet is up; closing deselects.
    private var showsDetails: Binding<Bool> {
        Binding {
            model.selectedLocation != nil && !showsSearch && !showsOfflineMap
        } set: { isPresented in
            if !isPresented {
                model.selectedLocationID = nil
            }
        }
    }

    @ViewBuilder
    private func detailSheet() -> some View {
        if let location = model.selectedLocation {
            LocationDetailSheet(location: location, model: model, favorites: favorites) { linked in
                if linked.kind == .level {
                    // Levels have no point to show; switch to them instead.
                    model.selectedLevelID = linked.id
                } else {
                    model.select(linked)
                }
            }
            #if os(iOS)
            .presentationDetents([.height(230), .medium, .large])
            // Keep the map usable behind the small and medium sheet.
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            // Tell the map what the sheet covers, so the selection stays visible above it.
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height + proxy.safeAreaInsets.bottom
            } action: { height in
                model.setContentInsets(EdgeInsets(top: 0, leading: 0, bottom: height, trailing: 0))
            }
            #endif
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

    /// Map data is stored on disk (the default), and requests can be failed on purpose.
    static func makeModel(for instance: Instance) -> C3NavMapModel {
        C3NavMapModel(client: C3NavClient(baseURL: instance.url, session: OfflineSimulation.session))
    }
}

/// A c3nav deployment. Each event gets its own subdomain.
struct Instance: Identifiable, Hashable {
    let name: String
    let url: URL

    var id: URL { url }

    static let known = [
        Instance(name: "39C3", url: URL(string: "https://39c3.c3nav.de")!),
        Instance(name: "38C3", url: URL(string: "https://38c3.c3nav.de")!),
        Instance(name: "37C3", url: URL(string: "https://37c3.c3nav.de")!),
    ]

    static let `default` = known[0]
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
            .glassEffect(.regular.interactive(), in: .capsule)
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
