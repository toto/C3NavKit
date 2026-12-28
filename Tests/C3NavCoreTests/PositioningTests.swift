import C3NavTestSupport
import Foundation
import Testing
@testable import C3NavCore

struct PositioningTests {
    let server = FakeC3NavServer()
    let uuid = IBeaconMeasurement.c3navUUID

    @Test func sendsIBeaconsAsC3navExpectsThem() async throws {
        server.setResponse(Data(Fixtures.locateNotFound.utf8), for: C3NavClient.Path.locate)
        _ = try await server.client.locate(ibeacons: [
            IBeaconMeasurement(uuid: uuid, major: 1, minor: 42, distance: 2.5, lastSeenAgo: .milliseconds(1200), movedSince: 1.8),
            IBeaconMeasurement(uuid: uuid, major: 1, minor: 43),
        ])

        let body = try #require(server.postedBodies(to: C3NavClient.Path.locate).first)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect((json["wifi_peers"] as? [Any])?.isEmpty == true)
        let peers = try #require(json["ibeacon_peers"] as? [[String: Any]])
        #expect(peers.count == 2)
        #expect(peers[0]["uuid"] as? String == "a142621a-2f42-09b3-245b-e1ac6356e9b0")
        #expect(peers[0]["major"] as? Int == 1)
        #expect(peers[0]["minor"] as? Int == 42)
        #expect(peers[0]["distance"] as? Double == 2.5)
        #expect(peers[0]["last_seen_ago"] as? Int == 1200)
        #expect(peers[0]["moved_since"] as? Double == 1.8)
        // Unknown values are left out; c3nav takes them as null.
        #expect(peers[1].keys.sorted() == ["major", "minor", "uuid"])
    }

    @Test func sendsWiFiAccessPointsAsC3navExpectsThem() async throws {
        server.setResponse(Data(Fixtures.locateFound.utf8), for: C3NavClient.Path.locate)
        let accessPoint = try #require(WiFiMeasurement(bssid: "0:1A:2b:3:4:5", ssid: "40C3"))
        let position = try await server.client.locate(wifi: [accessPoint])
        #expect(position?.levelID == 1)

        let body = try #require(server.postedBodies(to: C3NavClient.Path.locate).first)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect((json["ibeacon_peers"] as? [Any])?.isEmpty == true)
        let peers = try #require(json["wifi_peers"] as? [[String: Any]])
        #expect(peers.count == 1)
        #expect(peers[0].keys.sorted() == ["bssid", "rssi", "ssid"])
        #expect(peers[0]["bssid"] as? String == "00:1a:2b:03:04:05")
        #expect(peers[0]["ssid"] as? String == "40C3")
        #expect(peers[0]["rssi"] as? Int == -50)
    }

    @Test(arguments: ["", "00:00:00:00:00:00", "1:2:3:4:5", "1:2:3:4:5:6:7", "1:2:3:4:5:6:", "1:2:3:4:5:xy", "001:2:3:4:5:6"])
    func invalidBSSIDsAreRejected(bssid: String) {
        #expect(WiFiMeasurement(bssid: bssid, ssid: "40C3") == nil)
    }

    @Test func decodesThePosition() async throws {
        server.setResponse(Data(Fixtures.locateFound.utf8), for: C3NavClient.Path.locate)
        let position = try #require(try await server.client.locate(ibeacons: [IBeaconMeasurement(uuid: uuid, major: 1, minor: 42, distance: 1)]))

        #expect(position.id == "c:0:191.53:164.01")
        #expect(position.title == "Coordinates")
        #expect(position.subtitle == "Hall H, B8, Level 0")
        #expect(position.levelPoint == LevelPoint(levelID: 1, point: MapPoint(x: 191.53, y: 164.01)))
        #expect(position.precision == 3.25)
        // Older instances don't send these.
        #expect(position.precisionY == nil)
        #expect(position.precisionRotation == nil)
        #expect(position.precisionZ == nil)
        #expect(position.spaceID == 500)
        #expect(position.areaIDs == [12, 13])
        #expect(position.gridSquare == "B8")
        #expect(position.nearAreaID == 12)
        #expect(position.nearPOIID == 631)
        #expect(position.nearbyIDs == [631, 646])
        #expect(position.altitude == 0.5)
    }

    @Test func decodesThePrecisionEllipse() throws {
        let position = try #require(try C3NavClient.position(from: Data(Fixtures.locateFoundWithEllipse.utf8)))
        #expect(position.precision == 3.25)
        #expect(position.precisionY == 1.5)
        #expect(position.precisionRotation == 0.75)
        #expect(position.precisionZ == 2)
    }

    @Test func guestsLocateWithASessionKey() async throws {
        server.setResponse(Data(Fixtures.locateNotFound.utf8), for: C3NavClient.Path.locate)
        let client = server.client
        _ = try await client.locate(ibeacons: [IBeaconMeasurement(uuid: uuid, major: 1, minor: 42)])
        _ = try await client.locate(ibeacons: [IBeaconMeasurement(uuid: uuid, major: 1, minor: 42)])

        // One key for both; c3nav rejects requests for a key that come with one.
        #expect(server.requests.map { $0.url!.path() } == ["/api/v2/auth/session/", "/api/v2/positioning/locate/", "/api/v2/positioning/locate/"])
        #expect(server.requests.map { $0.value(forHTTPHeaderField: "X-API-Key") } == [nil, "session:guest", "session:guest"])
    }

    @Test func ownKeysAreUsedToLocate() async throws {
        server.setResponse(Data(Fixtures.locateNotFound.utf8), for: C3NavClient.Path.locate)
        var client = server.client
        client.apiKey = "secret:mine"
        _ = try await client.locate(ibeacons: [IBeaconMeasurement(uuid: uuid, major: 1, minor: 42)])
        #expect(server.requests.map { $0.value(forHTTPHeaderField: "X-API-Key") } == ["secret:mine"])
    }

    @Test func noPositionIsNil() async throws {
        server.setResponse(Data(Fixtures.locateNotFound.utf8), for: C3NavClient.Path.locate)
        let position = try await server.client.locate(ibeacons: [IBeaconMeasurement(uuid: uuid, major: 1, minor: 42)])
        #expect(position == nil)
    }

    @Test func outsideTheGridHasNoSquare() throws {
        let json = Fixtures.locateFound.replacingOccurrences(of: #""grid_square": "B8""#, with: #""grid_square": """#)
        let position = try #require(try C3NavClient.position(from: Data(json.utf8)))
        #expect(position.gridSquare == nil)
    }

    @Test func unknownDistancesAreLeftOut() {
        // CoreLocation reports -1 when it can't tell.
        #expect(IBeaconMeasurement(uuid: uuid, major: 0, minor: 0, distance: -1).distance == nil)
        #expect(IBeaconMeasurement(uuid: uuid, major: 0, minor: 0, distance: .infinity).distance == nil)
        #expect(IBeaconMeasurement(uuid: uuid, major: 0, minor: 0, distance: 0).distance == 0)
    }

    @Test func sightingsKeepTheLatestOfEachBeacon() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var sightings = IBeaconSightings(maximumAge: .seconds(10))
        sightings.record([
            IBeaconMeasurement(uuid: uuid, major: 1, minor: 1, distance: 8),
            IBeaconMeasurement(uuid: uuid, major: 1, minor: 2, distance: 3),
        ], at: start)
        sightings.record([IBeaconMeasurement(uuid: uuid, major: 1, minor: 1, distance: 2)], at: start + 4)

        let measurements = sightings.measurements(at: start + 5)
        // Closest first, each with its latest distance and how long ago it was seen.
        #expect(measurements.map(\.minor) == [1, 2])
        #expect(measurements.map(\.distance) == [2, 3])
        #expect(measurements.map(\.lastSeenAgo) == [.seconds(1), .seconds(5)])
        // At 1.5 m/s.
        #expect(measurements.map(\.movedSince) == [1.5, 7.5])
        sightings.maximumSpeed = 1
        #expect(sightings.measurements(at: start + 5).map(\.movedSince) == [1, 5])

        // Beacon 2 was last seen 11 s ago.
        #expect(sightings.measurements(at: start + 11).map(\.minor) == [1])
        #expect(sightings.isEmpty(at: start + 15))
    }

    @Test func sightingsWithoutDistanceComeLast() {
        let now = Date.now
        var sightings = IBeaconSightings()
        sightings.record([
            IBeaconMeasurement(uuid: uuid, major: 1, minor: 1),
            IBeaconMeasurement(uuid: uuid, major: 1, minor: 2, distance: 5),
        ], at: now)
        #expect(sightings.measurements(at: now).map(\.minor) == [2, 1])
    }

    @Test func oldSightingsAreForgotten() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var sightings = IBeaconSightings(maximumAge: .seconds(10))
        sightings.record([IBeaconMeasurement(uuid: uuid, major: 1, minor: 1)], at: start)
        sightings.record([IBeaconMeasurement(uuid: uuid, major: 1, minor: 2)], at: start + 20)
        // Even when asked about an earlier time, the first sighting is gone.
        #expect(sightings.measurements(at: start).map(\.minor) == [2])
    }
}
