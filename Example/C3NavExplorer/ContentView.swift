import C3NavKit
import SwiftUI

struct ContentView: View {
    @State private var instance = Instance.default
    @State private var model = makeModel(for: Instance.default)
    @AppStorage(OfflineSimulation.defaultsKey) private var simulatesOffline = false
    @State private var showsDebugInfo = true
    @State private var showsSearch = false
    @State private var showsOfflineMap = false

    var body: some View {
        NavigationStack {
            C3NavMapView(model: model)
                .overlay(alignment: .bottomLeading) {
                    if showsDebugInfo {
                        DebugOverlay(model: model)
                            .padding()
                    }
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
                .sheet(isPresented: $showsSearch) {
                    LocationSearchSheet(model: model, instanceName: instance.name)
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
                            Button("Offline Map…", systemImage: "arrow.down.circle") {
                                showsOfflineMap = true
                            }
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
        }
        .onChange(of: simulatesOffline) {
            Task { await model.load() }
        }
    }
}

extension ContentView {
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

/// Finds locations on all levels; picking one selects it and moves the map there.
private struct LocationSearchSheet: View {
    let model: C3NavMapModel
    let instanceName: String
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let results = model.searchLocations(query, limit: 50)
            List(results) { location in
                Button {
                    model.select(location)
                    dismiss()
                } label: {
                    SearchResultRow(location: location)
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if !query.isEmpty && results.isEmpty {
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

/// A search result with the same icon as its marker.
private struct SearchResultRow: View {
    let location: Location

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(location.title)
                Text(location.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: MarkerStyle.standardSymbolName(forIcon: location.icon))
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
