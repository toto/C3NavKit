import C3NavKit
import C3NavMap
import SwiftUI

struct ContentView: View {
    @State private var instance = Instance.default
    @State private var model = C3NavMapModel(instance: Instance.default.url)
    @State private var showsDebugInfo = true

    var body: some View {
        NavigationStack {
            C3NavMapView(model: model)
                .overlay(alignment: .bottomLeading) {
                    if showsDebugInfo {
                        DebugOverlay(model: model)
                            .padding()
                    }
                }
                .navigationTitle(instance.name)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItemGroup {
                        Button("Zoom Out", systemImage: "minus.magnifyingglass") {
                            withAnimation { model.zoom(by: -1) }
                        }
                        .disabled(model.viewport.zoom <= model.minimumZoom)
                        Button("Zoom In", systemImage: "plus.magnifyingglass") {
                            withAnimation { model.zoom(by: 1) }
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
                            Toggle("Markers", systemImage: "mappin.and.ellipse", isOn: $model.showsMarkers)
                            Toggle("Marker Frames", systemImage: "rectangle.dashed", isOn: $model.showsMarkerFrames)
                            Toggle("Debug Info", systemImage: "ladybug", isOn: $showsDebugInfo)
                        }
                    }
                }
        }
        .onChange(of: instance) {
            model = C3NavMapModel(instance: instance.url)
        }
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
