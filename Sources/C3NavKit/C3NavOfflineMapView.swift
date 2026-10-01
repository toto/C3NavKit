import C3NavCore
import SwiftUI

/// A ready-made screen for downloading a venue for offline use: shows the state of an
/// ``OfflineMap`` and lets people download, update, cancel or delete it. Present it in a
/// sheet or push it onto a navigation stack.
///
/// ```swift
/// .sheet(isPresented: $showsOfflineMap) {
///     NavigationStack {
///         C3NavOfflineMapView(offlineMap: model.offlineMap, venueName: "39C3")
///     }
/// }
/// ```
///
/// Localized in English and German.
public struct C3NavOfflineMapView: View {
    let offlineMap: OfflineMap
    let venueName: String

    public init(offlineMap: OfflineMap, venueName: String) {
        self.offlineMap = offlineMap
        self.venueName = venueName
    }

    public var body: some View {
        Form {
            Section {
                status
            } footer: {
                Text("Downloads every level of the venue and all locations, so the map and search work without a connection. About 15–25 MB.", bundle: .module)
            }

            Section {
                if offlineMap.isDownloading {
                    Button(role: .cancel) {
                        offlineMap.cancel()
                    } label: {
                        Text("Cancel Download", bundle: .module)
                    }
                } else {
                    Button {
                        Task { await offlineMap.download() }
                    } label: {
                        Label {
                            offlineMap.info == nil ? Text("Download", bundle: .module) : Text("Update", bundle: .module)
                        } icon: {
                            Image(systemName: "arrow.down.circle")
                        }
                    }
                    if offlineMap.info != nil || (offlineMap.storedSize ?? 0) > 0 {
                        Button(role: .destructive) {
                            Task { await offlineMap.delete() }
                        } label: {
                            Label {
                                Text("Delete Stored Tiles", bundle: .module)
                            } icon: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Offline Map", bundle: .module))
    }

    @ViewBuilder
    private var status: some View {
        switch offlineMap.state {
        case .notDownloaded:
            LabeledContent {
                Text("Not downloaded", bundle: .module)
            } label: {
                Text(venueName)
            }
        case .downloading(let finished, let total):
            ProgressView(value: offlineMap.fractionCompleted) {
                Text("Downloading \(venueName)", bundle: .module)
            } currentValueLabel: {
                total > 0 ? Text("\(finished) of \(total) tiles", bundle: .module) : Text("Preparing…", bundle: .module)
            }
        case .downloaded:
            LabeledContent {
                offlineMap.isUpdateAvailable ? Text("Update available", bundle: .module) : Text("Up to date", bundle: .module)
            } label: {
                Text(venueName)
            }
        case .failed(let error):
            LabeledContent {
                Text(error.localizedDescription).foregroundStyle(.red)
            } label: {
                Text(venueName)
            }
        }
        if let info = offlineMap.info {
            LabeledContent {
                Text(info.date, format: .dateTime.day().month().year().hour().minute())
            } label: {
                Text("Downloaded", bundle: .module)
            }
            LabeledContent {
                Text(info.tileCount, format: .number)
            } label: {
                Text("Tiles", bundle: .module)
            }
        }
        if let size = offlineMap.storedSize {
            LabeledContent {
                Text(Int64(size), format: .byteCount(style: .file))
            } label: {
                Text("Stored", bundle: .module)
            }
        }
    }
}

#Preview {
    NavigationStack {
        C3NavOfflineMapView(
            offlineMap: C3NavMapModel(instance: URL(string: "https://39c3.c3nav.de")!, storage: .inMemory).offlineMap,
            venueName: "39C3"
        )
    }
}
