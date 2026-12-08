import C3NavCore
import SwiftUI

// Building blocks for walking directions, to compose in your own UI. See
// ``C3NavDirections`` for the state they show, and the C3NavExplorer example app for a
// complete flow.

// MARK: - Formatting

/// How C3NavKit's views write route durations and distances.
public enum RouteFormat {
    /// A walking time in whole minutes, rounded up, e.g. "3 min". At least a minute,
    /// unless the route has no length at all.
    public static func duration(_ duration: Duration, locale: Locale = .autoupdatingCurrent) -> String {
        let minutes = duration == .zero ? 0 : max(1, Int((Double(duration.components.seconds) / 60).rounded(.up)))
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale))
    }

    /// A walking distance in whole meters, e.g. "130 m": c3nav's instructions use meters
    /// too, whatever the locale.
    public static func distance(_ meters: Double, locale: Locale = .autoupdatingCurrent) -> String {
        Measurement(value: meters.rounded(), unit: UnitLength.meters).formatted(
            .measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))).locale(locale)
        )
    }
}

// MARK: - Icons

/// The symbol for a route instruction, in a circle: an arrow for walking on, stairs for
/// stairs, and so on. See ``RouteSymbols`` to change them.
public struct C3NavRouteStepIcon: View {
    let icon: String
    let size: CGFloat

    @Environment(\.c3navRouteSymbols) private var symbols

    public init(step: RouteStep, size: CGFloat = 32) {
        self.init(icon: step.icon, size: size)
    }

    /// - Parameter icon: c3nav's icon name; see ``RouteInstruction/icon``.
    public init(icon: String, size: CGFloat = 32) {
        self.icon = icon
        self.size = size
    }

    public var body: some View {
        let isArrival = icon == RouteInstruction.arrivalIcon
        Circle()
            .fill(isArrival ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
            .overlay {
                Image(systemName: symbols.symbolName(forIcon: icon))
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .overlay(alignment: .bottomTrailing) {
                if let direction = RouteSymbols.direction(ofIcon: icon) {
                    Image(systemName: direction == .up ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                        .font(.system(size: size * 0.38, weight: .bold))
                        .foregroundStyle(.white, .black.opacity(0.75))
                        .offset(x: size * 0.08, y: size * 0.08)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The icon of a route endpoint: the location's own, a pin for points, a location arrow for
/// the user position, or an empty circle while it's missing.
public struct C3NavRouteEndpointIcon: View {
    let endpoint: RouteEndpoint?
    let model: C3NavMapModel
    let size: CGFloat

    public init(endpoint: RouteEndpoint?, model: C3NavMapModel, size: CGFloat = 32) {
        self.endpoint = endpoint
        self.model = model
        self.size = size
    }

    public var body: some View {
        switch endpoint {
        case .location(let location):
            C3NavLocationIcon(location: location, model: model, size: size)
        case .point:
            Circle()
                .fill(.red)
                .overlay {
                    Image(systemName: "mappin")
                        .font(.system(size: size * 0.5, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
        case .userPosition:
            Circle()
                .fill(.tint)
                .overlay {
                    Image(systemName: "location.fill")
                        .font(.system(size: size * 0.45, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
        case nil:
            Circle()
                .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                .frame(width: size, height: size)
        }
    }
}

// MARK: - Endpoints

/// "From" and "To" with a button to swap them, like the top of Maps' directions. Tapping
/// an endpoint calls `edit`, to let people pick another one, e.g. in your search.
public struct C3NavRouteEndpointsHeader: View {
    let directions: C3NavDirections
    let edit: (C3NavDirections.EndpointRole) -> Void

    public init(directions: C3NavDirections, edit: @escaping (C3NavDirections.EndpointRole) -> Void) {
        self.directions = directions
        self.edit = edit
    }

    public var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                row(.origin)
                Divider().padding(.leading, 44)
                row(.destination)
            }
            Button {
                directions.swapEndpoints()
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(directions.origin == nil && directions.destination == nil)
            .accessibilityLabel(Text("Swap Start and Destination", bundle: .module))
        }
    }

    private func row(_ role: C3NavDirections.EndpointRole) -> some View {
        let endpoint = directions.endpoint(role)
        return Button {
            edit(role)
        } label: {
            HStack(spacing: 12) {
                C3NavRouteEndpointIcon(endpoint: endpoint, model: directions.model, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(role == .origin ? "From" : "To", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let endpoint {
                        Text(endpoint.title)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    } else {
                        Text(role == .origin ? "Choose Start" : "Choose Destination", bundle: .module)
                            .foregroundStyle(.tint)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Choose another place", bundle: .module))
    }
}

// MARK: - Summary

/// A route's walking time and distance, its options, and whether it's cached, with room
/// for an action such as a Go button.
public struct C3NavRouteSummary<Accessory: View>: View {
    let route: Route
    let accessory: Accessory

    public init(route: Route, @ViewBuilder accessory: () -> Accessory) {
        self.route = route
        self.accessory = accessory()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(RouteFormat.duration(route.duration))
                    .font(.title2.bold())
                Text(verbatim: "\(RouteFormat.distance(route.distance)) · \(route.optionsSummary)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if route.isCached {
                    Label {
                        Text("Saved route from \(route.computedAt, format: .relative(presentation: .named))", bundle: .module)
                    } icon: {
                        Image(systemName: "icloud.slash")
                    }
                    .font(.footnote)
                    .foregroundStyle(.orange)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            accessory
        }
    }
}

extension C3NavRouteSummary where Accessory == EmptyView {
    public init(route: Route) {
        self.init(route: route) { EmptyView() }
    }
}

// MARK: - Steps

/// A step for lists: its icon, instruction and distance.
public struct C3NavRouteStepRow: View {
    let step: RouteStep

    public init(step: RouteStep) {
        self.step = step
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            C3NavRouteStepIcon(step: step, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.text)
                    .fixedSize(horizontal: false, vertical: true)
                if step.distance >= 1 {
                    Text(RouteFormat.distance(step.distance))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A large card for one step, as shown while following the route.
public struct C3NavRouteStepCard: View {
    let step: RouteStep
    let count: Int

    public init(step: RouteStep, count: Int) {
        self.step = step
        self.count = count
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 14) {
            C3NavRouteStepIcon(step: step, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                if step.distance >= 1 {
                    Text(RouteFormat.distance(step.distance))
                        .font(.title2.bold())
                }
                Text(step.text)
                    .font(step.distance >= 1 ? .body : .title3.weight(.semibold))
                    .lineLimit(4)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text("Step \(step.index + 1) of \(count)", bundle: .module))
    }
}

/// Swipeable cards for the steps of the directions' route, bound to the step shown: swiping
/// shows another step, and showing a step elsewhere scrolls to its card. On the Mac and
/// Vision Pro, there are buttons and arrow keys for the previous and next step.
///
/// Show it in step mode (see ``C3NavDirections/Mode``), e.g. at the top of the map.
public struct C3NavRouteStepPager: View {
    let directions: C3NavDirections
    @State private var scrolledIndex: Int?
    @Environment(\.c3navOverlayMaterial) private var material

    public init(directions: C3NavDirections) {
        self.directions = directions
    }

    public var body: some View {
        if let route = directions.route {
            let current = currentIndex
            HStack(spacing: 4) {
                #if os(macOS) || os(visionOS)
                stepButton(systemImage: "chevron.left", label: Text("Previous Step", bundle: .module), disabled: current == 0) {
                    directions.previousStep()
                }
                #endif
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(route.steps) { step in
                            C3NavRouteStepCard(step: step, count: route.steps.count)
                                .containerRelativeFrame(.horizontal)
                                .id(step.index)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
                .scrollPosition(id: $scrolledIndex)
                // As tall as the cards, rather than all the room there is.
                .fixedSize(horizontal: false, vertical: true)
                #if os(macOS) || os(visionOS)
                stepButton(systemImage: "chevron.right", label: Text("Next Step", bundle: .module), disabled: current >= route.steps.count - 1) {
                    directions.nextStep()
                }
                #endif
            }
            .background(material, in: RoundedRectangle(cornerRadius: 20))
            .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
            .onAppear { scrolledIndex = current }
            // Swiped to another card: show that step.
            .onChange(of: scrolledIndex) {
                if let scrolledIndex, scrolledIndex != currentIndex {
                    directions.showStep(scrolledIndex)
                }
            }
            // Step shown elsewhere: scroll to its card.
            .onChange(of: directions.mode) {
                if scrolledIndex != currentIndex {
                    withAnimation { scrolledIndex = currentIndex }
                }
            }
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) {
                directions.previousStep()
                return .handled
            }
            .onKeyPress(.rightArrow) {
                directions.nextStep()
                return .handled
            }
        }
    }

    private var currentIndex: Int {
        if case .step(let index) = directions.mode { index } else { 0 }
    }

    private func stepButton(systemImage: String, label: Text, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .frame(width: 32, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(disabled)
        .accessibilityLabel(label)
        .padding(.horizontal, 4)
    }
}

// MARK: - Options

/// Form sections for route options: fastest or shortest, walking speed, and which way
/// types (stairs, escalators, elevators, …) to avoid.
///
/// Put it in a `Form`. Way types are shown once ``C3NavDirections/wayTypes`` are loaded;
/// a way type without a preference in `options` shows the instance's default, as applied
/// to `route`.
public struct C3NavRouteOptionsForm: View {
    @Binding var options: RouteOptions
    let wayTypes: [WayType]
    let appliedOptions: RouteOptions?

    public init(options: Binding<RouteOptions>, wayTypes: [WayType], appliedOptions: RouteOptions? = nil) {
        _options = options
        self.wayTypes = wayTypes
        self.appliedOptions = appliedOptions
    }

    /// Options for directions, bound to them.
    public init(directions: C3NavDirections) {
        self.init(
            options: Binding { directions.options } set: { directions.options = $0 },
            wayTypes: directions.wayTypes,
            appliedOptions: directions.route?.options
        )
    }

    public var body: some View {
        Section {
            Picker(selection: $options.mode) {
                Text("Fastest", bundle: .module).tag(RouteOptions.Mode.fastest)
                Text("Shortest", bundle: .module).tag(RouteOptions.Mode.shortest)
            } label: {
                Text("Route", bundle: .module)
            }
            Picker(selection: $options.walkSpeed) {
                Text("Slow", bundle: .module).tag(RouteOptions.WalkSpeed.slow)
                Text("Normal", bundle: .module).tag(RouteOptions.WalkSpeed.default)
                Text("Fast", bundle: .module).tag(RouteOptions.WalkSpeed.fast)
            } label: {
                Text("Walking Speed", bundle: .module)
            }
        }
        if !wayTypes.isEmpty {
            Section {
                ForEach(wayTypes) { wayType in
                    Toggle(isOn: avoids(wayType)) {
                        Text(wayType.title.prefix(1).localizedUppercase + wayType.title.dropFirst())
                    }
                }
            } header: {
                Text("Avoid", bundle: .module)
            }
        }
    }

    private func avoids(_ wayType: WayType) -> Binding<Bool> {
        Binding {
            let preference = options.wayTypes[wayType.id] ?? appliedOptions?.wayTypes[wayType.id] ?? .allow
            return preference != .allow
        } set: { avoid in
            options.wayTypes[wayType.id] = avoid ? .avoid : .allow
        }
    }
}

// MARK: - Status

/// What the directions show while there's no route: which endpoint is missing, progress,
/// why no route was found, or what went wrong, with a button to try again.
public struct C3NavRouteStatusView: View {
    let directions: C3NavDirections

    public init(directions: C3NavDirections) {
        self.directions = directions
    }

    public var body: some View {
        switch directions.phase {
        case .needsEndpoints:
            ContentUnavailableView {
                Label {
                    Text(directions.origin == nil ? "Choose a Start" : "Choose a Destination", bundle: .module)
                } icon: {
                    Image(systemName: "figure.walk")
                }
            } description: {
                Text("Directions are shown once both places are set.", bundle: .module)
            }
        case .calculating:
            ProgressView {
                Text("Finding Route…", bundle: .module)
            }
            .frame(maxWidth: .infinity)
            .padding()
        case .notFound(let reason):
            ContentUnavailableView {
                Label {
                    Text("No Route Found", bundle: .module)
                } icon: {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                }
            } description: {
                Text(reason)
            }
        case .failed(let error):
            ContentUnavailableView {
                Label {
                    Text("Directions Unavailable", bundle: .module)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
            } description: {
                Text(error.localizedDescription)
            } actions: {
                Button {
                    directions.retry()
                } label: {
                    Text("Try Again", bundle: .module)
                }
            }
        case .found:
            EmptyView()
        }
    }
}

// MARK: - Previews

private extension RouteStep {
    static func preview(_ index: Int, _ icon: String, _ text: String, distance: Double) -> RouteStep {
        let point = LevelPoint(levelID: 1, point: .zero)
        return RouteStep(index: index, kind: .instruction, instructions: [RouteInstruction(icon: icon, text: text)], point: point, path: [point], distance: distance, wayTypeID: nil)
    }

    static let previews = [
        preview(0, RouteInstruction.startIcon, "Start at Main Elevator 2.", distance: 0),
        preview(1, "more_vert", "Go to Staircase to Hall 1 Wardrobe Foyer.", distance: 24),
        preview(2, "stairs-up.svg", "Take the stairs upwards to Level 1.", distance: 11),
        preview(3, "elevator-down.svg", "Take the elevator downwards.", distance: 4),
        preview(4, RouteInstruction.arrivalIcon, "You have reached your destination.", distance: 0),
    ]
}

#Preview("Step rows") {
    List(RouteStep.previews) { step in
        C3NavRouteStepRow(step: step)
    }
}

#Preview("Step card") {
    C3NavRouteStepCard(step: RouteStep.previews[2], count: 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding()
}
