import C3NavTestSupport
import Foundation
import Testing
@testable import C3NavCore
@testable import C3NavKit

/// Stands in for CoreLocation.
@MainActor
final class FakeBeaconRanger: BeaconRanger {
    var isAvailable = true
    var authorization: BeaconRangingAuthorization
    var events: (@MainActor (BeaconRangingEvent) -> Void)?
    private(set) var authorizationRequests = 0
    private(set) var fullAccuracyRequests: [String] = []
    /// What people answer when asked for precise location.
    var fullAccuracyAnswer: BeaconRangingAuthorization = .authorized
    private(set) var isRanging = false
    private(set) var rangingStarts = 0

    init(authorization: BeaconRangingAuthorization = .authorized) {
        self.authorization = authorization
    }

    func requestAuthorization() {
        authorizationRequests += 1
    }

    func requestFullAccuracy(purposeKey: String) async {
        fullAccuracyRequests.append(purposeKey)
        authorization = fullAccuracyAnswer
    }

    func startRanging(_ uuids: [UUID]) {
        isRanging = true
        rangingStarts += 1
    }

    func stopRanging(_ uuids: [UUID]) {
        isRanging = false
    }

    /// People answer the location access prompt.
    func answer(_ authorization: BeaconRangingAuthorization) {
        self.authorization = authorization
        events?(.authorizationChanged)
    }

    func range(_ measurements: [IBeaconMeasurement]) {
        events?(.ranged(measurements))
    }
}

@MainActor
struct BeaconPositioningTests {
    let server = FakeC3NavServer()
    let start = Date(timeIntervalSinceReferenceDate: 0)
    let beacon = IBeaconMeasurement(uuid: IBeaconMeasurement.c3navUUID, major: 1, minor: 42, distance: 2)

    func makePositioning(_ ranger: FakeBeaconRanger = FakeBeaconRanger()) -> C3NavBeaconPositioning {
        let positioning = C3NavBeaconPositioning(client: server.client) { ranger }
        positioning.positionLifetime = .seconds(60)
        return positioning
    }

    /// Waits until a condition holds.
    func until(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    // MARK: - Once

    @Test func requestsThePositionOnce() async throws {
        server.setResponse(Data(Fixtures.locateFound.utf8), for: C3NavClient.Path.locate)
        let ranger = FakeBeaconRanger(authorization: .notDetermined)
        let positioning = makePositioning(ranger)

        async let request = positioning.requestPosition(scanDuration: .milliseconds(100))
        try await until { ranger.authorizationRequests == 1 }
        #expect(positioning.state == .waitingForAuthorization)
        #expect(!ranger.isRanging)

        ranger.answer(.authorized)
        try await until { ranger.isRanging }
        #expect(positioning.state == .locating)
        ranger.range([beacon])

        let position = try await request
        #expect(position?.levelPoint == LevelPoint(levelID: 1, point: MapPoint(x: 191.53, y: 164.01)))
        #expect(positioning.position == position)
        // Done: no more ranging or requests.
        #expect(!ranger.isRanging)
        #expect(positioning.state == .stopped)
        #expect(server.postedBodies(to: C3NavClient.Path.locate).count == 1)
    }

    @Test func requestFailsWhenAccessIsDenied() async throws {
        let ranger = FakeBeaconRanger(authorization: .notDetermined)
        let positioning = makePositioning(ranger)

        let request = Task { try await positioning.requestPosition(scanDuration: .milliseconds(10)) }
        try await until { ranger.authorizationRequests == 1 }
        ranger.answer(.denied)
        await #expect(throws: C3NavBeaconPositioning.Failure.locationAccessDenied) { try await request.value }
        #expect(positioning.state == .denied)
        #expect(ranger.rangingStarts == 0)
    }

    @Test func requestAsksForPreciseLocation() async throws {
        server.setResponse(Data(Fixtures.locateFound.utf8), for: C3NavClient.Path.locate)
        let ranger = FakeBeaconRanger(authorization: .reducedAccuracy)
        let positioning = makePositioning(ranger)
        positioning.fullAccuracyPurposeKey = "Positioning"

        async let request = positioning.requestPosition(scanDuration: .milliseconds(100))
        try await until { ranger.isRanging }
        #expect(ranger.fullAccuracyRequests == ["Positioning"])
        ranger.range([beacon])
        #expect(try await request != nil)
    }

    @Test func requestAsksForPreciseLocationAfterApproximateWasAllowed() async throws {
        server.setResponse(Data(Fixtures.locateFound.utf8), for: C3NavClient.Path.locate)
        let ranger = FakeBeaconRanger(authorization: .notDetermined)
        let positioning = makePositioning(ranger)
        positioning.fullAccuracyPurposeKey = "Positioning"

        async let request = positioning.requestPosition(scanDuration: .milliseconds(100))
        try await until { ranger.authorizationRequests == 1 }
        ranger.answer(.reducedAccuracy)
        try await until { ranger.isRanging }
        #expect(ranger.fullAccuracyRequests == ["Positioning"])
        ranger.range([beacon])
        #expect(try await request != nil)
    }

    @Test func requestFailsWhenPreciseLocationIsDeclined() async throws {
        let ranger = FakeBeaconRanger(authorization: .reducedAccuracy)
        ranger.fullAccuracyAnswer = .reducedAccuracy
        let positioning = makePositioning(ranger)
        positioning.fullAccuracyPurposeKey = "Positioning"

        await #expect(throws: C3NavBeaconPositioning.Failure.preciseLocationOff) {
            try await positioning.requestPosition(scanDuration: .milliseconds(10))
        }
        #expect(ranger.fullAccuracyRequests == ["Positioning"])
        #expect(positioning.state == .reducedAccuracy)
        #expect(ranger.rangingStarts == 0)
    }

    @Test func requestFailsWithApproximateLocationWithoutPurposeKey() async throws {
        let ranger = FakeBeaconRanger(authorization: .reducedAccuracy)
        let positioning = makePositioning(ranger)

        await #expect(throws: C3NavBeaconPositioning.Failure.preciseLocationOff) {
            try await positioning.requestPosition(scanDuration: .milliseconds(10))
        }
        #expect(ranger.fullAccuracyRequests.isEmpty)
        #expect(positioning.state == .reducedAccuracy)
    }

    @Test func requestFailsWithoutBeacons() async throws {
        let ranger = FakeBeaconRanger()
        let positioning = makePositioning(ranger)
        await #expect(throws: C3NavBeaconPositioning.Failure.noBeaconsInRange) {
            try await positioning.requestPosition(scanDuration: .milliseconds(10))
        }
        #expect(server.postedBodies(to: C3NavClient.Path.locate).isEmpty)
        #expect(!ranger.isRanging)
        #expect(positioning.state == .stopped)
    }

    @Test func requestFailsWhereBeaconsCantBeRanged() async throws {
        let ranger = FakeBeaconRanger()
        ranger.isAvailable = false
        let positioning = makePositioning(ranger)
        await #expect(throws: C3NavBeaconPositioning.Failure.unavailable) {
            try await positioning.requestPosition(scanDuration: .milliseconds(10))
        }
        #expect(positioning.state == .unavailable)
    }

    @Test func requestReturnsNilWhenC3navCantTell() async throws {
        server.setResponse(Data(Fixtures.locateNotFound.utf8), for: C3NavClient.Path.locate)
        let ranger = FakeBeaconRanger()
        let positioning = makePositioning(ranger)

        async let request = positioning.requestPosition(scanDuration: .milliseconds(100))
        try await until { ranger.isRanging }
        ranger.range([beacon])
        #expect(try await request == nil)
    }

    @Test func cancellingTheRequestStopsRanging() async throws {
        let ranger = FakeBeaconRanger()
        let positioning = makePositioning(ranger)

        let request = Task { try await positioning.requestPosition(scanDuration: .seconds(30)) }
        try await until { ranger.isRanging }
        request.cancel()
        await #expect(throws: CancellationError.self) { try await request.value }
        #expect(!ranger.isRanging)
        #expect(positioning.state == .stopped)
    }

    @Test func requestWhileRunningAsksRightAway() async throws {
        server.setResponse(Data(Fixtures.locateFound.utf8), for: C3NavClient.Path.locate)
        let ranger = FakeBeaconRanger()
        let positioning = makePositioning(ranger)
        positioning.interval = .seconds(30)
        positioning.start()
        try await until { positioning.state == .running }
        ranger.range([beacon])

        // Would take 30 s if it scanned first.
        let position = try await positioning.requestPosition(scanDuration: .seconds(30))
        #expect(position != nil)
        // Still running, and ranging only once.
        #expect(positioning.state == .running)
        #expect(ranger.isRanging)
        #expect(ranger.rangingStarts == 1)

        positioning.stop()
        try await until { !ranger.isRanging }
    }

    @Test func simulatedBeaconsGoThroughTheWholeFlow() async throws {
        server.setResponse(Data(Fixtures.locateFound.utf8), for: C3NavClient.Path.locate)
        let ranger = SimulatedBeaconRanger(beacons: C3NavBeaconPositioning.simulatedBeacons, interval: .milliseconds(20))
        let positioning = C3NavBeaconPositioning(client: server.client) { ranger }

        let position = try await positioning.requestPosition(scanDuration: .milliseconds(100))
        #expect(position != nil)
        #expect(!ranger.isRanging)
        let body = try #require(server.postedBodies(to: C3NavClient.Path.locate).first)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let peers = try #require(json["ibeacon_peers"] as? [[String: Any]])
        #expect(peers.compactMap { $0["minor"] as? Int } == [1, 2, 3])
    }

    // MARK: - Continuously

    @Test func runsUntilStopped() async throws {
        server.setResponse(Data(Fixtures.locateFound.utf8), for: C3NavClient.Path.locate)
        let ranger = FakeBeaconRanger()
        let positioning = makePositioning(ranger)
        positioning.interval = .milliseconds(20)
        positioning.start()
        try await until { ranger.isRanging }
        ranger.range([beacon])
        try await until { server.postedBodies(to: C3NavClient.Path.locate).count >= 2 }
        #expect(positioning.state == .running)
        #expect(positioning.position != nil)

        positioning.stop()
        #expect(positioning.state == .stopped)
        #expect(positioning.position == nil)
        try await until { !ranger.isRanging }
    }

    @Test func startsRunningWhenAllowedInSettings() async throws {
        let ranger = FakeBeaconRanger(authorization: .denied)
        let positioning = makePositioning(ranger)
        positioning.start()
        try await until { positioning.state == .denied }

        ranger.answer(.authorized)
        try await until { positioning.state == .running }
        #expect(ranger.isRanging)
        positioning.stop()
    }

    @Test func stopsRunningWhenPreciseLocationEndsAndResumesWhenItIsBack() async throws {
        let ranger = FakeBeaconRanger()
        let positioning = makePositioning(ranger)
        positioning.start()
        try await until { positioning.state == .running }

        // Temporary precise location ends with the app session.
        ranger.answer(.reducedAccuracy)
        #expect(positioning.state == .reducedAccuracy)
        try await until { !ranger.isRanging }

        ranger.answer(.authorized)
        try await until { positioning.state == .running }
        #expect(ranger.isRanging)
        positioning.stop()
    }

    @Test func locatesWithRecentBeacons() async throws {
        server.setResponse(Data(Fixtures.locateFound.utf8), for: C3NavClient.Path.locate)
        let positioning = makePositioning()
        positioning.record([beacon], at: start)
        _ = try await positioning.locate(at: start + 2)

        #expect(positioning.position?.levelPoint == LevelPoint(levelID: 1, point: MapPoint(x: 191.53, y: 164.01)))
        #expect(positioning.positionDate == start + 2)
        #expect(positioning.beacons.map(\.lastSeenAgo) == [.seconds(2)])
        #expect(positioning.beacons.map(\.movedSince) == [3])
        #expect(positioning.lastError == nil)
    }

    @Test func keepsThePositionForAWhile() async throws {
        server.setResponse(Data(Fixtures.locateFound.utf8), for: C3NavClient.Path.locate)
        let positioning = makePositioning()
        positioning.record([beacon], at: start)
        _ = try await positioning.locate(at: start)

        // c3nav can't tell for a moment.
        server.setResponse(Data(Fixtures.locateNotFound.utf8), for: C3NavClient.Path.locate)
        positioning.record([beacon], at: start + 30)
        _ = try await positioning.locate(at: start + 30)
        #expect(positioning.position != nil)

        // No beacons in range: no request, but the position expires.
        _ = try? await positioning.locate(at: start + 59)
        #expect(positioning.position != nil)
        _ = try? await positioning.locate(at: start + 60)
        #expect(positioning.position == nil)
        #expect(positioning.positionDate == nil)
        #expect(server.postedBodies(to: C3NavClient.Path.locate).count == 2)
    }

    @Test func keepsThePositionWhenOffline() async throws {
        server.setResponse(Data(Fixtures.locateFound.utf8), for: C3NavClient.Path.locate)
        let positioning = makePositioning()
        positioning.record([beacon], at: start)
        _ = try await positioning.locate(at: start)

        server.isOffline = true
        positioning.record([beacon], at: start + 10)
        _ = try? await positioning.locate(at: start + 10)
        #expect(positioning.position != nil)
        #expect(positioning.lastError != nil)

        server.isOffline = false
        positioning.record([beacon], at: start + 20)
        _ = try await positioning.locate(at: start + 20)
        #expect(positioning.lastError == nil)
        #expect(positioning.positionDate == start + 20)
    }

    @Test func errorMessagesAreLocalized() throws {
        #expect(C3NavBeaconPositioning.Failure.noBeaconsInRange.errorDescription == "No beacons are in range.")
        let german = try #require(KitResources.bundle.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(german.localizedString(forKey: "No beacons are in range.", value: nil, table: nil) == "Keine Beacons in Reichweite.")
        let preciseLocationOff = try #require(C3NavBeaconPositioning.Failure.preciseLocationOff.errorDescription)
        #expect(german.localizedString(forKey: preciseLocationOff, value: nil, table: nil) != preciseLocationOff)
    }
}

#if os(iOS) || os(macOS)
import CoreLocation

/// An app's own location manager delegate.
final class AppLocationDelegate: NSObject, CLLocationManagerDelegate {
    var authorizationChanges = 0
    var locationUpdates = 0

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationChanges += 1
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        locationUpdates += 1
    }
}

@MainActor
struct InjectedLocationManagerTests {
    @Test func passesCallbacksOnToTheAppsDelegate() {
        let manager = CLLocationManager()
        let appDelegate = AppLocationDelegate()
        manager.delegate = appDelegate
        let ranger = CoreLocationBeaconRanger(manager: manager)
        var events = 0
        ranger.events = { _ in events += 1 }

        #expect(manager.delegate !== appDelegate)
        // Also the callbacks positioning doesn't use.
        #expect(manager.delegate?.responds(to: #selector(CLLocationManagerDelegate.locationManager(_:didUpdateLocations:))) == true)
        #expect(manager.delegate?.responds(to: #selector(CLLocationManagerDelegate.locationManager(_:didEnterRegion:))) == false)
        manager.delegate?.locationManager?(manager, didUpdateLocations: [])
        manager.delegate?.locationManagerDidChangeAuthorization?(manager)

        #expect(appDelegate.locationUpdates == 1)
        #expect(appDelegate.authorizationChanges == 1)
        #expect(events == 1)
    }

    @Test func givesTheDelegateBackWhenDone() {
        let manager = CLLocationManager()
        let appDelegate = AppLocationDelegate()
        manager.delegate = appDelegate
        var ranger: CoreLocationBeaconRanger? = CoreLocationBeaconRanger(manager: manager)
        #expect(manager.delegate !== appDelegate)
        _ = ranger
        ranger = nil
        #expect(manager.delegate === appDelegate)
    }

    @Test func keepsADelegateSetLater() {
        let manager = CLLocationManager()
        let ranger = CoreLocationBeaconRanger(manager: manager)
        let appDelegate = AppLocationDelegate()
        manager.delegate = appDelegate

        // Ranging takes the delegate back and passes callbacks on to the new one.
        ranger.startRanging([IBeaconMeasurement.c3navUUID])
        #expect(manager.delegate !== appDelegate)
        manager.delegate?.locationManager?(manager, didUpdateLocations: [])
        #expect(appDelegate.locationUpdates == 1)
        ranger.stopRanging([IBeaconMeasurement.c3navUUID])
    }

    @Test func positioningUsesTheAppsManager() {
        let manager = CLLocationManager()
        let positioning = C3NavBeaconPositioning(client: C3NavClient(baseURL: URL(string: "https://example.test")!), locationManager: manager)
        // Nothing happens until positioning is used.
        #expect(manager.delegate == nil)
        _ = positioning
    }

    /// Regression: reading `major`/`minor` broke the Mac Catalyst build, whose SDK lacks them.
    @Test func tellsWholeUUIDConstraintsApart() {
        let uuid = IBeaconMeasurement.c3navUUID
        #expect(CLBeaconIdentityConstraint(uuid: uuid).matchesWholeUUID)
        #expect(!CLBeaconIdentityConstraint(uuid: uuid, major: 1).matchesWholeUUID)
        #expect(!CLBeaconIdentityConstraint(uuid: uuid, major: 1, minor: 2).matchesWholeUUID)
        #expect(CoreLocationBeaconRanger.isWholeUUID(CLBeaconIdentityConstraint(uuid: uuid), uuid))
        #expect(!CoreLocationBeaconRanger.isWholeUUID(CLBeaconIdentityConstraint(uuid: UUID()), uuid))
    }
}
#endif
