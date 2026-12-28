import C3NavCore
import CoreLocation
import Foundation
import Observation

/// Finds the device's position with GPS and the system's other location sources, on
/// instances that say how their map relates to the real world
/// (``C3NavMapModel/projection``). Once, like "Where am I?", or continuously.
///
/// Optional: nothing in C3NavKit asks for location access unless you call
/// ``requestPosition(timeout:)`` or ``start()``. It needs
/// `NSLocationWhenInUseUsageDescription` in your Info.plist and works while your app is in
/// the foreground. Coordinates are converted on the device and never sent to c3nav.
///
/// ```swift
/// @State private var positioning = C3NavGPSPositioning(model: model)
///
/// // Once: waits for a good position, and stops.
/// model.userPosition = try await positioning.requestPosition()
///
/// // Or continuously, until stopped.
/// positioning.start()
/// // positioning.position: where the device is
/// positioning.stop()
/// ```
///
/// GPS is meant for outdoors: inside, it can be off by tens of meters, which
/// ``C3NavPosition/precision`` tells. It can't tell levels apart either, so positions are on
/// the level the map shows, and ``C3NavPosition/isLevelAssumed``.
@MainActor
@Observable
public final class C3NavGPSPositioning {
    public enum State: Hashable, Sendable {
        /// Not looking for the position.
        case stopped
        /// Waiting for people to allow location access.
        case waitingForAuthorization
        /// Location access is denied or restricted.
        case denied
        /// People allowed approximate location only, which is off by kilometers.
        case reducedAccuracy
        /// The instance doesn't say how to convert GPS coordinates to its map's.
        case unavailable
        /// Looking for the position for a ``requestPosition(timeout:)``.
        case locating
        /// Following the position, until ``stop()``.
        case running
    }

    /// Why there's no position.
    public enum Failure: Error, Hashable, Sendable, LocalizedError {
        case locationAccessDenied
        /// People allowed approximate location only, and didn't allow precise location
        /// when asked (with ``C3NavGPSPositioning/fullAccuracyPurposeKey``).
        case preciseLocationOff
        /// The instance has no projection, or the map isn't loaded.
        case unavailable
        /// The device is somewhere else.
        case outsideMap
        /// There was no position, or none better than
        /// ``C3NavGPSPositioning/maximumPrecision``.
        case noPosition

        public var errorDescription: String? {
            switch self {
            case .locationAccessDenied: String(localized: "Location access is off. Allow it in Settings to find your position.", bundle: .module)
            case .preciseLocationOff: String(localized: "Precise location is off. Turn it on in Settings to find your position.", bundle: .module)
            case .unavailable: String(localized: "GPS isn't available for this map.", bundle: .module)
            case .outsideMap: String(localized: "You're outside the area of this map.", bundle: .module)
            case .noPosition: String(localized: "Your position couldn't be determined.", bundle: .module)
            }
        }
    }

    public let model: C3NavMapModel
    /// Positions that may be off by more than this, in meters, are ignored.
    public var maximumPrecision: Double = 100
    /// ``requestPosition(timeout:)`` stops looking for a better position once it's off by at
    /// most this, in meters.
    public var desiredPrecision: Double = 15
    /// How long a position is kept without a newer one, unless the device isn't moving.
    public var positionLifetime: Duration = .seconds(60)
    /// A key of your Info.plist's `NSLocationTemporaryUsageDescriptionDictionary`, to ask
    /// for precise location for the app session when people allowed approximate location
    /// only. Without it, positioning fails with ``Failure/preciseLocationOff`` then.
    /// macOS doesn't have this.
    public var fullAccuracyPurposeKey: String?

    public private(set) var state: State = .stopped
    /// Why there's no current position while running, e.g. ``Failure/outsideMap``. `nil`
    /// while waiting for the first one.
    public private(set) var failure: Failure?
    /// When ``position`` was determined.
    public var positionDate: Date? { fix?.date }

    /// Where the device is, on the level the map shows, or `nil` if that's unknown. Changes
    /// with the map's level too. Kept after a ``requestPosition(timeout:)``; cleared by
    /// ``stop()``.
    public var position: C3NavPosition? {
        fix.flatMap(makePosition)
    }

    /// A position on the map, without a level.
    private struct Fix {
        var point: MapPoint
        var precision: Double
        var date: Date
    }

    private var fix: Fix?
    @ObservationIgnored private let makeUpdates: @MainActor (_ fullAccuracyPurposeKey: String?) -> AsyncStream<GPSUpdate>
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var pendingRequests = 0

    /// - Parameter model: The map to find positions on.
    public convenience init(model: C3NavMapModel) {
        self.init(model: model, updates: CoreLocationUpdates.stream)
    }

    init(model: C3NavMapModel, updates: @escaping @MainActor (_ fullAccuracyPurposeKey: String?) -> AsyncStream<GPSUpdate>) {
        self.model = model
        makeUpdates = updates
    }

    /// Whether positions can be found on the map: it's loaded, and has a projection. Hide or
    /// disable your UI for GPS otherwise.
    public var isAvailable: Bool {
        model.projection != nil && model.manifest != nil
    }

    // MARK: - Once

    /// Finds the position once: asks for location access if people weren't asked yet, and
    /// waits for a position as good as ``desiredPrecision``, or takes the best one after
    /// `timeout`. While running (``start()``), returns the current position if there is one.
    ///
    /// Also updates ``position``.
    ///
    /// - Parameter timeout: How long to look, not counting the time people take to answer
    ///   the location access prompt.
    /// - Throws: ``Failure``, or the client's errors if the projection couldn't be loaded.
    public func requestPosition(timeout: Duration = .seconds(10)) async throws -> C3NavPosition {
        if state == .running, let position {
            return position
        }
        pendingRequests += 1
        defer {
            pendingRequests -= 1
            if pendingRequests == 0, loop == nil, state == .locating || state == .waitingForAuthorization {
                state = .stopped
            }
        }
        setRequestState(.locating)
        do {
            let projection = try await loadedProjection()
            let best = try await bestFix(projection: projection, timeout: timeout)
            // The map may have changed meanwhile, but it's still loaded.
            guard let position = makePosition(best) else { throw Failure.unavailable }
            setFix(best)
            return position
        } catch let failure as Failure {
            switch failure {
            case .locationAccessDenied: setRequestState(.denied)
            case .preciseLocationOff: setRequestState(.reducedAccuracy)
            case .unavailable: setRequestState(.unavailable)
            case .outsideMap, .noPosition: break
            }
            throw failure
        }
    }

    /// Changes the state for a request, unless it's about ``start()``.
    private func setRequestState(_ newState: State) {
        if loop == nil {
            state = newState
        }
    }

    private enum ScanEvent: Sendable {
        case update(GPSUpdate)
        case timeout
        case ended
    }

    private func bestFix(projection: MapProjection, timeout: Duration) async throws -> Fix {
        let (events, continuation) = AsyncStream.makeStream(of: ScanEvent.self)
        let updates = makeUpdates(fullAccuracyPurposeKey)
        let forwarding = Task {
            for await update in updates {
                continuation.yield(.update(update))
            }
            continuation.yield(.ended)
        }
        var timer: Task<Void, Never>?
        defer {
            forwarding.cancel()
            timer?.cancel()
        }

        var best: Fix?
        var last = Failure.noPosition
        var hasAskedForAccess = false
        scan: for await event in events {
            guard case .update(let update) = event else { break scan }
            if update.authorization == .notDetermined {
                hasAskedForAccess = true
                setRequestState(.waitingForAuthorization)
                timer?.cancel()
                timer = nil
                continue
            }
            if update.authorization == .denied {
                throw Failure.locationAccessDenied
            }
            if update.authorization == .reducedAccuracy {
                last = .preciseLocationOff
                // With a purpose key, people are about to be asked for precise location.
                if fullAccuracyPurposeKey == nil || hasAskedForAccess { throw last }
            } else {
                setRequestState(.locating)
                if last == .preciseLocationOff { last = .noPosition }
            }
            if timer == nil {
                timer = Task {
                    guard (try? await Task.sleep(for: timeout)) != nil else { return }
                    continuation.yield(.timeout)
                }
            }
            guard update.authorization == .authorized else { continue }
            switch evaluate(update, projection: projection) {
            case .success(let fix):
                if best.map({ fix.precision <= $0.precision }) ?? true {
                    best = fix
                }
                if fix.precision <= desiredPrecision { break scan }
            case .failure(.outsideMap):
                // A better position may turn out to be on the map.
                last = .outsideMap
                if let precision = update.location?.precision, precision <= desiredPrecision {
                    best = nil
                    break scan
                }
            case .failure, nil:
                break
            }
        }
        try Task.checkCancellation()
        guard let best else { throw last }
        return best
    }

    // MARK: - Continuously

    /// Starts following the position, first asking for location access if people weren't
    /// asked yet, until ``stop()``.
    public func start() {
        guard loop == nil else { return }
        failure = nil
        state = .running
        loop = Task { [weak self] in
            await self?.prepareLoop()
            guard !Task.isCancelled, let updates = self?.loopUpdates() else { return }
            for await update in updates {
                guard !Task.isCancelled, let self else { return }
                handle(update)
            }
        }
    }

    /// Stops following the position, and forgets it.
    public func stop() {
        loop?.cancel()
        loop = nil
        expiry?.cancel()
        expiry = nil
        fix = nil
        failure = nil
        // Position requests keep going.
        state = pendingRequests > 0 ? .locating : .stopped
    }

    /// Waits for the map and its projection, which may still be loading, also while offline.
    private func prepareLoop() async {
        while !Task.isCancelled {
            guard model.manifest != nil else {
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            do {
                if try await knownProjection() == nil {
                    guard !Task.isCancelled else { return }
                    // Known not to have one.
                    state = .unavailable
                    failure = .unavailable
                }
                return
            } catch {
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func loopUpdates() -> AsyncStream<GPSUpdate>? {
        state == .unavailable ? nil : makeUpdates(fullAccuracyPurposeKey)
    }

    private func handle(_ update: GPSUpdate) {
        switch update.authorization {
        case .notDetermined:
            state = .waitingForAuthorization
            return
        case .denied:
            state = .denied
            clearFix(.locationAccessDenied)
            return
        case .reducedAccuracy:
            state = .reducedAccuracy
            clearFix(.preciseLocationOff)
            return
        case .authorized:
            state = .running
            if failure == .locationAccessDenied || failure == .preciseLocationOff { failure = nil }
        }
        guard let projection = model.projection else { return }
        switch evaluate(update, projection: projection) {
        case .success(let fix): setFix(fix)
        case .failure(.outsideMap): clearFix(.outsideMap)
        case .failure(let newFailure):
            // The last position is kept for a while.
            if fix == nil { failure = newFailure }
        case nil: break
        }
        if update.isStationary {
            // No more updates come until the device moves.
            expiry?.cancel()
            expiry = nil
        }
    }

    // MARK: - Positions

    /// The map's projection, loading it if it isn't yet.
    private func knownProjection() async throws -> MapProjection? {
        if let projection = model.projection {
            return projection
        }
        return try await model.loadProjection()
    }

    private func loadedProjection() async throws -> MapProjection {
        guard let projection = try await knownProjection(), model.manifest != nil else {
            throw Failure.unavailable
        }
        return projection
    }

    /// Converts an update's location, if it's good enough and on the map. `nil` without one.
    private func evaluate(_ update: GPSUpdate, projection: MapProjection) -> Result<Fix, Failure>? {
        guard let location = update.location else {
            return update.isUnavailable ? .failure(.noPosition) : nil
        }
        // The first location can be an old one.
        guard location.precision >= 0, location.precision <= maximumPrecision,
              Date.now.timeIntervalSince(location.date) < 30
        else { return .failure(.noPosition) }
        guard let bounds = model.manifest?.bounds else { return nil }
        guard let point = projection.mapPoint(latitude: location.latitude, longitude: location.longitude),
              (bounds.minX...bounds.maxX).contains(point.x), (bounds.minY...bounds.maxY).contains(point.y)
        else { return .failure(.outsideMap) }
        return .success(Fix(point: point, precision: location.precision, date: location.date))
    }

    private func setFix(_ newFix: Fix) {
        fix = newFix
        failure = nil
        expiry?.cancel()
        expiry = nil
        // A single request's position stays.
        guard loop != nil else { return }
        expiry = Task { [weak self, positionLifetime] in
            guard (try? await Task.sleep(for: positionLifetime)) != nil else { return }
            self?.clearFix(.noPosition)
        }
    }

    private func clearFix(_ newFailure: Failure) {
        expiry?.cancel()
        expiry = nil
        fix = nil
        failure = newFailure
    }

    private func makePosition(_ fix: Fix) -> C3NavPosition? {
        guard let manifest = model.manifest, let level = assumedLevel(in: manifest) else { return nil }
        return C3NavPosition(point: fix.point, assumedLevel: level, precision: fix.precision, grid: manifest.settings.grid)
    }

    /// The level the map shows, or the main level it belongs to.
    private func assumedLevel(in manifest: MapManifest) -> Level? {
        guard let selected = model.selectedLevel else { return manifest.initialLevel }
        guard let mainID = selected.onTopOf else { return selected }
        return manifest.levels.first { $0.id == mainID } ?? manifest.initialLevel
    }
}

// MARK: - Location sources

/// What a location source says at a moment.
struct GPSUpdate: Hashable, Sendable {
    enum Authorization: Hashable, Sendable {
        /// People are being asked.
        case notDetermined
        case denied
        /// Approximate location only.
        case reducedAccuracy
        case authorized
    }

    struct Location: Hashable, Sendable {
        var latitude: Double
        var longitude: Double
        /// How far off it may be, in meters; negative if it's invalid.
        var precision: Double
        var date: Date
    }

    var authorization = Authorization.authorized
    var location: Location?
    /// The device isn't moving, so there are no more updates until it does.
    var isStationary = false
    /// The device can't tell where it is at the moment.
    var isUnavailable = false
}

/// Location updates from CoreLocation. They don't need a location manager, so they don't
/// interfere with the app's or ``C3NavBeaconPositioning``'s.
enum CoreLocationUpdates {
    @MainActor
    static func stream(fullAccuracyPurposeKey: String?) -> AsyncStream<GPSUpdate> {
        AsyncStream { continuation in
            let task = Task { @MainActor in
                #if os(macOS)
                let manager = CLLocationManager()
                if manager.authorizationStatus == .notDetermined {
                    manager.requestWhenInUseAuthorization()
                }
                #else
                // Asks for location access, as long as it's around.
                let session = if let fullAccuracyPurposeKey {
                    CLServiceSession(authorization: .whenInUse, fullAccuracyPurposeKey: fullAccuracyPurposeKey)
                } else {
                    CLServiceSession(authorization: .whenInUse)
                }
                defer { session.invalidate() }
                #endif
                do {
                    for try await update in CLLocationUpdate.liveUpdates() {
                        continuation.yield(GPSUpdate(update))
                    }
                } catch {
                    // Ends without a position.
                }
                #if os(macOS)
                withExtendedLifetime(manager) {}
                #endif
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension GPSUpdate {
    init(_ update: CLLocationUpdate) {
        if update.authorizationRequestInProgress {
            authorization = .notDetermined
        } else if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted {
            authorization = .denied
        } else if update.accuracyLimited {
            authorization = .reducedAccuracy
        }
        location = update.location.map {
            Location(
                latitude: $0.coordinate.latitude,
                longitude: $0.coordinate.longitude,
                precision: $0.horizontalAccuracy,
                date: $0.timestamp
            )
        }
        isStationary = update.stationary
        isUnavailable = update.locationUnavailable
    }
}
