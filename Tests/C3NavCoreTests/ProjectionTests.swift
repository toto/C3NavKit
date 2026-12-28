import C3NavTestSupport
import Foundation
import Testing
@testable import C3NavCore

struct ProjectionTests {
    let server = FakeC3NavServer()

    private func expect(_ point: MapPoint?, x: Double, y: Double, within tolerance: Double) throws {
        let point = try #require(point)
        #expect(abs(point.x - x) < tolerance, "x is \(point.x)")
        #expect(abs(point.y - y) < tolerance, "y is \(point.y)")
    }

    // Results from PROJ's documentation and tests.
    @Test func projectsLikePROJ() throws {
        let utm = try #require(MapProjection(pipeline: "+proj=utm +zone=32 +ellps=GRS80"))
        try expect(utm.mapPoint(latitude: 55, longitude: 12), x: 691_875.63, y: 6_098_907.83, within: 0.01)
        try expect(utm.mapPoint(latitude: 56, longitude: 12), x: 687_071.44, y: 6_210_141.33, within: 0.01)

        let mercator = try #require(MapProjection(pipeline: "+proj=tmerc +ellps=GRS80"))
        try expect(mercator.mapPoint(latitude: 1, longitude: 2), x: 222_650.796798, y: 110_642.229412, within: 0.001)
        try expect(mercator.mapPoint(latitude: -1, longitude: -2), x: -222_650.796798, y: -110_642.229412, within: 0.001)
    }

    @Test func appliesOrigins() throws {
        // On the central meridian and at the latitude of origin.
        let mercator = try #require(MapProjection(pipeline: "+proj=tmerc +lat_0=50 +lon_0=9 +k=0.9996 +x_0=100 +y_0=-20 +datum=WGS84"))
        try expect(mercator.mapPoint(latitude: 50, longitude: 9), x: 100, y: -20, within: 1e-6)
        let south = try #require(MapProjection(pipeline: "+proj=utm +zone=32 +south +ellps=WGS84"))
        try expect(south.mapPoint(latitude: 0, longitude: 9), x: 500_000, y: 10_000_000, within: 1e-6)
    }

    /// Hamburg Messe's halls, by their centers in OpenStreetMap and on the 40C3 map. Those
    /// are measured differently, so they are some meters apart.
    @Test(arguments: [
        (53.5603153, 9.9795894, 622.6, 303.6), // B4
        (53.5616857, 9.9766216, 370.2, 306.8), // B1
    ])
    func convertsTo40C3(latitude: Double, longitude: Double, x: Double, y: Double) throws {
        let projection = try #require(MapProjection(pipeline: Fixtures.pipeline40C3))
        try expect(projection.mapPoint(latitude: latitude, longitude: longitude), x: x, y: y, within: 10)
    }

    @Test func keepsDistances() throws {
        let projection = try #require(MapProjection(pipeline: Fixtures.pipeline40C3))
        let start = try #require(projection.mapPoint(latitude: 53.5620, longitude: 9.9750))
        let north = try #require(projection.mapPoint(latitude: 53.5630, longitude: 9.9750))
        // A thousandth of a degree of latitude; UTM is a bit off away from its meridian.
        #expect(abs(start.distance(to: north) - 111.3) < 0.3)
    }

    @Test(arguments: [
        "",
        "utm",
        "+proj=merc +ellps=GRS80",
        "+proj=utm +ellps=GRS80",
        "+proj=utm +zone=61 +ellps=GRS80",
        "+proj=utm +zone=33",
        // Other ellipsoids need a datum shift.
        "+proj=utm +zone=33 +ellps=bessel",
        "+proj=utm +zone=33 +ellps=GRS80 +towgs84=598,73,418",
        "+proj=utm +zone=33 +ellps=GRS80 +units=us-ft",
        "+proj=utm +zone=33 +ellps=GRS80 +axis=neu",
        "+proj=pipeline",
        "+proj=pipeline +inv +step +proj=utm +zone=33 +ellps=GRS80",
        "+proj=pipeline +step +proj=utm +zone=33 +ellps=GRS80 +step +proj=helmert +x=1",
        "+proj=pipeline +step +proj=utm +zone=33 +ellps=GRS80 +step +proj=affine +xoff=--5",
    ])
    func refusesWhatItCannotConvert(pipeline: String) {
        #expect(MapProjection(pipeline: pipeline) == nil)
    }

    @Test func acceptsHarmlessParameters() {
        #expect(MapProjection(pipeline: "+proj=utm +zone=32 +ellps=GRS80 +towgs84=0,0,0,0,0,0,0 +units=m +no_defs +type=crs") != nil)
    }

    @Test func refusesInvalidCoordinates() throws {
        let projection = try #require(MapProjection(pipeline: Fixtures.pipeline40C3))
        #expect(projection.mapPoint(latitude: 91, longitude: 10) == nil)
        #expect(projection.mapPoint(latitude: .nan, longitude: 10) == nil)
        #expect(projection.mapPoint(latitude: 53, longitude: .infinity) == nil)
        #expect(projection.mapPoint(latitude: 35, longitude: -120) == nil)
    }

    // MARK: - Client and cache

    @Test func fetchesTheProjection() async throws {
        #expect(try await server.client.projection() == nil)
        server.setResponse(Data(Fixtures.projection40C3.utf8), for: C3NavClient.Path.projection)
        #expect(try await server.client.projection() == MapProjection(pipeline: Fixtures.pipeline40C3))
        // Versions of c3nav without projections.
        server.setResponse(Data(), status: 404, for: C3NavClient.Path.projection)
        #expect(try await server.client.projection() == nil)
    }

    @Test func storesTheProjection() async throws {
        server.setResponse(Data(Fixtures.projection40C3.utf8), for: C3NavClient.Path.projection)
        let cache = C3NavCache(client: server.client, store: try C3NavStore(fileURL: nil))
        #expect(await cache.cachedProjection() == nil)
        let projection = try #require(try await cache.currentProjection())
        // Also when unchanged (HTTP 304).
        #expect(try await cache.currentProjection() == projection)

        server.isOffline = true
        #expect(await cache.cachedProjection() == projection)
        await #expect(throws: (any Error).self) { try await cache.currentProjection() }
    }

    @Test func assumedPositionsCanBeRoutedFrom() {
        let level = Level(id: 7, slug: "level-1", title: "Level 1", shortLabel: "1", levelIndex: "1", baseAltitude: 5)
        let position = C3NavPosition(point: MapPoint(x: 191.534, y: 164), assumedLevel: level, precision: 12)
        #expect(position.isLevelAssumed)
        #expect(position.levelID == 7)
        #expect(position.subtitle == "Level 1")
        #expect(RouteEndpoint.userPosition(position).wireID == .custom("c:1:191.53:164"))
    }
}
