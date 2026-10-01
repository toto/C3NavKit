import C3NavKit
import SwiftUI

/// Shows an offline map's state and lets you download, update or delete it.
struct OfflineMapView: View {
    let offlineMap: OfflineMap
    let instanceName: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    status
                } footer: {
                    Text("Downloads every level of the venue and all locations, so the map and search work without a connection. About 15–25 MB.")
                }

                Section {
                    if offlineMap.isDownloading {
                        Button("Cancel Download", role: .cancel) {
                            offlineMap.cancel()
                        }
                    } else {
                        Button(offlineMap.info == nil ? "Download" : "Update", systemImage: "arrow.down.circle") {
                            Task { await offlineMap.download() }
                        }
                        if offlineMap.info != nil || (offlineMap.storedSize ?? 0) > 0 {
                            Button("Delete Stored Tiles", systemImage: "trash", role: .destructive) {
                                Task { await offlineMap.delete() }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Offline Map")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 320)
        #endif
    }

    @ViewBuilder
    private var status: some View {
        switch offlineMap.state {
        case .notDownloaded:
            LabeledContent(instanceName, value: "Not downloaded")
        case .downloading(let finished, let total):
            VStack(alignment: .leading) {
                ProgressView(value: offlineMap.fractionCompleted) {
                    Text("Downloading \(instanceName)")
                } currentValueLabel: {
                    Text(total > 0 ? "\(finished) of \(total) tiles" : "Preparing…")
                }
            }
        case .downloaded:
            LabeledContent(instanceName, value: offlineMap.isUpdateAvailable ? "Update available" : "Up to date")
        case .failed(let error):
            LabeledContent(instanceName) {
                Text(error.localizedDescription).foregroundStyle(.red)
            }
        }
        if let info = offlineMap.info {
            LabeledContent("Downloaded", value: info.date.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("Tiles", value: info.tileCount.formatted())
        }
        if let size = offlineMap.storedSize {
            LabeledContent("Stored", value: size.formatted(.byteCount(style: .file)))
        }
    }
}
