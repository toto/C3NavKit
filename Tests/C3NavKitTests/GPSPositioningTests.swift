import C3NavTestSupport
import Foundation
import Testing
@testable import C3NavCore
@testable import C3NavKit

/// Stands in for CoreLocation.
@MainActor
final class FakeGPS {
    private var continuations: [UUID: AsyncStream<GPSUpdate>.Continuation] = [:]
    private(set) var starts = 0
    private(set) var purposeKeys: [String?] = []

    var isRunning: Bool { !continuations.isEmpty }

    func updates(purposeKey: String?) -> AsyncStream<GPSUpdate> {
        starts += 1
        purposeKeys.append(purposeKey)
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: GPSUpdate.self)
        continuations[id] = continuation
        continuation.onTermination = { _ in
            Task { @MainActor in self.continuations[id] = nil }
        }
        return stream
    }

    func send(_ update: GPSUpdate) {
        continuations.values.forEach { $0.yield(update) }
    }

    /// Reports a point of the test projection.
    func report(east: Double, north: Double = 0, precision: Double = 5, age: TimeInterval = 0, isStationary: Bool = false) {
        send(GPSUpdate(location: .init(
            latitude: north / 110_574,
            longitude: 9 + east / 111_320,
            precision: precision,
            date: .now - age
        ), isStationary: isStationary))
    }
}

/// Stands in for the Wi-Fi the device is connected to.
@MainActor
final class FakeWiFi {
    var accessPoint = WiFiMeasurement(bssid: "0:1:2:3:4:5", ssid: "40C3")
    /// What a scan finds; `nil` if it fails.
    var scanned: [WiFiMeasurement]? = [
        WiFiMeasurement(bssid: "0:1:2:3:4:5", ssid: "40C3", signalStrength: -70)!,
        WiFiMeasurement(bssid: "0:1:2:3:4:6", ssid: "40C3", signalStrength: -50)!,
    ]
    var scanDuration: Duration = .zero
    private(set) var scans = 0

    func scan() async throws -> [WiFiMeasurement] {
        scans += 1
        try await Task.sleep(for: scanDuration)
        guard let scanned else { throw CocoaError(.featureUnsupported) }
        return scanned
    }
}

@MainActor
struct GPSPositioningTests {
    let server = FakeC3NavServer()
    let gps = FakeGPS()
    let wifi = FakeWiFi()

    init() {
        // The map's origin is at 0° N, 9° E.
        server.setResponse(
            Data(#"{"pipeline": "+proj=tmerc +lon_0=9 +ellps=WGS84"}"#.utf8),
            for: C3NavClient.Path.projection
        )
    }

    func makePositioning() async -> C3NavGPSPositioning {
        let model = C3NavMapModel(client: server.client, storage: .inMemory)
        await model.load()
        return C3NavGPSPositioning(model: model, updates: gps.updates)
    }

    /// Uses Wi-Fi, connected to an access point that c3nav knows on level 2, at (100, 80).
    func makeWiFiPositioning(isKnown: Bool = true, scans: Bool = false) async -> C3NavGPSPositioning {
        let found = Fixtures.locateFound
            .replacingOccurrences(of: #""level": 1"#, with: #""level": 2"#)
            .replacingOccurrences(of: "[191.53, 164.01]", with: "[100, 80]")
            .replacingOccurrences(of: #""precision": 3.25"#, with: #""precision": null"#)
        server.setResponse(Data((isKnown ? found : Fixtures.locateNotFound).utf8), for: C3NavClient.Path.locate)
        let model = C3NavMapModel(client: server.client, storage: .inMemory)
        await model.load()
        let positioning = C3NavGPSPositioning(model: model, updates: gps.updates, accessPoint: { [wifi] in wifi.accessPoint }, scan: scans ? wifi.scan : nil)
        positioning.accessPointInterval = .milliseconds(20)
        positioning.scanInterval = .milliseconds(20)
        positioning.usesWiFi = true
        return positioning
    }

    var lookups: Int { server.postedBodies(to: C3NavClient.Path.locate).count }

    /// Waits until a condition holds.
    func until(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    func expect(_ position: C3NavPosition?, x: Double, y: Double) {
        #expect(position.map { $0.point.distance(to: MapPoint(x: x, y: y)) < 1 } == true, "\(String(describing: position))")
    }

    // MARK: - Once

    @Test func requestsThePositionOnce() async throws {
        let positioning = await makePositioning()
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        gps.send(GPSUpdate(authorization: .notDetermined))
        try await until { positioning.state == .waitingForAuthorization }

        // Waits for a better position than the first.
        gps.report(east: 90, north: 50, precision: 60)
        try await until { positioning.state == .locating }
        gps.report(east: 100, north: 80, precision: 5)
        let position = try await request.value

        expect(position, x: 100, y: 80)
        #expect(position.precision == 5)
        #expect(position.levelID == 1)
        #expect(position.isLevelAssumed)
        #expect(positioning.position == position)
        #expect(positioning.state == .stopped)
        try await until { !gps.isRunning }
        // Nothing went to c3nav.
        #expect(server.postedBodies(to: C3NavClient.Path.locate).isEmpty)
    }

    @Test func takesTheBestPositionAfterTheTimeout() async throws {
        let positioning = await makePositioning()
        let request = Task { try await positioning.requestPosition(timeout: .milliseconds(300)) }
        try await until { gps.isRunning }
        gps.report(east: 100, precision: 40)
        gps.report(east: 200, precision: 70)
        gps.report(east: 300, precision: 500)
        gps.report(east: 400, precision: 5, age: 600)
        gps.report(east: 500, precision: -1)
        expect(try await request.value, x: 100, y: 0)
    }

    @Test func failsWithoutAGoodPosition() async throws {
        let positioning = await makePositioning()
        let request = Task { try await positioning.requestPosition(timeout: .milliseconds(100)) }
        try await until { gps.isRunning }
        gps.report(east: 100, precision: 500)
        await #expect(throws: C3NavGPSPositioning.Failure.noPosition) { try await request.value }
        #expect(positioning.position == nil)
        #expect(positioning.state == .stopped)
    }

    @Test func failsOutsideTheMap() async throws {
        let positioning = await makePositioning()
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        gps.report(east: 5000)
        await #expect(throws: C3NavGPSPositioning.Failure.outsideMap) { try await request.value }
    }

    @Test func failsWhenAccessIsDenied() async throws {
        let positioning = await makePositioning()
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        gps.send(GPSUpdate(authorization: .denied))
        await #expect(throws: C3NavGPSPositioning.Failure.locationAccessDenied) { try await request.value }
        #expect(positioning.state == .denied)
    }

    @Test func failsWithApproximateLocation() async throws {
        let positioning = await makePositioning()
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        gps.send(GPSUpdate(authorization: .reducedAccuracy))
        await #expect(throws: C3NavGPSPositioning.Failure.preciseLocationOff) { try await request.value }
        #expect(positioning.state == .reducedAccuracy)
    }

    @Test func asksForPreciseLocation() async throws {
        let positioning = await makePositioning()
        positioning.fullAccuracyPurposeKey = "Positioning"
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        #expect(gps.purposeKeys == ["Positioning"])
        gps.send(GPSUpdate(authorization: .reducedAccuracy))
        gps.send(GPSUpdate(authorization: .notDetermined))
        gps.report(east: 100)
        expect(try await request.value, x: 100, y: 0)
    }

    @Test func isUnavailableWithoutAProjection() async throws {
        server.setResponse(Data(#"{"pipeline": null}"#.utf8), for: C3NavClient.Path.projection)
        let positioning = await makePositioning()
        #expect(!positioning.isAvailable)
        await #expect(throws: C3NavGPSPositioning.Failure.unavailable) { try await positioning.requestPosition() }
        #expect(positioning.state == .unavailable)

        positioning.start()
        try await until { positioning.state == .unavailable }
        // Doesn't ask for location access in vain.
        #expect(gps.starts == 0)
    }

    @Test func cancelledRequestsStop() async throws {
        let positioning = await makePositioning()
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        request.cancel()
        await #expect(throws: CancellationError.self) { try await request.value }
        #expect(positioning.state == .stopped)
        try await until { !gps.isRunning }
    }

    // MARK: - Continuously

    @Test func followsThePosition() async throws {
        let positioning = await makePositioning()
        positioning.start()
        try await until { gps.isRunning }
        gps.report(east: 100)
        try await until { positioning.position != nil }
        expect(positioning.position, x: 100, y: 0)

        gps.report(east: 150)
        try await until { (positioning.position?.point.x ?? 0) > 140 }
        // A request takes the current position.
        expect(try await positioning.requestPosition(), x: 150, y: 0)
        #expect(gps.starts == 1)

        // Leaving the venue.
        gps.report(east: 5000)
        try await until { positioning.failure == .outsideMap }
        #expect(positioning.position == nil)
        #expect(positioning.state == .running)

        positioning.stop()
        #expect(positioning.state == .stopped)
        #expect(positioning.failure == nil)
        try await until { !gps.isRunning }
    }

    @Test func positionIsOnTheLevelShown() async throws {
        let positioning = await makePositioning()
        positioning.start()
        try await until { gps.isRunning }
        gps.report(east: 100)
        try await until { positioning.position != nil }
        #expect(positioning.position?.levelID == 1)
        positioning.model.selectedLevelID = 2
        #expect(positioning.position?.levelID == 2)
        #expect(positioning.position?.id.hasPrefix("c:1:") == true)
        positioning.stop()
    }

    @Test func oldPositionsExpireUnlessStationary() async throws {
        let positioning = await makePositioning()
        positioning.positionLifetime = .milliseconds(100)
        positioning.start()
        try await until { gps.isRunning }
        gps.report(east: 100)
        try await until { positioning.position != nil }
        try await until { positioning.position == nil }
        #expect(positioning.failure == .noPosition)

        gps.report(east: 100, isStationary: true)
        try await until { positioning.position != nil }
        try await Task.sleep(for: .milliseconds(300))
        #expect(positioning.position != nil)
        positioning.stop()
    }

    @Test func resumesWhenAccessIsAllowedLater() async throws {
        let positioning = await makePositioning()
        positioning.start()
        try await until { gps.isRunning }
        gps.send(GPSUpdate(authorization: .denied))
        try await until { positioning.state == .denied }
        gps.report(east: 100)
        try await until { positioning.position != nil }
        #expect(positioning.state == .running)
        #expect(positioning.failure == nil)
        positioning.stop()
    }

    // MARK: - Wi-Fi

    @Test func wiFiIsOffByDefault() async throws {
        let positioning = await makeWiFiPositioning()
        positioning.usesWiFi = false
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        gps.report(east: 100, north: 80)
        #expect(try await request.value.isLevelAssumed)
        #expect(lookups == 0)
    }

    @Test func theAccessPointTellsTheLevel() async throws {
        let positioning = await makeWiFiPositioning()
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        gps.report(east: 110, north: 80, precision: 10)
        let position = try await request.value
        // GPS is more precise than the access point.
        expect(position, x: 110, y: 80)
        #expect(position.precision == 10)
        #expect(position.levelID == 2)
        #expect(!position.isLevelAssumed)
        #expect(position.id.hasPrefix("c:1:"))
    }

    @Test func impreciseGPSGivesWayToTheAccessPoint() async throws {
        let positioning = await makeWiFiPositioning()
        let request = Task { try await positioning.requestPosition(timeout: .milliseconds(300)) }
        try await until { gps.isRunning }
        gps.report(east: 150, north: 80, precision: 80)
        let position = try await request.value
        expect(position, x: 100, y: 80)
        #expect(position.precision == 30)
        #expect(position.levelID == 2)
    }

    @Test func knownAccessPointsDontWaitForGPS() async throws {
        let positioning = await makeWiFiPositioning()
        positioning.gpsGracePeriod = .milliseconds(50)
        let start = ContinuousClock.now
        let request = Task { try await positioning.requestPosition(timeout: .seconds(20)) }
        try await until { gps.isRunning }
        // As seen inside at 40C3.
        gps.report(east: 110, north: 80, precision: 2000)
        gps.send(GPSUpdate(isUnavailable: true))
        expect(try await request.value, x: 100, y: 80)
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test func farAwayAccessPointsAreIgnored() async throws {
        let positioning = await makeWiFiPositioning()
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        gps.report(east: 300, north: 80, precision: 5)
        let position = try await request.value
        expect(position, x: 300, y: 80)
        #expect(position.levelID == 1)
        #expect(position.isLevelAssumed)
    }

    @Test func unknownAccessPointsChangeNothing() async throws {
        let positioning = await makeWiFiPositioning(isKnown: false)
        positioning.start()
        try await until { gps.isRunning }
        gps.report(east: 100, north: 80)
        try await until { positioning.position != nil && lookups == 1 }
        try await Task.sleep(for: .milliseconds(150))
        #expect(positioning.position?.isLevelAssumed == true)
        // c3nav isn't asked again and again.
        #expect(lookups == 1)
        positioning.stop()
    }

    @Test func wiFiWorksWithoutAProjection() async throws {
        server.setResponse(Data(#"{"pipeline": null}"#.utf8), for: C3NavClient.Path.projection)
        let positioning = await makeWiFiPositioning()
        #expect(positioning.isAvailable)
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        gps.report(east: 0)
        expect(try await request.value, x: 100, y: 80)
        positioning.usesWiFi = false
        #expect(!positioning.isAvailable)
        #expect(positioning.position == nil)
    }

    @Test func wiFiOnlyIgnoresGPS() async throws {
        let positioning = await makeWiFiPositioning()
        positioning.usesGPS = false
        #expect(positioning.isAvailable)
        let request = Task { try await positioning.requestPosition() }
        // Still runs, for location access.
        try await until { gps.isRunning }
        gps.report(east: 110, north: 80, precision: 2)
        let position = try await request.value
        expect(position, x: 100, y: 80)
        #expect(position.levelID == 2)
        #expect(position.precision == 30)
    }

    @Test func wiFiOnlyFailsWithoutAKnownAccessPoint() async throws {
        let positioning = await makeWiFiPositioning(isKnown: false)
        positioning.usesGPS = false
        let request = Task { try await positioning.requestPosition(timeout: .seconds(20)) }
        try await until { gps.isRunning }
        gps.report(east: 100, north: 80)
        await #expect(throws: C3NavGPSPositioning.Failure.noPosition) { try await request.value }
    }

    @Test func wiFiOnlyFollowsTheAccessPoint() async throws {
        let positioning = await makeWiFiPositioning()
        positioning.usesGPS = false
        positioning.start()
        try await until { gps.isRunning }
        gps.report(east: 110, north: 80, precision: 2)
        try await until { positioning.position?.levelID == 2 }
        expect(positioning.position, x: 100, y: 80)
        // GPS being sure that it's somewhere else changes nothing.
        gps.report(east: 5000)
        try await Task.sleep(for: .milliseconds(100))
        expect(positioning.position, x: 100, y: 80)
        positioning.stop()
    }

    @Test func neitherGPSNorWiFiIsUnavailable() async throws {
        let positioning = await makePositioning()
        #expect(positioning.isAvailable)
        positioning.usesGPS = false
        #expect(!positioning.isAvailable)
        await #expect(throws: C3NavGPSPositioning.Failure.unavailable) { try await positioning.requestPosition() }
    }

    // MARK: - Wi-Fi scans

    @Test func requestsScan() async throws {
        let positioning = await makeWiFiPositioning(scans: true)
        wifi.accessPoint = nil
        positioning.gpsGracePeriod = .milliseconds(20)
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        #expect(wifi.scans == 0)
        gps.report(east: 110, north: 80, precision: 80)
        let position = try await request.value
        expect(position, x: 100, y: 80)
        #expect(position.levelID == 2)
        #expect(position.precision == 30)
        #expect(wifi.scans == 1)
        let body = try #require(server.postedBodies(to: C3NavClient.Path.locate).first)
        let peers = try #require((JSONSerialization.jsonObject(with: body) as? [String: Any])?["wifi_peers"] as? [[String: Any]])
        #expect(peers.map { $0["rssi"] as? Int } == [-70, -50])
    }

    @Test func goodGPSDoesntWaitForTheScan() async throws {
        let positioning = await makeWiFiPositioning(scans: true)
        wifi.scanDuration = .seconds(20)
        let request = Task { try await positioning.requestPosition(timeout: .seconds(15)) }
        let start = ContinuousClock.now
        try await until { gps.isRunning }
        gps.report(east: 110, north: 80, precision: 10)
        let position = try await request.value
        expect(position, x: 110, y: 80)
        #expect(position.levelID == 2)
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test func slowScansGiveWayToTheAccessPoint() async throws {
        let positioning = await makeWiFiPositioning(scans: true)
        wifi.scanDuration = .seconds(20)
        let request = Task { try await positioning.requestPosition(timeout: .milliseconds(500)) }
        try await until { gps.isRunning }
        gps.report(east: 110, north: 80, precision: 80)
        expect(try await request.value, x: 100, y: 80)
    }

    @Test func failedScansChangeNothing() async throws {
        let positioning = await makeWiFiPositioning(scans: true)
        wifi.accessPoint = nil
        wifi.scanned = nil
        let request = Task { try await positioning.requestPosition() }
        try await until { gps.isRunning }
        gps.report(east: 110, north: 80, precision: 10)
        let position = try await request.value
        expect(position, x: 110, y: 80)
        #expect(position.isLevelAssumed)
        #expect(lookups == 0)
    }

    @Test func scansWhileRunning() async throws {
        let positioning = await makeWiFiPositioning(scans: true)
        wifi.accessPoint = nil
        positioning.start()
        try await until { gps.isRunning }
        gps.send(GPSUpdate(authorization: .notDetermined))
        try await Task.sleep(for: .milliseconds(100))
        // Not before location access is allowed.
        #expect(wifi.scans == 0)
        gps.send(GPSUpdate(isUnavailable: true))
        try await until { positioning.position?.levelID == 2 && wifi.scans > 1 }

        // Nothing goes to c3nav from elsewhere.
        gps.report(east: 5000)
        try await until { positioning.failure == .outsideMap }
        try await Task.sleep(for: .milliseconds(100))
        let scans = wifi.scans
        try await Task.sleep(for: .milliseconds(100))
        #expect(wifi.scans == scans)

        positioning.stop()
        #expect(positioning.position == nil)
    }

    @Test func followsTheAccessPoint() async throws {
        let positioning = await makeWiFiPositioning()
        positioning.start()
        // Also without GPS.
        try await until { positioning.position?.levelID == 2 }
        #expect(positioning.failure == nil)

        // Disconnected.
        let accessPoint = wifi.accessPoint
        wifi.accessPoint = nil
        try await until { positioning.position == nil }
        wifi.accessPoint = accessPoint
        try await until { positioning.position != nil }
        #expect(lookups == 1)

        // GPS is sure that it's somewhere else.
        try await until { gps.isRunning }
        gps.report(east: 5000)
        try await until { positioning.failure == .outsideMap }
        #expect(positioning.position == nil)

        positioning.stop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(positioning.position == nil)
        #expect(positioning.state == .stopped)
    }

    // MARK: - Model

    @Test func projectionWorksOffline() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        let online = C3NavMapModel(client: server.client, storage: .file(file))
        await online.load()
        #expect(online.projection != nil)

        server.isOffline = true
        let offline = C3NavMapModel(client: server.client, storage: .file(file))
        await offline.load()
        #expect(offline.projection == online.projection)
    }

    @Test func mapLoadsWithoutTheProjection() async {
        server.setResponse(Data(), status: 500, for: C3NavClient.Path.projection)
        let model = C3NavMapModel(client: server.client, storage: .inMemory)
        await model.load()
        #expect(model.manifest != nil)
        #expect(model.locations != nil)
        #expect(model.refreshError == nil)
        #expect(model.projection == nil)
    }
}
