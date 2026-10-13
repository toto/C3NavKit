import C3NavKit
import SwiftUI

/// A detail view for the selected location, composed from C3NavKit's building blocks:
/// header, share link, external link and all (non-technical) details.
struct LocationDetailSheet: View {
    let location: Location
    let model: C3NavMapModel
    let favorites: Favorites
    /// Selects a location linked from the details, e.g. the space an area is in.
    let select: (Location) -> Void
    /// Starts walking directions to the location.
    let startDirections: () -> Void

    @State private var details: LocationDetails?
    @State private var error: (any Error)?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    C3NavLocationHeader(location: location, model: model)
                    Button(action: startDirections) {
                        Label("Directions", systemImage: "figure.walk")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    HStack {
                        let isFavorite = favorites.contains(location)
                        Button {
                            favorites.toggle(location)
                        } label: {
                            Label(isFavorite ? "Unfavorite" : "Favorite", systemImage: isFavorite ? "star.fill" : "star")
                        }
                        C3NavLocationShareLink(location: location, model: model)
                        if let link = details?.externalLink {
                            Link(destination: link.url) {
                                Label(link.title, systemImage: "safari")
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                }

                Section("Details") {
                    if let details {
                        C3NavLocationDetailRows(details: details) { reference in
                            if let linked = model.locations?.location(id: reference.id) {
                                select(linked)
                            }
                        }
                    } else if let error {
                        Text(error.localizedDescription)
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        model.selectedLocationID = nil
                    }
                }
            }
        }
        .task(id: location.id) {
            // Stored details right away, then fresh ones.
            details = await model.storedDetails(for: location)
            error = nil
            do {
                details = try await model.details(for: location)
            } catch {
                if details == nil {
                    self.error = error
                }
            }
        }
    }
}
