import C3NavCore
import CoreLocation
import Foundation
#if os(iOS)
import NetworkExtension
#endif
import Observation
import os

/// Finds the device's position with GPS and the system's other location sources, on
/// instances that say how their map relates to the real world
/// (``C3NavMapModel/projection``). Once, like "Where am I?", or continuously.
///
/// Optional: nothing in C3NavKit asks for location access unless you call
/// ``requestPosition(timeout:)`` or ``start()``. It needs
/// `NSLocationWhenInUseUsageDescription` in your Info.plist and works while your app is in
/// the foreground. Coordinates are converted on the device and never sent to c3nav. Set
/// ``usesWiFi`` to also ask c3nav about the connected Wi-Fi access point, and on Macs about
/// all access points around, and turn off ``usesGPS`` to find the position with Wi-Fi only.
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
/// the level the map shows, and ``C3NavPosition/isLevelAssumed``, unless ``usesWiFi`` tells
/// the level.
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
        /// The instance doesn't say how to convert GPS coordinates to its map's, and Wi-Fi
        /// isn't used.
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

    /// Whether to also ask c3nav where the Wi-Fi access point is that the device is
    /// connected to. Off by default, as it sends c3nav the access point's address and the
    /// network's name.
    ///
    /// If c3nav knows the access point, positions are on its level instead of the one the
    /// map shows, and at the access point itself while GPS is less precise than
    /// ``accessPointPrecision``. That also works on instances without a projection.
    /// Otherwise, and while not connected to the venue's Wi-Fi, nothing changes.
    ///
    /// On macOS and Mac Catalyst, it also scans for the access points around with
    /// ``C3NavWiFiScanner``, and sends c3nav all of their addresses, names and signal
    /// strengths, for a position between them. That takes several seconds, and goes on while
    /// running, except while GPS is sure that the device is outside the map.
    ///
    /// iOS needs the *Access Wi-Fi Information* capability
    /// (`com.apple.developer.networking.wifi-info`). Not available on visionOS. Set it before
    /// looking for the position.
    public var usesWiFi = false {
        didSet {
            if !usesWiFi {
                accessPoint = nil
                scanned = nil
            }
        }
    }
    /// Whether to use the positions CoreLocation finds, from GPS and the system's other
    /// location sources. On by default. Turn it off, with ``usesWiFi`` on, to find the
    /// position with Wi-Fi only: CoreLocation still runs then, as location access is what
    /// lets the system tell the access point, but its positions are ignored. Set it before
    /// looking for the position.
    public var usesGPS = true {
        didSet {
            if !usesGPS {
                fix = nil
                isOutsideMap = false
            }
        }
    }
    /// How far the device may be from the access point it's connected to, or from the
    /// position c3nav finds from a scan, in meters, when c3nav doesn't tell.
    public var accessPointPrecision: Double = 30

    public private(set) var state: State = .stopped
    /// Why there's no current position while running, e.g. ``Failure/outsideMap``. `nil`
    /// while waiting for the first one.
    public var failure: Failure? {
        current == nil ? lastFailure : nil
    }
    /// When ``position`` was determined.
    public var positionDate: Date? { current?.date }

    /// Where the device is, or `nil` if that's unknown. On the level the map shows, and
    /// changes with it, unless ``usesWiFi`` tells the level. Kept after a
    /// ``requestPosition(timeout:)``; cleared by ``stop()``.
    public var position: C3NavPosition? {
        current?.position
    }

    private static let logger = Logger(subsystem: "C3NavKit", category: "Positioning")
    /// What was last logged about things that are checked again and again, to log changes only.
    @ObservationIgnored private var loggedAccessPoint: String?
    @ObservationIgnored private var loggedPosition: String?

    /// A position on the map, without a level.
    private struct Fix {
        var point: MapPoint
        var precision: Double
        var date: Date
    }

    /// Where c3nav puts the connected access point, or the device from a scan.
    private struct WiFiFix {
        var position: C3NavPosition
        var date: Date
    }

    private struct Lookup {
        var position: C3NavPosition?
        var date: Date
    }

    private var fix: Fix?
    private var lastFailure: Failure?
    /// From the connected access point.
    private var accessPoint: WiFiFix?
    /// From all access points around; preferred, as devices stay connected to an access point
    /// when there are closer ones.
    private var scanned: WiFiFix?
    /// GPS is sure that the device isn't on the map, whatever the access point says.
    private var isOutsideMap = false
    /// What c3nav said about access points, by BSSID.
    @ObservationIgnored private var lookups: [String: Lookup] = [:]
    /// The connected access point; `nil` on platforms that don't tell.
    @ObservationIgnored private let connectedAccessPoint: (@MainActor () async -> WiFiMeasurement?)?
    /// The access points around; `nil` on platforms that can't scan.
    @ObservationIgnored private let scanAccessPoints: (@MainActor () async throws -> [WiFiMeasurement])?
    /// Whether location access is allowed while running, which scanning needs.
    @ObservationIgnored private var isAuthorized = false
    /// How long a request waits for GPS once the access point is known.
    @ObservationIgnored var gpsGracePeriod: Duration = .seconds(2)
    /// How often to check for another access point while running.
    @ObservationIgnored var accessPointInterval: Duration = .seconds(3)
    @ObservationIgnored private var accessPointLoop: Task<Void, Never>?
    /// How long to pause between scans while running: they slow down the Mac's Wi-Fi.
    @ObservationIgnored var scanInterval: Duration = .seconds(10)
    @ObservationIgnored private var scanLoop: Task<Void, Never>?
    @ObservationIgnored private let makeUpdates: @MainActor (_ fullAccuracyPurposeKey: String?) -> AsyncStream<GPSUpdate>
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var pendingRequests = 0

    /// - Parameter model: The map to find positions on.
    public convenience init(model: C3NavMapModel) {
        #if os(macOS)
        self.init(
            model: model,
            updates: CoreLocationUpdates.stream,
            accessPoint: C3NavWiFiScanner.connectedAccessPoint,
            scan: C3NavWiFiScanner.scan
        )
        #elseif targetEnvironment(macCatalyst)
        self.init(
            model: model,
            updates: CoreLocationUpdates.stream,
            accessPoint: {
                if let accessPoint = await C3NavWiFiScanner.connectedAccessPoint() { return accessPoint }
                return await ConnectedAccessPoint.current()
            },
            scan: C3NavWiFiScanner.scan
        )
        #elseif os(iOS)
        self.init(model: model, updates: CoreLocationUpdates.stream, accessPoint: ConnectedAccessPoint.current)
        #else
        self.init(model: model, updates: CoreLocationUpdates.stream)
        #endif
    }

    init(
        model: C3NavMapModel,
        updates: @escaping @MainActor (_ fullAccuracyPurposeKey: String?) -> AsyncStream<GPSUpdate>,
        accessPoint: (@MainActor () async -> WiFiMeasurement?)? = nil,
        scan: (@MainActor () async throws -> [WiFiMeasurement])? = nil
    ) {
        self.model = model
        connectedAccessPoint = accessPoint
        scanAccessPoints = scan
        makeUpdates = updates
    }

    /// Whether positions can be found on the map: it's loaded, and has a projection while
    /// ``usesGPS``, or Wi-Fi is used. Hide or disable your UI for GPS otherwise.
    public var isAvailable: Bool {
        model.manifest != nil && (usesGPS && model.projection != nil || looksUpAccessPoint)
    }

    private var looksUpAccessPoint: Bool {
        usesWiFi && connectedAccessPoint != nil
    }

    // MARK: - Once

    /// Finds the position once: asks for location access if people weren't asked yet, and
    /// waits for a position as good as ``desiredPrecision``, or takes the best one after
    /// `timeout`. With ``usesWiFi`` and an access point c3nav knows, a position as good as
    /// ``accessPointPrecision`` is enough, and GPS gets 2 more seconds at most. Macs wait for a
    /// scan unless GPS is that good. While running (``start()``), returns the current
    /// position if there is one.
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
        Self.logger.notice("Requesting the position; Wi-Fi \(self.wiFiDescription, privacy: .public)")
        loggedAccessPoint = nil
        loggedPosition = nil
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
            if let best = try await bestFix(projection: projection, timeout: timeout) {
                setFix(best)
            } else {
                fix = nil
                isOutsideMap = false
            }
            // The map may have changed meanwhile, but it's still loaded.
            logPosition()
            guard let position else { throw Failure.noPosition }
            return position
        } catch let failure as Failure {
            Self.logger.error("No position: \(String(describing: failure), privacy: .public)")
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
        case lookedUpAccessPoint
        case lookedUpScan
        case timeout
        case ended
    }

    /// The best position from GPS, or `nil` if there's only the one from Wi-Fi.
    private func bestFix(projection: MapProjection?, timeout: Duration) async throws -> Fix? {
        let (events, continuation) = AsyncStream.makeStream(of: ScanEvent.self)
        let updates = makeUpdates(fullAccuracyPurposeKey)
        let forwarding = Task {
            for await update in updates {
                continuation.yield(.update(update))
            }
            continuation.yield(.ended)
        }
        var timer: Task<Void, Never>?
        var lookup: Task<Void, Never>?
        var scan: Task<Void, Never>?
        var gpsTimer: Task<Void, Never>?
        defer {
            forwarding.cancel()
            timer?.cancel()
            gpsTimer?.cancel()
            lookup?.cancel()
            scan?.cancel()
        }
        var isLookingUp = looksUpAccessPoint
        var isScanning = usesWiFi && scanAccessPoints != nil

        var best: Fix?
        var last = Failure.noPosition
        var hasAskedForAccess = false
        /// Whether waiting longer isn't worth it.
        func isGoodEnough() -> Bool {
            guard !isLookingUp else { return false }
            // While scanning, there may still be the result of an earlier request.
            let isAccessPointKnown = (isScanning ? located(accessPoint) : wiFiFix) != nil
            if isScanning, !isAccessPointKnown { return false }
            guard projection != nil else { return !isScanning }
            guard let best else { return false }
            return best.precision <= (isAccessPointKnown ? max(desiredPrecision, accessPointPrecision) : desiredPrecision)
        }
        search: for await event in events {
            let update: GPSUpdate
            switch event {
            case .update(let newUpdate):
                update = newUpdate
            case .lookedUpAccessPoint, .lookedUpScan:
                if case .lookedUpScan = event { isScanning = false } else { isLookingUp = false }
                if isGoodEnough() { break search }
                if !isLookingUp, !isScanning, wiFiFix != nil {
                    // Inside, GPS may never get better than the access point.
                    gpsTimer = Task { [gpsGracePeriod] in
                        guard (try? await Task.sleep(for: gpsGracePeriod)) != nil else { return }
                        continuation.yield(.timeout)
                    }
                }
                continue
            case .timeout:
                Self.logger.notice("Done waiting for GPS; still asking about the access point: \(isLookingUp, privacy: .public), scanning: \(isScanning, privacy: .public)")
                break search
            case .ended:
                Self.logger.error("CoreLocation stopped sending updates")
                break search
            }
            log(update)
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
            // iOS tells the access point once location access is allowed.
            if isLookingUp, lookup == nil {
                lookup = Task {
                    await updateAccessPoint()
                    continuation.yield(.lookedUpAccessPoint)
                }
            }
            if isScanning, scan == nil {
                scan = Task {
                    await updateScan()
                    continuation.yield(.lookedUpScan)
                }
            }
            guard let projection else { continue }
            switch evaluate(update, projection: projection) {
            case .success(let fix):
                if best.map({ fix.precision <= $0.precision }) ?? true {
                    best = fix
                }
                if isGoodEnough() { break search }
            case .failure(.outsideMap):
                // A better position may turn out to be on the map.
                last = .outsideMap
                if let precision = update.location?.precision, precision <= desiredPrecision {
                    throw last
                }
            case .failure, nil:
                break
            }
        }
        try Task.checkCancellation()
        // Don't mix in the access points of an earlier request.
        if isLookingUp, loop == nil { accessPoint = nil }
        if isScanning, loop == nil { scanned = nil }
        if best == nil, wiFiFix == nil { throw last }
        return best
    }

    // MARK: - Continuously

    /// Starts following the position, first asking for location access if people weren't
    /// asked yet, until ``stop()``.
    public func start() {
        guard loop == nil else { return }
        Self.logger.notice("Following the position; Wi-Fi \(self.wiFiDescription, privacy: .public)")
        loggedAccessPoint = nil
        loggedPosition = nil
        lastFailure = nil
        isOutsideMap = false
        state = .running
        loop = Task { [weak self] in
            await self?.prepareLoop()
            guard !Task.isCancelled, let updates = self?.loopUpdates() else { return }
            for await update in updates {
                guard !Task.isCancelled, let self else { return }
                handle(update)
            }
        }
        guard connectedAccessPoint != nil else { return }
        accessPointLoop = Task { [weak self] in
            while !Task.isCancelled, let interval = self?.accessPointInterval {
                await self?.updateAccessPoint()
                try? await Task.sleep(for: interval)
            }
        }
        guard scanAccessPoints != nil else { return }
        scanLoop = Task { [weak self] in
            while !Task.isCancelled, let self {
                let scans = usesWiFi && isAuthorized && !isOutsideMap && model.manifest != nil
                if scans { await updateScan() } else if isOutsideMap { scanned = nil }
                let pause = scans ? scanInterval : accessPointInterval
                // Don't keep it alive meanwhile.
                _ = consume self
                try? await Task.sleep(for: pause)
            }
        }
    }

    /// Stops following the position, and forgets it.
    public func stop() {
        loop?.cancel()
        loop = nil
        accessPointLoop?.cancel()
        accessPointLoop = nil
        scanLoop?.cancel()
        scanLoop = nil
        isAuthorized = false
        expiry?.cancel()
        expiry = nil
        fix = nil
        accessPoint = nil
        scanned = nil
        isOutsideMap = false
        lastFailure = nil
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
                if try await gpsProjection() == nil, !looksUpAccessPoint {
                    guard !Task.isCancelled else { return }
                    // Known not to have one.
                    state = .unavailable
                    lastFailure = .unavailable
                }
                return
            } catch {
                Self.logger.error("Couldn't load the projection: \(String(describing: error), privacy: .public)")
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func loopUpdates() -> AsyncStream<GPSUpdate>? {
        state == .unavailable ? nil : makeUpdates(fullAccuracyPurposeKey)
    }

    private func handle(_ update: GPSUpdate) {
        log(update)
        defer { logPosition() }
        isAuthorized = update.authorization == .authorized
        switch update.authorization {
        case .notDetermined:
            state = .waitingForAuthorization
            return
        case .denied:
            state = .denied
            accessPoint = nil
            scanned = nil
            clearFix(.locationAccessDenied)
            return
        case .reducedAccuracy:
            state = .reducedAccuracy
            accessPoint = nil
            scanned = nil
            clearFix(.preciseLocationOff)
            return
        case .authorized:
            state = .running
            if lastFailure == .locationAccessDenied || lastFailure == .preciseLocationOff { lastFailure = nil }
        }
        guard usesGPS, let projection = model.projection else { return }
        switch evaluate(update, projection: projection) {
        case .success(let fix): setFix(fix)
        case .failure(.outsideMap):
            clearFix(.outsideMap)
            isOutsideMap = update.location.map { $0.precision <= accessPointPrecision } ?? false
        case .failure(let newFailure):
            // The last position is kept for a while.
            if fix == nil { lastFailure = newFailure }
        case nil: break
        }
        if update.isStationary {
            // No more updates come until the device moves.
            expiry?.cancel()
            expiry = nil
        }
    }

    // MARK: - Wi-Fi

    /// Asks c3nav where the connected access point is, unless it's known already.
    private func updateAccessPoint() async {
        guard looksUpAccessPoint, let connectedAccessPoint else { return }
        let measurement = await connectedAccessPoint()
        guard !Task.isCancelled else { return }
        guard var measurement else {
            logAccessPoint(nil)
            accessPoint = nil
            accessPointFailed()
            return
        }
        // c3nav ignores weak signals, but this is about where the access point is.
        measurement.signalStrength = WiFiMeasurement.assumedSignalStrength
        let bssid = measurement.bssid
        logAccessPoint(measurement)
        let lookup: Lookup
        // Access points c3nav didn't know are asked about again after a while.
        if let known = lookups[bssid], known.position != nil || Date.now.timeIntervalSince(known.date) < 300 {
            lookup = known
        } else {
            let located: C3NavPosition?
            do {
                located = try await model.client.locate(wifi: [measurement])
            } catch {
                // Asked again next time.
                if !Task.isCancelled {
                    Self.logger.error("Couldn't ask c3nav about \(bssid): \(String(describing: error), privacy: .public)")
                    accessPoint = nil
                    accessPointFailed()
                }
                return
            }
            if let located {
                Self.logger.notice("c3nav knows \(bssid): level \(located.levelID, privacy: .public), \(String(describing: located.point)), \"\(located.subtitle)\"")
                if model.manifest?.levels.contains(where: { $0.id == located.levelID }) != true {
                    Self.logger.error("The map has no level \(located.levelID, privacy: .public)")
                }
            } else {
                Self.logger.notice("c3nav doesn't know \(bssid)")
            }
            lookup = Lookup(position: located, date: .now)
            lookups[bssid] = lookup
        }
        // It may have been switched off meanwhile.
        guard !Task.isCancelled, looksUpAccessPoint else { return }
        accessPoint = lookup.position.map { WiFiFix(position: $0, date: .now) }
        if accessPoint == nil { accessPointFailed() }
        if loop != nil { logPosition() }
    }

    /// Scans for the access points around, and asks c3nav where that is.
    private func updateScan() async {
        guard usesWiFi, let scanAccessPoints else { return }
        do {
            let measurements = try await scanAccessPoints()
            // GPS may have found out meanwhile that c3nav can't know them.
            guard !Task.isCancelled, usesWiFi, !(loop != nil && isOutsideMap) else { return }
            let located = measurements.isEmpty ? nil : try await model.client.locate(wifi: measurements)
            guard !Task.isCancelled, usesWiFi else { return }
            if let located {
                Self.logger.info("c3nav located the scan of \(measurements.count, privacy: .public) access points: level \(located.levelID, privacy: .public), \(String(describing: located.point))")
            } else {
                Self.logger.info("c3nav couldn't locate the scan of \(measurements.count, privacy: .public) access points")
            }
            scanned = located.map { WiFiFix(position: $0, date: .now) }
        } catch {
            guard !Task.isCancelled else { return }
            Self.logger.error("Couldn't locate with a scan: \(String(describing: error), privacy: .public)")
            // Single scans may fail, e.g. while Wi-Fi is busy.
            if let date = scanned?.date, loop == nil || .seconds(Date.now.timeIntervalSince(date)) > positionLifetime {
                scanned = nil
            }
        }
        if scanned == nil { wiFiFailed() }
        if loop != nil { logPosition() }
    }

    private func accessPointFailed() {
        // A scan may still find something.
        if scanAccessPoints == nil { wiFiFailed() }
    }

    /// Without a projection, or without GPS, there's nothing else to wait for.
    private func wiFiFailed() {
        if loop != nil, state == .running, model.manifest != nil, !usesGPS || model.projection == nil, lastFailure == nil {
            lastFailure = .noPosition
        }
    }

    /// The position from Wi-Fi, if it's on a level of the map.
    private var wiFiFix: WiFiFix? {
        located(scanned) ?? located(accessPoint)
    }

    /// Adds the precision. `nil` if it isn't on a level of the map.
    private func located(_ wiFiFix: WiFiFix?) -> WiFiFix? {
        guard var wiFiFix, model.manifest?.levels.contains(where: { $0.id == wiFiFix.position.levelID }) == true else { return nil }
        wiFiFix.position.precision = wiFiFix.position.precision ?? accessPointPrecision
        return wiFiFix
    }

    // MARK: - Logging

    private var wiFiDescription: String {
        let gps = usesGPS ? "" : ", GPS is off"
        if connectedAccessPoint == nil { return "isn't supported here\(gps)" }
        return (usesWiFi ? "is on" : "is off") + gps
    }

    private func log(_ update: GPSUpdate) {
        guard let location = update.location else {
            Self.logger.info("GPS: \(String(describing: update.authorization), privacy: .public), no location, unavailable: \(update.isUnavailable, privacy: .public)")
            return
        }
        let point = model.projection?.mapPoint(latitude: location.latitude, longitude: location.longitude)
        Self.logger.info("GPS: \(String(describing: update.authorization), privacy: .public), \(location.latitude), \(location.longitude) ±\(location.precision, privacy: .public) m, \(Date.now.timeIntervalSince(location.date), privacy: .public) s old, on the map: \(String(describing: point))")
    }

    private func logAccessPoint(_ measurement: WiFiMeasurement?) {
        let bssid = measurement?.bssid ?? "none"
        guard bssid != loggedAccessPoint else { return }
        loggedAccessPoint = bssid
        if let measurement {
            Self.logger.notice("Connected to \(bssid) of \"\(measurement.ssid)\"")
        } else {
            Self.logger.error("The system tells no access point: no Wi-Fi, no precise location, or no Access Wi-Fi Information capability")
        }
    }

    /// Logs where the position comes from, when that changes.
    private func logPosition() {
        let message: String
        if let current {
            let source = if current.position.isLevelAssumed {
                wiFiFix == nil ? "GPS, level assumed" : "GPS, level assumed as Wi-Fi is too far away"
            } else {
                fix.map { $0.point == current.position.point } == true ? "GPS, on the level from Wi-Fi" : located(scanned) != nil ? "the Wi-Fi scan" : "the access point"
            }
            message = "Position from \(source); level \(current.position.levelID)"
        } else {
            message = "No position: \(lastFailure.map { String(describing: $0) } ?? "still looking")"
        }
        guard message != loggedPosition else { return }
        loggedPosition = message
        Self.logger.notice("\(message, privacy: .public)")
    }

    // MARK: - Positions

    /// Combines GPS and Wi-Fi.
    private var current: (position: C3NavPosition, date: Date)? {
        guard let wiFiFix, let precision = wiFiFix.position.precision else {
            return fix.flatMap { fix in makePosition(fix).map { ($0, fix.date) } }
        }
        guard let fix else {
            return isOutsideMap ? nil : (wiFiFix.position, wiFiFix.date)
        }
        // Devices stay connected to an access point for a while when they move away. If GPS
        // is sure they did, the level isn't certain either.
        guard fix.point.distance(to: wiFiFix.position.point) <= fix.precision + 2 * precision else {
            return makePosition(fix).map { ($0, fix.date) }
        }
        guard fix.precision <= precision else {
            return (wiFiFix.position, wiFiFix.date)
        }
        return makePosition(fix, levelID: wiFiFix.position.levelID).map { ($0, fix.date) }
    }

    /// The map's projection, loading it if it isn't yet.
    private func knownProjection() async throws -> MapProjection? {
        if let projection = model.projection {
            return projection
        }
        return try await model.loadProjection()
    }

    /// The projection for GPS positions: `nil` without ``usesGPS``.
    private func gpsProjection() async throws -> MapProjection? {
        usesGPS ? try await knownProjection() : nil
    }

    /// - Returns: `nil` if there's none or GPS isn't used, but Wi-Fi is.
    private func loadedProjection() async throws -> MapProjection? {
        let projection = try await gpsProjection()
        guard model.manifest != nil, projection != nil || looksUpAccessPoint else {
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
        isOutsideMap = false
        lastFailure = nil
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
        isOutsideMap = false
        lastFailure = newFailure
    }

    /// - Parameter levelID: The level, if it's known.
    private func makePosition(_ fix: Fix, levelID: Int? = nil) -> C3NavPosition? {
        guard let manifest = model.manifest else { return nil }
        let knownLevel = levelID.flatMap { id in manifest.levels.first { $0.id == id } }
        guard let level = knownLevel ?? assumedLevel(in: manifest) else { return nil }
        var position = C3NavPosition(point: fix.point, assumedLevel: level, precision: fix.precision, grid: manifest.settings.grid)
        position.isLevelAssumed = knownLevel == nil
        return position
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

#if os(iOS)
/// The Wi-Fi access point the device is connected to, also on Mac Catalyst.
enum ConnectedAccessPoint {
    /// `nil` without Wi-Fi, the *Access Wi-Fi Information* capability or precise location.
    @MainActor
    static func current() async -> WiFiMeasurement? {
        // The system doesn't tell the signal strength here.
        await withCheckedContinuation { continuation in
            NEHotspotNetwork.fetchCurrent { network in
                continuation.resume(returning: network.flatMap { WiFiMeasurement(bssid: $0.bssid, ssid: $0.ssid) })
            }
        }
    }
}
#endif
