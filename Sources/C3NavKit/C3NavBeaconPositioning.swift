import Foundation
import Observation
#if os(iOS) || os(macOS)
import CoreLocation
#endif

/// Finds the device's position with iBeacons: ranges beacons with CoreLocation and asks
/// c3nav where they put the device. Once, like "Where am I?", or continuously.
///
/// Optional: nothing in C3NavKit ranges beacons or asks for location access unless you
/// call ``requestPosition(scanDuration:)`` or ``start()``. It needs
/// `NSLocationWhenInUseUsageDescription` in your Info.plist, works while your app is in
/// the foreground, and only on iOS (Macs rarely can range beacons, and visionOS can't).
///
/// CoreLocation reports no beacons with approximate location. Set
/// ``fullAccuracyPurposeKey`` to ask for precise location when people allowed approximate
/// location only.
///
/// ```swift
/// @State private var positioning = C3NavBeaconPositioning(client: model.client)
///
/// // Once: scans for 2 seconds, asks c3nav, and stops.
/// let position = try await positioning.requestPosition()
///
/// // Or continuously, every few seconds, until stopped.
/// positioning.start()
/// // positioning.position: where c3nav thinks the device is
/// positioning.stop()
/// ```
///
/// Locating with iBeacons is experimental in c3nav: an instance only finds a position
/// if its locator uses iBeacons and knows where the beacons are.
@MainActor
@Observable
public final class C3NavBeaconPositioning {
    public enum State: Hashable, Sendable {
        /// Not ranging.
        case stopped
        /// Waiting for people to allow location access.
        case waitingForAuthorization
        /// Location access is denied or restricted.
        case denied
        /// People allowed approximate location only, which can't range beacons.
        case reducedAccuracy
        /// The device can't range beacons.
        case unavailable
        /// Ranging beacons for a ``requestPosition(scanDuration:)``.
        case locating
        /// Ranging beacons and asking c3nav for the position, until ``stop()``.
        case running
    }

    /// Why ``requestPosition(scanDuration:)`` couldn't ask c3nav.
    public enum Failure: Error, Hashable, Sendable, LocalizedError {
        case locationAccessDenied
        /// People allowed approximate location only, and didn't allow precise location
        /// when asked (with ``C3NavBeaconPositioning/fullAccuracyPurposeKey``).
        case preciseLocationOff
        case unavailable
        case noBeaconsInRange

        public var errorDescription: String? {
            switch self {
            case .locationAccessDenied: String(localized: "Location access is off. Allow it in Settings to find your position.", bundle: .module)
            case .preciseLocationOff: String(localized: "Precise location is off. Turn it on in Settings to find your position.", bundle: .module)
            case .unavailable: String(localized: "This device can't search for beacons.", bundle: .module)
            case .noBeaconsInRange: String(localized: "No beacons are in range.", bundle: .module)
            }
        }
    }

    public let client: C3NavClient
    /// The UUIDs of the beacons to range. CoreLocation only ranges beacons with known UUIDs.
    public let beaconUUIDs: [UUID]
    /// How often to ask c3nav for the position while running.
    public var interval: Duration = .seconds(3)
    /// How long a position is kept when c3nav can't find a newer one, e.g. while no beacon
    /// is in range for a moment.
    public var positionLifetime: Duration = .seconds(60)
    /// A key of your Info.plist's `NSLocationTemporaryUsageDescriptionDictionary`, to ask
    /// for precise location for the app session when people allowed approximate location
    /// only. Without it, positioning fails with ``Failure/preciseLocationOff`` then.
    public var fullAccuracyPurposeKey: String?

    public private(set) var state: State = .stopped
    /// Where c3nav last put the device, or `nil` if it couldn't for ``positionLifetime``.
    /// Kept after a ``requestPosition(scanDuration:)``; cleared by ``stop()``.
    public private(set) var position: C3NavPosition?
    /// When ``position`` was determined.
    public private(set) var positionDate: Date?
    /// The beacons sent with the last request.
    public private(set) var beacons: [IBeaconMeasurement] = []
    /// Why the last request or ranging failed, until the next request succeeds.
    public private(set) var lastError: (any Error)?

    @ObservationIgnored private var sightings: IBeaconSightings
    @ObservationIgnored private let makeRanger: @MainActor () -> any BeaconRanger
    @ObservationIgnored private var ranger: (any BeaconRanger)?
    /// How many requests and loops need ranging; ranging stops when none do.
    @ObservationIgnored private var rangingUsers = 0
    @ObservationIgnored private var authorizationWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    @ObservationIgnored private var isContinuous = false
    @ObservationIgnored private var pendingRequests = 0
    @ObservationIgnored private var loop: Task<Void, Never>?

    /// - Parameters:
    ///   - beaconUUIDs: The UUIDs of the instance's beacons; c3nav's own by default.
    ///   - maximumBeaconAge: How long a beacon counts after it was last seen.
    public convenience init(
        client: C3NavClient,
        beaconUUIDs: [UUID] = [IBeaconMeasurement.c3navUUID],
        maximumBeaconAge: Duration = .seconds(10)
    ) {
        self.init(client: client, beaconUUIDs: beaconUUIDs, maximumBeaconAge: maximumBeaconAge) {
            #if os(iOS) || os(macOS)
            CoreLocationBeaconRanger()
            #else
            UnavailableBeaconRanger()
            #endif
        }
    }

    #if os(iOS) || os(macOS)
    /// Uses your app's location manager instead of one of its own, e.g. when your app
    /// already asks for location access or ranges beacons with it.
    ///
    /// Nothing changes until you use positioning. Then it becomes the manager's delegate
    /// and passes every callback on to the delegate the manager had, so keep your
    /// delegate set before, not after (setting it after works again from the next
    /// ranging on, but misses callbacks until then). Beacons your app already ranges
    /// with the manager keep being ranged when positioning stops. Make the manager on the
    /// main thread.
    public convenience init(
        client: C3NavClient,
        locationManager: CLLocationManager,
        beaconUUIDs: [UUID] = [IBeaconMeasurement.c3navUUID],
        maximumBeaconAge: Duration = .seconds(10)
    ) {
        self.init(client: client, beaconUUIDs: beaconUUIDs, maximumBeaconAge: maximumBeaconAge) {
            CoreLocationBeaconRanger(manager: locationManager)
        }
    }
    #endif

    init(
        client: C3NavClient,
        beaconUUIDs: [UUID] = [IBeaconMeasurement.c3navUUID],
        maximumBeaconAge: Duration = .seconds(10),
        ranger: @escaping @MainActor () -> any BeaconRanger
    ) {
        self.client = client
        self.beaconUUIDs = beaconUUIDs
        sightings = IBeaconSightings(maximumAge: maximumBeaconAge)
        makeRanger = ranger
    }

    /// Positioning with made-up beacons instead of CoreLocation, e.g. to try it in the
    /// Simulator or away from the venue: reports `beacons` about once a second, as if
    /// they were in range, and never asks for location access. c3nav is still asked where
    /// they put the device, so it only finds a position if it knows these beacons.
    public static func simulated(
        client: C3NavClient,
        beacons: [IBeaconMeasurement] = simulatedBeacons,
        maximumBeaconAge: Duration = .seconds(10)
    ) -> C3NavBeaconPositioning {
        C3NavBeaconPositioning(client: client, beaconUUIDs: Array(Set(beacons.map(\.uuid))), maximumBeaconAge: maximumBeaconAge) {
            SimulatedBeaconRanger(beacons: beacons)
        }
    }

    /// Three of c3nav's beacons, 2, 4.5 and 7 m away.
    public static let simulatedBeacons = [
        IBeaconMeasurement(uuid: IBeaconMeasurement.c3navUUID, major: 1, minor: 1, distance: 2),
        IBeaconMeasurement(uuid: IBeaconMeasurement.c3navUUID, major: 1, minor: 2, distance: 4.5),
        IBeaconMeasurement(uuid: IBeaconMeasurement.c3navUUID, major: 1, minor: 3, distance: 7),
    ]

    /// Whether this device can range beacons at all.
    public static var isAvailable: Bool {
        #if os(iOS) || os(macOS)
        CLLocationManager.isRangingAvailable()
        #else
        false
        #endif
    }

    // MARK: - Once

    /// Finds the position once: asks for location access if people weren't asked yet,
    /// ranges beacons for `scanDuration`, asks c3nav, and stops ranging. While running
    /// (``start()``), asks c3nav right away with the beacons seen recently.
    ///
    /// Also updates ``position``.
    ///
    /// - Parameter scanDuration: How long to range first. CoreLocation reports beacons
    ///   about once a second; longer scans see more of them.
    /// - Returns: The position, or `nil` if c3nav couldn't determine one.
    /// - Throws: ``Failure`` if location access is denied, the device can't range beacons
    ///   or none are in range; the client's errors if c3nav can't be reached.
    public func requestPosition(scanDuration: Duration = .seconds(2)) async throws -> C3NavPosition? {
        try await prepareRanging()
        let wasRanging = rangingUsers > 0
        beginRanging()
        pendingRequests += 1
        defer {
            pendingRequests -= 1
            endRanging()
            if pendingRequests == 0, state == .locating {
                state = .stopped
            }
        }
        if state != .running {
            state = .locating
        }
        if !wasRanging || sightings.isEmpty() {
            try await Task.sleep(for: scanDuration)
        }
        return try await locate()
    }

    // MARK: - Continuously

    /// Starts finding the position every ``interval``, first asking for location access
    /// if people weren't asked yet, until ``stop()``.
    public func start() {
        guard !isContinuous else { return }
        isContinuous = true
        startLoop()
    }

    /// Stops finding the position continuously, and forgets it.
    public func stop() {
        isContinuous = false
        loop?.cancel()
        loop = nil
        beacons = []
        position = nil
        positionDate = nil
        lastError = nil
        // Position requests keep going.
        state = pendingRequests > 0 ? .locating : .stopped
    }

    private func startLoop() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            await self?.runLoop()
        }
    }

    private func runLoop() async {
        do {
            try await prepareRanging()
        } catch {
            // Denied: the loop starts again if people allow access in Settings.
            if !Task.isCancelled {
                loop = nil
            }
            return
        }
        guard isContinuous, !Task.isCancelled else { return }
        beginRanging()
        defer { endRanging() }
        state = .running
        while !Task.isCancelled {
            _ = try? await locate()
            try? await Task.sleep(for: interval)
        }
    }

    // MARK: - Locating

    /// Records beacons seen in one ranging report.
    func record(_ measurements: [IBeaconMeasurement], at date: Date = .now) {
        sightings.record(measurements, at: date)
    }

    /// Asks c3nav for the position with the beacons seen recently.
    @discardableResult
    func locate(at date: Date = .now) async throws -> C3NavPosition? {
        let measurements = sightings.measurements(at: date)
        beacons = measurements
        guard !measurements.isEmpty else {
            expirePosition(at: date)
            throw Failure.noBeaconsInRange
        }
        do {
            let located = try await client.locate(ibeacons: measurements)
            try Task.checkCancellation()
            lastError = nil
            if let located {
                position = located
                positionDate = date
            } else {
                expirePosition(at: date)
            }
            return located
        } catch {
            if !Task.isCancelled {
                lastError = error
                expirePosition(at: date)
            }
            throw error
        }
    }

    private func expirePosition(at date: Date) {
        guard let positionDate, date.timeIntervalSince(positionDate) >= positionLifetime.seconds else { return }
        position = nil
        self.positionDate = nil
    }

    // MARK: - Ranging

    /// Makes sure beacons can be ranged, asking for location access if needed.
    private func prepareRanging() async throws {
        let ranger = self.ranger ?? {
            let ranger = makeRanger()
            ranger.events = { [weak self] in self?.handle($0) }
            self.ranger = ranger
            return ranger
        }()
        guard ranger.isAvailable else {
            state = .unavailable
            throw Failure.unavailable
        }
        if ranger.authorization == .notDetermined {
            if state != .running {
                state = .waitingForAuthorization
            }
            ranger.requestAuthorization()
            await waitForAuthorization()
            try Task.checkCancellation()
        }
        if ranger.authorization == .reducedAccuracy, let fullAccuracyPurposeKey {
            if state != .running {
                state = .waitingForAuthorization
            }
            await ranger.requestFullAccuracy(purposeKey: fullAccuracyPurposeKey)
            try Task.checkCancellation()
        }
        switch ranger.authorization {
        case .authorized:
            break
        case .reducedAccuracy:
            state = .reducedAccuracy
            throw Failure.preciseLocationOff
        case .notDetermined, .denied:
            state = .denied
            throw Failure.locationAccessDenied
        }
    }

    private func waitForAuthorization() async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume()
                } else {
                    authorizationWaiters[id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in
                self.authorizationWaiters.removeValue(forKey: id)?.resume()
            }
        }
    }

    private func beginRanging() {
        rangingUsers += 1
        if rangingUsers == 1 {
            ranger?.startRanging(beaconUUIDs)
        }
    }

    private func endRanging() {
        rangingUsers -= 1
        if rangingUsers == 0 {
            ranger?.stopRanging(beaconUUIDs)
            sightings.removeAll()
        }
    }

    private func handle(_ event: BeaconRangingEvent) {
        switch event {
        case .authorizationChanged:
            guard let ranger, ranger.authorization != .notDetermined else { return }
            let waiters = authorizationWaiters
            authorizationWaiters = [:]
            waiters.values.forEach { $0.resume() }
            if ranger.authorization == .authorized {
                // Allowed in Settings after being denied.
                if isContinuous, state == .denied || state == .reducedAccuracy {
                    startLoop()
                }
            } else if isContinuous {
                // Also when temporary precise location ends.
                loop?.cancel()
                loop = nil
                state = ranger.authorization == .reducedAccuracy ? .reducedAccuracy : .denied
            }
        case .ranged(let measurements):
            guard rangingUsers > 0 else { return }
            record(measurements)
        case .failed(let error):
            lastError = error
        }
    }
}

// MARK: - Ranging sources

enum BeaconRangingAuthorization: Hashable, Sendable {
    case notDetermined
    case denied
    /// Approximate location only: CoreLocation ranges no beacons.
    case reducedAccuracy
    case authorized
}

enum BeaconRangingEvent: Sendable {
    case authorizationChanged
    case ranged([IBeaconMeasurement])
    case failed(any Error)
}

/// Where beacon sightings come from: CoreLocation, or a fake in tests.
@MainActor
protocol BeaconRanger: AnyObject {
    var isAvailable: Bool { get }
    var authorization: BeaconRangingAuthorization { get }
    var events: (@MainActor (BeaconRangingEvent) -> Void)? { get set }
    func requestAuthorization()
    /// Asks for precise location for the app session; returns once people answered.
    func requestFullAccuracy(purposeKey: String) async
    func startRanging(_ uuids: [UUID])
    func stopRanging(_ uuids: [UUID])
}

/// Reports the same beacons about once a second while ranging; always allowed.
@MainActor
final class SimulatedBeaconRanger: BeaconRanger {
    let beacons: [IBeaconMeasurement]
    let interval: Duration
    var events: (@MainActor (BeaconRangingEvent) -> Void)?
    private var reports: Task<Void, Never>?

    init(beacons: [IBeaconMeasurement], interval: Duration = .seconds(1)) {
        self.beacons = beacons
        self.interval = interval
    }

    var isAvailable: Bool { true }
    var authorization: BeaconRangingAuthorization { .authorized }
    var isRanging: Bool { reports != nil }

    func requestAuthorization() {}
    func requestFullAccuracy(purposeKey: String) async {}

    func startRanging(_ uuids: [UUID]) {
        guard reports == nil else { return }
        reports = Task { [weak self, interval] in
            // Like CoreLocation, the first report comes after a moment.
            while (try? await Task.sleep(for: interval)) != nil, let self {
                events?(.ranged(beacons))
            }
        }
    }

    func stopRanging(_ uuids: [UUID]) {
        reports?.cancel()
        reports = nil
    }
}

#if os(iOS) || os(macOS)
/// Ranges beacons with a `CLLocationManager`: its own, or one of the app's.
///
/// While in use, it is the manager's delegate and passes every callback on to the
/// delegate the manager had. Beacons the app was already ranging with the manager keep
/// being ranged when it stops.
@MainActor
final class CoreLocationBeaconRanger: BeaconRanger {
    let manager: CLLocationManager
    private let proxy = DelegateProxy()
    var events: (@MainActor (BeaconRangingEvent) -> Void)?
    private var rangedUUIDs: Set<UUID> = []
    /// UUIDs the app was ranging before, which stay ranged.
    private var appRangedUUIDs: Set<UUID> = []

    init(manager: CLLocationManager = CLLocationManager()) {
        self.manager = manager
        proxy.ranger = self
        installProxy()
    }

    isolated deinit {
        if manager.delegate === proxy {
            manager.delegate = proxy.original
        }
    }

    /// Becomes the manager's delegate, keeping the one it has to pass callbacks on to. Also
    /// when the app set a delegate after this was made.
    private func installProxy() {
        guard manager.delegate !== proxy else { return }
        proxy.original = manager.delegate
        manager.delegate = proxy
    }

    var isAvailable: Bool {
        CLLocationManager.isRangingAvailable()
    }

    var authorization: BeaconRangingAuthorization {
        switch manager.authorizationStatus {
        case .notDetermined: .notDetermined
        case .restricted, .denied: .denied
        default: manager.accuracyAuthorization == .fullAccuracy ? .authorized : .reducedAccuracy
        }
    }

    func requestAuthorization() {
        installProxy()
        manager.requestWhenInUseAuthorization()
    }

    func requestFullAccuracy(purposeKey: String) async {
        installProxy()
        // Calls back once people answered, also when nothing changed, unlike the delegate.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: purposeKey) { _ in
                continuation.resume()
            }
        }
    }

    func startRanging(_ uuids: [UUID]) {
        installProxy()
        let ranged = manager.rangedBeaconConstraints
        for uuid in uuids {
            if ranged.contains(where: { Self.isWholeUUID($0, uuid) }) {
                appRangedUUIDs.insert(uuid)
            } else {
                manager.startRangingBeacons(satisfying: CLBeaconIdentityConstraint(uuid: uuid))
            }
            rangedUUIDs.insert(uuid)
        }
    }

    func stopRanging(_ uuids: [UUID]) {
        for uuid in uuids where !appRangedUUIDs.contains(uuid) {
            manager.stopRangingBeacons(satisfying: CLBeaconIdentityConstraint(uuid: uuid))
        }
        rangedUUIDs.subtract(uuids)
        appRangedUUIDs.subtract(uuids)
    }

    /// Whether a constraint ranges all beacons with a UUID, like the ones this ranges.
    nonisolated static func isWholeUUID(_ constraint: CLBeaconIdentityConstraint, _ uuid: UUID) -> Bool {
        constraint.uuid == uuid && constraint.matchesWholeUUID
    }

    fileprivate func handle(_ event: BeaconRangingEvent, constraintUUID: UUID? = nil) {
        // Only reports for what this ranges, not other beacons the app ranges.
        if let constraintUUID, !rangedUUIDs.contains(constraintUUID) { return }
        events?(event)
    }

    /// The manager's delegate: tells the ranger, and passes everything on to the app's
    /// delegate, including the callbacks it doesn't implement itself.
    final class DelegateProxy: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
        weak var original: (any CLLocationManagerDelegate)?
        weak var ranger: CoreLocationBeaconRanger?

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || original?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            original?.responds(to: selector) == true ? original : nil
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            original?.locationManagerDidChangeAuthorization?(manager)
            onMain { [weak ranger] in ranger?.handle(.authorizationChanged) }
        }

        func locationManager(_ manager: CLLocationManager, didRange beacons: [CLBeacon], satisfying constraint: CLBeaconIdentityConstraint) {
            original?.locationManager?(manager, didRange: beacons, satisfying: constraint)
            guard constraint.matchesWholeUUID else { return }
            // Beacons with an unknown proximity weren't heard in this report.
            let measurements = beacons
                .filter { $0.proximity != .unknown }
                .map { IBeaconMeasurement($0) }
            let uuid = constraint.uuid
            onMain { [weak ranger] in ranger?.handle(.ranged(measurements), constraintUUID: uuid) }
        }

        func locationManager(_ manager: CLLocationManager, didFailRangingFor constraint: CLBeaconIdentityConstraint, error: any Error) {
            original?.locationManager?(manager, didFailRangingFor: constraint, error: error)
            let uuid = constraint.uuid
            onMain { [weak ranger] in ranger?.handle(.failed(error), constraintUUID: uuid) }
        }

        /// CoreLocation calls on the thread the manager was made on, usually the main one.
        private func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
            if Thread.isMainThread {
                MainActor.assumeIsolated(body)
            } else {
                Task { @MainActor in body() }
            }
        }
    }
}
#else
/// For platforms that can't range beacons.
@MainActor
final class UnavailableBeaconRanger: BeaconRanger {
    var events: (@MainActor (BeaconRangingEvent) -> Void)?
    var isAvailable: Bool { false }
    var authorization: BeaconRangingAuthorization { .denied }
    func requestAuthorization() {}
    func requestFullAccuracy(purposeKey: String) async {}
    func startRanging(_ uuids: [UUID]) {}
    func stopRanging(_ uuids: [UUID]) {}
}
#endif

#if os(iOS) || os(macOS)
extension CLBeaconIdentityConstraint {
    /// Whether it matches every beacon with its UUID, whatever their major and minor.
    nonisolated var matchesWholeUUID: Bool {
        #if targetEnvironment(macCatalyst)
        // The Mac Catalyst SDK lacks the Swift `major` and `minor` that iOS and macOS
        // have, so read the Objective-C properties there only.
        __major == nil && __minor == nil
        #else
        major == nil && minor == nil
        #endif
    }
}
#endif

private extension Duration {
    var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
