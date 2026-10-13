import C3NavKit
import SwiftUI

/// Walking directions, composed from C3NavKit's building blocks like Maps does it: where
/// from and to, then the route with a Go button and its steps. In step mode (after Go),
/// just the remaining distance and End; the step cards are shown on the map.
struct DirectionsSheet: View {
    let directions: C3NavDirections
    let preferences: RoutePreferences
    /// Lets the person pick another start or destination.
    let editEndpoint: (C3NavDirections.EndpointRole) -> Void

    @State private var showsOptions = false

    var body: some View {
        if case .step = directions.mode {
            StepModeBar(directions: directions)
        } else {
            overview
        }
    }

    private var overview: some View {
        NavigationStack {
            List {
                Section {
                    C3NavRouteEndpointsHeader(directions: directions, edit: editEndpoint)
                }
                if let route = directions.route {
                    Section {
                        C3NavRouteSummary(route: route) {
                            Button {
                                directions.start()
                            } label: {
                                Text("Go")
                                    .font(.headline)
                                    .frame(minWidth: 64)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        }
                    }
                    Section("Steps") {
                        ForEach(route.steps) { step in
                            Button {
                                directions.showStep(step.index)
                            } label: {
                                C3NavRouteStepRow(step: step)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    Section {
                        C3NavRouteStatusView(directions: directions)
                    }
                }
            }
            .navigationTitle("Directions")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        directions.model.endDirections()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Route Options", systemImage: "slider.horizontal.3") {
                        showsOptions = true
                    }
                }
            }
            .sheet(isPresented: $showsOptions) {
                RouteOptionsSheet(directions: directions)
            }
        }
        // Keep the options for the next directions on this instance.
        .onChange(of: directions.options) {
            preferences.options = directions.options
        }
        .onChange(of: directions.wayTypes) {
            preferences.restrict(to: directions.wayTypes)
        }
    }
}

/// While following the route: how far is left, and End to go back to the overview.
private struct StepModeBar: View {
    let directions: C3NavDirections

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                if let route = directions.route {
                    Text(directions.destination?.title ?? route.destinationTitle)
                        .font(.headline)
                        .lineLimit(1)
                    if let remaining = directions.remainingDistance {
                        Text("\(RouteFormat.distance(remaining)) to go")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Button {
                directions.showOverview()
            } label: {
                Text("End")
                    .font(.headline)
                    .frame(minWidth: 64)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
        }
        .padding()
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Fastest or shortest, walking speed, and what to avoid.
private struct RouteOptionsSheet: View {
    let directions: C3NavDirections
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                C3NavRouteOptionsForm(directions: directions)
            }
            #if os(macOS)
            .formStyle(.grouped)
            #endif
            .navigationTitle("Route Options")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 360)
        #endif
    }
}

/// A pin the person dropped by long-pressing the map: where it is, and directions from or
/// to it.
struct DroppedPinSheet: View {
    let pin: DroppedPoint
    let model: C3NavMapModel
    let directions: (C3NavDirections.EndpointRole) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        C3NavRouteEndpointIcon(endpoint: .point(pin), model: model, size: 44)
                        VStack(alignment: .leading) {
                            Text(pin.title)
                                .font(.title3.bold())
                            Text(pin.subtitle)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button {
                            directions(.destination)
                        } label: {
                            Label("Directions", systemImage: "figure.walk")
                        }
                        .buttonStyle(.borderedProminent)
                        Button {
                            directions(.origin)
                        } label: {
                            Label("From Here", systemImage: "figure.walk.departure")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        model.droppedPin = nil
                    }
                }
            }
        }
    }
}

/// Picks a start or destination: a point on the map, a dropped pin, a recent start,
/// a favorite, or a search result.
struct EndpointSearchSheet: View {
    let role: C3NavDirections.EndpointRole
    let model: C3NavMapModel
    let favorites: Favorites
    let preferences: RoutePreferences
    let pick: (RouteEndpoint) -> Void
    let chooseOnMap: () -> Void

    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let results = model.searchLocations(query, limit: 50)
            List {
                if query.isEmpty {
                    Section {
                        Button(action: chooseOnMap) {
                            Label("Choose on Map", systemImage: "mappin.and.ellipse")
                        }
                        if let pin = model.droppedPin {
                            endpointButton(.point(pin), subtitle: pin.subtitle)
                        }
                    }
                    let recents = role == .origin ? preferences.recentOrigins(in: model.locations) : []
                    if !recents.isEmpty {
                        Section("Recent Starts") {
                            ForEach(recents, id: \.self) { endpoint in
                                endpointButton(endpoint, subtitle: subtitle(of: endpoint))
                            }
                        }
                    }
                    let favoriteLocations = favorites.locations(in: model.locations)
                    if !favoriteLocations.isEmpty {
                        Section("Favorites") {
                            ForEach(favoriteLocations) { location in
                                endpointButton(.location(location), subtitle: location.subtitle)
                            }
                        }
                    }
                } else {
                    ForEach(results) { location in
                        endpointButton(.location(location), subtitle: location.subtitle)
                    }
                }
            }
            .overlay {
                if !query.isEmpty && results.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .searchable(text: $query, prompt: role == .origin ? "Search for a start" : "Search for a destination")
            .autocorrectionDisabled()
            .navigationTitle(role == .origin ? "Choose Start" : "Choose Destination")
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

    private func endpointButton(_ endpoint: RouteEndpoint, subtitle: String) -> some View {
        Button {
            pick(endpoint)
        } label: {
            HStack(spacing: 12) {
                C3NavRouteEndpointIcon(endpoint: endpoint, model: model, size: 30)
                VStack(alignment: .leading) {
                    Text(endpoint.title)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func subtitle(of endpoint: RouteEndpoint) -> String {
        switch endpoint {
        case .location(let location): location.subtitle
        case .point(let point): point.subtitle
        }
    }
}
