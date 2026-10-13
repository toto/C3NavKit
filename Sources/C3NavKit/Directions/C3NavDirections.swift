import C3NavCore
import Foundation
import Observation
import SwiftUI

/// Walking directions on a ``C3NavMapView``: where from, where to, how, and the route.
///
/// Start directions with ``C3NavMapModel/startDirections(to:from:options:)`` and end them
/// with ``C3NavMapModel/endDirections()``. The route is calculated as soon as both
/// endpoints are known, and again whenever they or the ``options`` change. The map draws
/// it and frames it: the whole route in the ``Mode/overview``, or one step at a time, like
/// walking directions in Maps.
@MainActor
@Observable
public final class C3NavDirections {
    public enum Phase {
        /// The origin or destination is missing.
        case needsEndpoints
        case calculating
        case found(Route)
        /// c3nav couldn't find a route, for this reason.
        case notFound(reason: String)
        case failed(any Error)
    }

    public enum Mode: Hashable, Sendable {
        /// The whole route.
        case overview
        /// One step, by ``RouteStep/index``.
        case step(Int)
    }

    public enum EndpointRole: Hashable, Sendable, Identifiable {
        case origin
        case destination

        public var id: Self { self }
    }

    public var origin: RouteEndpoint? {
        didSet { if origin != oldValue { calculate() } }
    }

    public var destination: RouteEndpoint? {
        didSet { if destination != oldValue { calculate() } }
    }

    /// How to route; changing them calculates the route again. Keep them in your app to
    /// use them for the next directions, per instance.
    public var options: RouteOptions {
        didSet { if options != oldValue { calculate() } }
    }

    public private(set) var phase: Phase = .needsEndpoints
    public private(set) var mode: Mode = .overview

    /// The instance's way types, e.g. to offer avoiding them; see ``C3NavRouteOptionsForm``.
    /// Loaded when directions start.
    public private(set) var wayTypes: [WayType] = []

    /// The map the directions are shown on.
    public unowned let model: C3NavMapModel

    @ObservationIgnored private var calculation: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    /// Whether to calculate once the map is loaded.
    @ObservationIgnored private var waitsForMap = false
    /// Whether the route still has to be framed, once the map is on screen.
    @ObservationIgnored private var needsFraming = false

    init(model: C3NavMapModel, origin: RouteEndpoint?, destination: RouteEndpoint?, options: RouteOptions) {
        self.model = model
        self.origin = origin
        self.destination = destination
        self.options = options
        Task { [weak self] in await self?.loadWayTypes() }
        calculate()
    }

    // MARK: - State

    /// The route, once found.
    public var route: Route? {
        if case .found(let route) = phase { route } else { nil }
    }

    /// The step shown in step mode.
    public var currentStep: RouteStep? {
        guard case .step(let index) = mode, let steps = route?.steps, steps.indices.contains(index) else { return nil }
        return steps[index]
    }

    /// The endpoint in a role.
    public func endpoint(_ role: EndpointRole) -> RouteEndpoint? {
        switch role {
        case .origin: origin
        case .destination: destination
        }
    }

    public func setEndpoint(_ endpoint: RouteEndpoint?, for role: EndpointRole) {
        switch role {
        case .origin: origin = endpoint
        case .destination: destination = endpoint
        }
    }

    /// Trades origin and destination, and calculates the route back.
    public func swapEndpoints() {
        let previousOrigin = origin
        withoutCalculating {
            origin = destination
            destination = previousOrigin
        }
        calculate()
    }

    /// Calculates the route again, e.g. after it failed.
    public func retry() {
        calculate()
    }

    /// The remaining distance from the start of the current step (or the whole route in
    /// the overview), in meters.
    public var remainingDistance: Double? {
        guard let route else { return nil }
        guard case .step(let index) = mode else { return route.distance }
        return route.steps.dropFirst(index).reduce(0) { $0 + $1.distance }
    }

    // MARK: - Overview and steps

    /// Starts step mode at the first step.
    public func start() {
        showStep(0)
    }

    /// Shows one step: its level, and its stretch of the route.
    public func showStep(_ index: Int, animated: Bool = true) {
        guard let steps = route?.steps, !steps.isEmpty else { return }
        mode = .step(min(max(index, 0), steps.count - 1))
        frame(animated: animated)
    }

    public func nextStep() {
        guard case .step(let index) = mode else { return start() }
        showStep(index + 1)
    }

    public func previousStep() {
        guard case .step(let index) = mode else { return }
        showStep(index - 1)
    }

    /// Shows the whole route again, on the origin's level.
    public func showOverview(animated: Bool = true) {
        mode = .overview
        frame(animated: animated)
    }

    /// Moves the map to what the current mode shows, e.g. after the person moved it away
    /// or your UI covering the map changed (see ``C3NavMapModel/setContentInsets(_:animated:)``).
    public func frame(animated: Bool = true) {
        guard let route else { return }
        guard model.viewSize.width > 0, model.viewSize.height > 0 else {
            needsFraming = true
            return
        }
        needsFraming = false
        if let step = currentStep {
            model.selectedLevelID = step.levelID
            // Short steps (like taking an elevator) aren't zoomed in on too closely.
            model.frame(framedBounds(of: step, in: route), padding: 64, maximumZoom: 4, animated: animated)
        } else if let levelID = route.segments.first?.levelID, let bounds = route.bounds(onLevel: levelID) {
            model.selectedLevelID = levelID
            model.frame(bounds, padding: 48, maximumZoom: 4, animated: animated)
        }
    }

    /// What to show for a step: its stretch, and for the start (which is just a point),
    /// the way ahead; for an arrival without a stretch, the way there.
    private func framedBounds(of step: RouteStep, in route: Route) -> MapRect {
        guard step.path.count <= 1 else { return step.bounds }
        let neighborIndex = step.kind == .start ? step.index + 1 : step.index - 1
        guard route.steps.indices.contains(neighborIndex) else { return step.bounds }
        let points = route.steps[neighborIndex].path.filter { $0.levelID == step.levelID }.map(\.point) + [step.point.point]
        return points.dropFirst().reduce(MapRect(min: points[0], max: points[0])) { $0.union(MapRect(min: $1, max: $1)) }
    }

    /// Shows the step that continues on the other side of a level change, or just that
    /// level in the overview.
    public func follow(_ change: LevelChange) {
        if case .step = mode {
            showStep(change.stepIndex)
        } else {
            model.selectedLevelID = change.toLevelID
        }
    }

    // MARK: - Calculating

    @ObservationIgnored private var isSuspended = false

    private func withoutCalculating(_ change: () -> Void) {
        isSuspended = true
        change()
        isSuspended = false
    }

    private func calculate() {
        guard !isSuspended else { return }
        calculation?.cancel()
        generation += 1
        let generation = generation
        mode = .overview

        guard let origin, let destination else {
            phase = .needsEndpoints
            return
        }
        phase = .calculating
        guard let manifest = model.manifest else {
            waitsForMap = true
            return
        }
        waitsForMap = false

        let router = model.router
        let options = options
        let mapVersion = model.mapVersion
        calculation = Task { [weak self] in
            let phase: Phase
            do {
                switch try await router.route(from: origin, to: destination, options: options, levels: manifest.levels, mapVersion: mapVersion) {
                case .found(let route): phase = .found(route)
                case .notFound(let reason): phase = .notFound(reason: reason)
                }
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error)
            }
            // A newer calculation replaces this one.
            guard let self, generation == self.generation else { return }
            self.phase = phase
            if case .found = phase {
                frame()
            }
        }
    }

    private func loadWayTypes() async {
        if let wayTypes = try? await model.router.wayTypes() {
            self.wayTypes = wayTypes
        }
    }

    /// Called by the model once the map is loaded or on screen.
    func mapDidChange() {
        if waitsForMap {
            calculate()
        } else if needsFraming {
            frame(animated: false)
        }
    }

    func cancel() {
        calculation?.cancel()
        generation += 1
    }
}
