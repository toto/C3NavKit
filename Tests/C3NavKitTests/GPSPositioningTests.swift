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

@MainActor
struct GPSPositioningTests {
    let server = FakeC3NavServer()
    let gps = FakeGPS()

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
