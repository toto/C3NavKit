import C3NavTestSupport
import Foundation
import Testing
@testable import C3NavCore

struct RouteEndpointTests {
    static let level0 = Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 13.2)

    @Test func locationsAreSentByID() throws {
        let endpoint = RouteEndpoint.location(Location(id: 95, kind: .space, slug: "s:95", title: "Main Elevator 2"))
        #expect(try json(endpoint.wireID) == "95")
    }

    @Test func pointsAreSentAsCustomLocations() throws {
        let point = DroppedPoint(point: MapPoint(x: 191.534, y: 164.012), level: Self.level0)
        #expect(point.customLocationID == "c:0:191.53:164.01")
        #expect(try json(RouteEndpoint.point(point).wireID) == #""c:0:191.53:164.01""#)
        #expect(DroppedPoint(point: MapPoint(x: -7.2, y: 12), level: Self.level0).customLocationID == "c:0:-7.2:12")
    }

    @Test func pointsHaveGridSquareAndLevel() {
        let grid = MapSettings.Grid(rows: [0, 10, 20], cols: [0, 10, 20])
        let point = DroppedPoint(point: MapPoint(x: 15, y: 5), level: Self.level0, grid: grid)
        #expect(point.subtitle == "B1, Level 0")
        #expect(point.title == "Dropped Pin")
    }

    @Test func referencesCanBeStored() throws {
        let catalog = LocationCatalog(locations: [Location(id: 95, kind: .space, slug: "s:95", title: "Main Elevator 2")], groups: [])
        let point = DroppedPoint(point: MapPoint(x: 1, y: 2), level: Self.level0)
        for endpoint in [RouteEndpoint.location(catalog.locations[0]), .point(point)] {
            let data = try JSONEncoder().encode(endpoint.reference)
            let decoded = try JSONDecoder().decode(RouteEndpoint.Reference.self, from: data)
            #expect(catalog.endpoint(for: decoded) == endpoint)
        }
        #expect(LocationCatalog(locations: [], groups: []).endpoint(for: .location(id: 95)) == nil)
    }

    @Test func userPositionIsSentAsC3navNamedIt() throws {
        let position = C3NavPosition(id: "c:0:191.53:164.01", title: "Coordinates", subtitle: "Hall H, B8, Level 0",
                                     levelID: 1, point: MapPoint(x: 191.53, y: 164.01), precision: 3.25)
        let endpoint = RouteEndpoint.userPosition(position)
        #expect(try json(endpoint.wireID) == #""c:0:191.53:164.01""#)
        #expect(endpoint.title == "My Location")
        #expect(endpoint.subtitle == "Hall H, B8, Level 0")
        #expect(endpoint.levelPoint == LevelPoint(levelID: 1, point: MapPoint(x: 191.53, y: 164.01)))
        // Out of date by the next time, so never stored with recent endpoints.
        #expect(endpoint.reference == nil)
    }

    @Test func userPositionTitleIsLocalized() throws {
        let german = try #require(CoreResources.bundle.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(german.localizedString(forKey: "My Location", value: nil, table: nil) == "Mein Standort")
    }

    private func json(_ value: some Encodable) throws -> String {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }
}

struct RouteOptionsTests {
    @Test func defaultOptionsRequest() throws {
        let body = try requestJSON(RouteOptions())
        #expect(body["mode"] as? String == "fastest")
        #expect(body["walk_speed"] as? String == "default")
        #expect(body["restrictions"] as? String == "normal")
        #expect((body["way_types"] as? [String: String])?.isEmpty == true)
    }

    @Test func avoidingStairs() throws {
        let body = try requestJSON(RouteOptions(wayTypes: [1: .avoid]))
        #expect(body["way_types"] as? [String: String] == ["1": "avoid"])
    }

    @Test func optionsCanBeStored() throws {
        let options = RouteOptions(mode: .shortest, walkSpeed: .slow, wayTypes: [1: .avoidUp, 3: .avoid])
        #expect(try JSONDecoder().decode(RouteOptions.self, from: JSONEncoder().encode(options)) == options)
    }

    @Test func unknownWayTypesAreDropped() {
        let options = RouteOptions(wayTypes: [1: .avoid, 99: .avoid])
        #expect(options.restricted(to: [WayType(id: 1, title: "stairs")]).wayTypes == [1: .avoid])
    }

    @Test func serverOptionsDecode() throws {
        let decoder = C3NavClient.makeDecoder()
        let options = try decoder.decode(RouteOptions.self, from: Data(#"{"mode": "shortest", "walk_speed": "fast", "restrictions": "normal", "way_types": {"1": "avoid", "2": "allow", "9": "bogus"}}"#.utf8))
        #expect(options == RouteOptions(mode: .shortest, walkSpeed: .fast, wayTypes: [1: .avoid, 2: .allow]))
    }

    private func requestJSON(_ options: RouteOptions) throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let data = try encoder.encode(C3NavClient.RouteRequest.Options(options))
        return try JSONSerialization.jsonObject(with: data) as! [String: Any]
    }
}

struct RouteTests {
    static let origin = RouteEndpoint.location(Location(id: 95, kind: .space, slug: "s:95", title: "Main Elevator 2 (A01.2) (Level 0)", point: LevelPoint(levelID: 1, point: MapPoint(x: 191.53, y: 164.01))))
    static let destination = RouteEndpoint.location(Location(id: 116, kind: .space, slug: "s:116", title: "Main Elevator 1 (A01.1) (Level 3)", point: LevelPoint(levelID: 4, point: MapPoint(x: 191.53, y: 166.81))))

    static func route(_ name: String, origin: RouteEndpoint = origin, destination: RouteEndpoint = destination) throws -> Route {
        let result = try C3NavClient.routeResult(from: Fixtures.recorded(name), origin: origin, destination: destination, levels: Fixtures.levels39C3, mapVersion: "v1", computedAt: .now)
        guard case .found(let route) = result else {
            Issue.record("no route in \(name)")
            throw C3NavError.invalidResponse
        }
        return route
    }

    @Test func summary() throws {
        let route = try Self.route("route-multilevel")
        #expect(route.distance == 131.1)
        #expect(route.duration == .seconds(161))
        #expect(route.summary == "2 min 41 s (131 m)")
        #expect(route.optionsSummary == "fastest, avoid some path types")
        // c3nav's defaults on 39C3 avoid elevators.
        #expect(route.options.wayTypes[3] == .avoid)
        #expect(route.reportIssueURL != nil)
        #expect(!route.isCached)
    }

    @Test func intermediateLevelsAreShownOnTheirBaseLevel() throws {
        let route = try Self.route("route-multilevel")
        // Stair landings (79, 80, 81) are on top of levels 1, 2 and 3.
        #expect(route.levelIDs == [1, 2, 3, 4])
        #expect(route.segments.count == 4)
        #expect(!route.segments.contains { [79, 80, 81].contains($0.levelID) })
        #expect(route.segments.map(\.points.count).reduce(0, +) == 38)
    }

    @Test func boundsPerLevel() throws {
        let route = try Self.route("route-multilevel")
        let bounds = try #require(route.bounds(onLevel: 1))
        for point in route.segments.filter({ $0.levelID == 1 }).flatMap(\.points) {
            #expect(bounds.contains(point))
        }
        #expect(route.bounds(onLevel: 5) == nil)
    }

    @Test func stepsFromARecordedRoute() throws {
        let route = try Self.route("route-multilevel")
        let steps = route.steps
        #expect(steps.first?.kind == .start)
        #expect(steps.first?.text == "Start at Main Elevator 2 (A01.2) (Level 0).")
        #expect(steps.first?.distance == 0)
        #expect(steps.map(\.index) == Array(steps.indices))

        let stairs = try #require(steps.first { $0.text == "Take the stairs upwards to Level 1." })
        #expect(stairs.kind == .levelChange(from: 1, to: 2))
        #expect(stairs.wayTypeID == 1)
        #expect(stairs.icon == "stairs-up.svg")
        #expect(stairs.levelID == 1)
        #expect(stairs.point.point == MapPoint(x: 178.35, y: 178.77))

        // The last item says both "Take the elevator upwards." and "You have reached your
        // destination."; they become two steps.
        let arrival = try #require(steps.last)
        #expect(arrival.kind == .arrival)
        #expect(arrival.text == "You have reached your destination.")
        #expect(arrival.distance == 0)
        #expect(steps[steps.count - 2].text == "Take the elevator upwards.")
        #expect(steps.count == 17)
    }

    @Test func stepDistancesAddUp() throws {
        for name in ["route-multilevel", "route-short", "route-custom-origin"] {
            let route = try Self.route(name)
            let path = route.path
            let length = zip(path, path.dropFirst()).reduce(0) { $0 + $1.0.point.distance(to: $1.1.point) }
            #expect(abs(route.steps.map(\.distance).reduce(0, +) - length) < 0.01, "\(name)")
        }
    }

    @Test func levelChanges() throws {
        let route = try Self.route("route-multilevel")
        let changes = route.levelChanges
        #expect(changes.map(\.fromLevelID) == [1, 2, 3])
        #expect(changes.map(\.toLevelID) == [2, 3, 4])
        #expect(changes.first?.wayTypeID == 1)
        #expect(changes.first?.exit == MapPoint(x: 178.35, y: 178.77))
        // Tapping the change leads to the step continuing on level 1.
        let next = route.steps[try #require(changes.first?.stepIndex)]
        #expect(next.levelID == 2)
        #expect(next.text == "Go to Hall 1 Cloakroom Foyer.")
    }

    @Test func firstItemInstructionStartsTheRoute() throws {
        let route = try Self.route("route-short")
        #expect(route.steps.first?.kind == .start)
        #expect(route.steps.first?.text == "58 m remaining to your destination.")
        // The only other instruction is the arrival, which covers the whole way.
        #expect(route.steps.count == 2)
        #expect(route.steps.last?.kind == .arrival)
        #expect(route.steps.last?.path.count == 7)
    }

    @Test func routeWithoutInstructions() throws {
        let items = (0..<4).map { index in
            RouteResponse.Item(coordinates: [Double(index), 0, 0], waytype: nil, level: index == 0 ? .init(id: 1) : nil, descriptions: [])
        }
        let processed = Route.items(of: items, origin: Self.origin, baseLevel: [:])
        let steps = Route.steps(of: processed, originTitle: "A", destinationTitle: "B").map(\.step)
        #expect(steps.map(\.kind) == [.start, .arrival])
        #expect(steps.last?.text == "Arrive at B.")
        #expect(steps.last?.distance == 3)
    }

    @Test func sameEndpoints() throws {
        let route = try Self.route("route-same-endpoints", destination: Self.origin)
        #expect(route.distance == 0)
        #expect(route.steps.map(\.kind) == [.start, .arrival])
    }

    @Test func customOriginTitleComesFromTheServer() throws {
        let level0 = try #require(Fixtures.levels39C3.first { $0.id == 1 })
        let pin = RouteEndpoint.point(DroppedPoint(point: MapPoint(x: 191.53, y: 164.01), level: level0))
        let route = try Self.route("route-custom-origin", origin: pin)
        #expect(route.originTitle == "In Main Elevator 2 (A01.2) (Level 0)")
        #expect(route.steps.first?.text == "Start at In Main Elevator 2 (A01.2) (Level 0).")
    }

    @Test func noRoute() throws {
        let result = try C3NavClient.routeResult(from: Fixtures.recorded("route-not-found"), origin: Self.origin, destination: Self.destination, levels: [], mapVersion: nil, computedAt: .now)
        guard case .notFound(let reason) = result else {
            Issue.record("expected no route")
            return
        }
        #expect(reason == "No route could be found.")
    }
}

struct RouterTests {
    let server = FakeC3NavServer()

    init() {
        server.setResponse(Fixtures.recorded("route-multilevel"), for: C3NavClient.Path.route)
        server.setResponse(Fixtures.recorded("waytypes"), for: C3NavClient.Path.wayTypes)
    }

    func router(store: C3NavStore? = nil) throws -> C3NavRouter {
        C3NavRouter(client: server.client, store: store)
    }

    @Test func postsEndpointsAndOptions() async throws {
        let result = try await router().route(from: RouteTests.origin, to: RouteTests.destination, options: RouteOptions(wayTypes: [1: .avoid]), levels: Fixtures.levels39C3)
        guard case .found = result else {
            Issue.record("expected a route")
            return
        }
        let body = try #require(server.postedBodies(to: C3NavClient.Path.route).first)
        let json = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        #expect(json["origin"] as? Int == 95)
        #expect(json["destination"] as? Int == 116)
        let options = try #require(json["options_override"] as? [String: Any])
        #expect(options["way_types"] as? [String: String] == ["1": "avoid"])
        #expect(options["mode"] as? String == "fastest")
        let request = try #require(server.requests.last)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "X-API-Key") == "anonymous")
    }

    @Test func noRouteIsReported() async throws {
        server.setResponse(Fixtures.recorded("route-not-found"), for: C3NavClient.Path.route)
        let result = try await router().route(from: RouteTests.origin, to: RouteTests.destination)
        guard case .notFound = result else {
            Issue.record("expected no route")
            return
        }
    }

    @Test func invalidRequestsThrow() async throws {
        server.setResponse(Data(#"{"detail": "destination"}"#.utf8), status: 422, for: C3NavClient.Path.route)
        await #expect {
            try await router().route(from: RouteTests.origin, to: RouteTests.destination)
        } throws: { error in
            guard case C3NavError.httpStatus(422, let body) = error else { return false }
            return body?.contains("destination") == true
        }
    }

    @Test func cachedRouteOffline() async throws {
        let store = try C3NavStore(fileURL: nil)
        let router = try router(store: store)
        _ = try await router.route(from: RouteTests.origin, to: RouteTests.destination, mapVersion: "v1")
        server.isOffline = true
        let result = try await router.route(from: RouteTests.origin, to: RouteTests.destination, mapVersion: "v1")
        guard case .found(let route) = result else {
            Issue.record("expected the cached route")
            return
        }
        #expect(route.isCached)
        #expect(route.computedAt <= .now)
    }

    @Test func cachedRouteNeedsSameOptions() async throws {
        let store = try C3NavStore(fileURL: nil)
        let router = try router(store: store)
        _ = try await router.route(from: RouteTests.origin, to: RouteTests.destination, options: RouteOptions(wayTypes: [1: .allow]))
        server.isOffline = true
        await #expect(throws: URLError.self) {
            try await router.route(from: RouteTests.origin, to: RouteTests.destination, options: RouteOptions(wayTypes: [1: .avoid]))
        }
    }

    @Test func cachedRouteNeedsSameMapVersion() async throws {
        let store = try C3NavStore(fileURL: nil)
        let router = try router(store: store)
        _ = try await router.route(from: RouteTests.origin, to: RouteTests.destination, mapVersion: "v1")
        server.isOffline = true
        await #expect(throws: URLError.self) {
            try await router.route(from: RouteTests.origin, to: RouteTests.destination, mapVersion: "v2")
        }
    }

    @Test func serverErrorsAreNotAnsweredFromTheCache() async throws {
        let store = try C3NavStore(fileURL: nil)
        let router = try router(store: store)
        _ = try await router.route(from: RouteTests.origin, to: RouteTests.destination)
        server.setResponse(Data("{}".utf8), status: 500, for: C3NavClient.Path.route)
        await #expect(throws: C3NavError.self) {
            try await router.route(from: RouteTests.origin, to: RouteTests.destination)
        }
    }

    @Test func temporaryFailuresAreRetried() async throws {
        server.setResponse(Data("Bad Gateway".utf8), status: 502, for: C3NavClient.Path.route)
        var router = try router()
        router.retryDelays = [.milliseconds(10), .milliseconds(10)]
        await #expect(throws: C3NavError.self) {
            try await router.route(from: RouteTests.origin, to: RouteTests.destination)
        }
        #expect(server.postedBodies(to: C3NavClient.Path.route).count == 3)
    }

    @Test func gatewayErrorsFallBackToTheCache() async throws {
        let store = try C3NavStore(fileURL: nil)
        var router = try router(store: store)
        router.retryDelays = []
        _ = try await router.route(from: RouteTests.origin, to: RouteTests.destination)
        server.setResponse(Data("Bad Gateway".utf8), status: 502, for: C3NavClient.Path.route)
        guard case .found(let route) = try await router.route(from: RouteTests.origin, to: RouteTests.destination) else {
            Issue.record("expected the cached route")
            return
        }
        #expect(route.isCached)
    }

    @Test func cacheIsLimited() async throws {
        let store = try C3NavStore(fileURL: nil)
        var router = try router(store: store)
        router.cacheLimit = 2
        for version in ["v1", "v2", "v3"] {
            _ = try await router.route(from: RouteTests.origin, to: RouteTests.destination, mapVersion: version)
            try await Task.sleep(for: .milliseconds(5))
        }
        server.isOffline = true
        await #expect(throws: URLError.self) {
            try await router.route(from: RouteTests.origin, to: RouteTests.destination, mapVersion: "v1")
        }
        let result = try await router.route(from: RouteTests.origin, to: RouteTests.destination, mapVersion: "v3")
        guard case .found = result else {
            Issue.record("expected the newest route")
            return
        }
    }

    @Test func wayTypesAreStoredForOfflineUse() async throws {
        let store = try C3NavStore(fileURL: nil)
        let router = try router(store: store)
        let wayTypes = try await router.wayTypes()
        #expect(wayTypes.map(\.id) == [1, 2, 3, 36, 37])
        #expect(wayTypes.first?.title == "stairs")
        server.isOffline = true
        #expect(try await router.wayTypes() == wayTypes)
    }
}
