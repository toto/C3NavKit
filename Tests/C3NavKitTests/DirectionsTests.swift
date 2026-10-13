import C3NavTestSupport
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import C3NavCore
@testable import C3NavKit

@MainActor
struct DirectionsTests {
    let server = FakeC3NavServer()

    /// Main Elevator 2 on level 0 (ID 1) and Main Elevator 1 on level 3 (ID 4), the ends of
    /// the recorded `route-multilevel`.
    let origin = Location(id: 95, kind: .space, slug: "s:95", title: "Main Elevator 2", point: LevelPoint(levelID: 1, point: MapPoint(x: 191.53, y: 164.01)))
    let destination = Location(id: 116, kind: .space, slug: "s:116", title: "Main Elevator 1", point: LevelPoint(levelID: 4, point: MapPoint(x: 191.53, y: 166.81)))

    init() {
        server.setResponse(Fixtures.recorded("route-multilevel"), for: C3NavClient.Path.route)
        server.setResponse(Fixtures.recorded("waytypes"), for: C3NavClient.Path.wayTypes)
    }

    func makeModel() -> C3NavMapModel {
        let model = C3NavMapModel(client: server.client, storage: .inMemory)
        model.updateViewSize(CGSize(width: 400, height: 800))
        model.apply(MapManifest(
            bounds: MapRect(minX: 0, minY: 0, maxX: 400, maxY: 400),
            settings: MapSettings(initialBounds: MapRect(minX: 100, minY: 100, maxX: 300, maxY: 300), initialLevel: 1, grid: MapSettings.Grid(rows: [0, 100, 200, 300], cols: [0, 100, 200, 300]), tileServer: nil),
            levels: Fixtures.levels39C3,
            tileServer: URL(string: "https://tiles.example.com/")!
        ))
        model.apply(LocationCatalog(locations: [origin, destination], groups: []))
        return model
    }

    /// Waits until the directions are done calculating.
    func settled(_ directions: C3NavDirections) async throws {
        for _ in 0..<200 {
            if case .calculating = directions.phase {
                try await Task.sleep(for: .milliseconds(10))
            } else {
                return
            }
        }
        Issue.record("still calculating")
    }

    var routeRequests: [[String: Any]] {
        server.postedBodies(to: C3NavClient.Path.route).map { try! JSONSerialization.jsonObject(with: $0) as! [String: Any] }
    }

    @Test func startingWithADestinationWaitsForTheOrigin() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination))
        #expect(model.directions === directions)
        guard case .needsEndpoints = directions.phase else {
            Issue.record("expected to need endpoints")
            return
        }
        try await Task.sleep(for: .milliseconds(50))
        #expect(routeRequests.isEmpty)
    }

    @Test func settingTheOriginFindsTheRoute() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination))
        directions.origin = .location(origin)
        guard case .calculating = directions.phase else {
            Issue.record("expected to calculate")
            return
        }
        try await settled(directions)
        let route = try #require(directions.route)
        #expect(route.levelIDs == [1, 2, 3, 4])
        #expect(routeRequests.first?["origin"] as? Int == 95)
        #expect(routeRequests.first?["destination"] as? Int == 116)
    }

    @Test func overviewFramesTheRouteOnTheOriginLevel() async throws {
        let model = makeModel()
        model.selectedLevelID = 3
        model.setContentInsets(EdgeInsets(top: 0, leading: 0, bottom: 400, trailing: 0), animated: false)
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await settled(directions)
        #expect(model.selectedLevelID == 1)
        let bounds = try #require(directions.route?.bounds(onLevel: 1))
        let uncovered = CGRect(x: 0, y: 0, width: 400, height: 400)
        for corner in [MapPoint(x: bounds.minX, y: bounds.minY), MapPoint(x: bounds.maxX, y: bounds.maxY)] {
            #expect(uncovered.contains(model.viewport.screenPoint(for: corner, in: model.viewSize)))
        }
    }

    @Test func changingOptionsCalculatesAgain() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        directions.options.wayTypes[1] = .avoid
        directions.options.mode = .shortest
        try await settled(directions)
        #expect(directions.route != nil)
        // The newest options were asked for (cancelled requests may arrive in any order).
        #expect(routeRequests.contains { request in
            let options = request["options_override"] as? [String: Any]
            return options?["mode"] as? String == "shortest" && options?["way_types"] as? [String: String] == ["1": "avoid"]
        })
    }

    @Test func swappingEndpoints() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await settled(directions)
        directions.swapEndpoints()
        #expect(directions.origin == .location(destination))
        #expect(directions.destination == .location(origin))
        try await settled(directions)
        #expect(routeRequests.last?["origin"] as? Int == 116)
        #expect(routeRequests.count == 2)
    }

    @Test func retryingAfterAFailure() async throws {
        let model = makeModel()
        server.isOffline = true
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await settled(directions)
        guard case .failed = directions.phase else {
            Issue.record("expected a failure")
            return
        }
        server.isOffline = false
        directions.retry()
        try await settled(directions)
        #expect(directions.route != nil)
    }

    @Test func cachedRouteWhileOffline() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await settled(directions)
        server.isOffline = true
        directions.retry()
        try await settled(directions)
        #expect(directions.route?.isCached == true)
    }

    @Test func noRoute() async throws {
        server.setResponse(Fixtures.recorded("route-not-found"), for: C3NavClient.Path.route)
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await settled(directions)
        guard case .notFound(let reason) = directions.phase else {
            Issue.record("expected no route")
            return
        }
        #expect(reason == "No route could be found.")
    }

    @Test func steppingThroughTheRoute() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await settled(directions)
        let route = try #require(directions.route)

        directions.start()
        #expect(directions.mode == .step(0))
        #expect(directions.currentStep?.kind == .start)
        directions.nextStep()
        #expect(directions.mode == .step(1))
        directions.previousStep()
        directions.previousStep()
        #expect(directions.mode == .step(0))

        directions.showStep(route.steps.count - 1)
        directions.nextStep()
        #expect(directions.mode == .step(route.steps.count - 1))
        #expect(directions.remainingDistance == 0)

        directions.showOverview()
        #expect(directions.mode == .overview)
        #expect(directions.remainingDistance == route.distance)
    }

    @Test func showingAStepOnAnotherLevelSwitchesLevels() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await settled(directions)
        let route = try #require(directions.route)
        let step = try #require(route.steps.first { $0.levelID == 2 })
        #expect(model.selectedLevelID == 1)
        directions.showStep(step.index, animated: false)
        #expect(model.selectedLevelID == 2)
        let point = model.viewport.screenPoint(for: step.point.point, in: model.viewSize)
        #expect(CGRect(origin: .zero, size: model.viewSize).contains(point))
    }

    @Test func recalculatingReturnsToTheOverview() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await settled(directions)
        directions.showStep(3)
        directions.options.mode = .shortest
        #expect(directions.mode == .overview)
    }

    @Test func followingALevelChange() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await settled(directions)
        let change = try #require(directions.route?.levelChanges.first)
        directions.follow(change)
        #expect(model.selectedLevelID == 2)
        #expect(directions.mode == .overview)

        directions.start()
        directions.follow(change)
        #expect(directions.mode == .step(change.stepIndex))
    }

    @Test func endingDirectionsKeepsTheMap() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await settled(directions)
        let viewport = model.viewport
        let levelID = model.selectedLevelID
        model.endDirections()
        #expect(model.directions == nil)
        #expect(model.viewport == viewport)
        #expect(model.selectedLevelID == levelID)
        #expect(model.routeLevelHighlights.isEmpty)
    }

    @Test func levelHighlights() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await settled(directions)
        #expect(model.routeLevelHighlights == [1: .origin, 2: .visited, 3: .visited, 4: .destination])
    }

    @Test func endpointsAreAlwaysShown() async throws {
        let model = makeModel()
        model.locationFilter = .only(locationIDs: [])
        #expect(model.markerPlacements(onLevel: 4, atZoom: 0).isEmpty)
        model.startDirections(to: .location(destination), from: .location(origin))
        #expect(model.markerPlacements(onLevel: 4, atZoom: 0).map(\.id) == [116])
        #expect(model.markerPlacements(onLevel: 1, atZoom: 0).map(\.id) == [95])
    }

    @Test func calculatesOnceTheMapIsLoaded() async throws {
        let model = C3NavMapModel(client: server.client, storage: .inMemory)
        let directions = model.startDirections(to: .location(destination), from: .location(origin))
        try await Task.sleep(for: .milliseconds(50))
        #expect(routeRequests.isEmpty)
        model.apply(MapManifest(
            bounds: MapRect(minX: 0, minY: 0, maxX: 400, maxY: 400),
            settings: MapSettings(initialBounds: nil, initialLevel: 1, grid: nil, tileServer: nil),
            levels: Fixtures.levels39C3,
            tileServer: URL(string: "https://tiles.example.com/")!
        ))
        try await settled(directions)
        #expect(directions.route != nil)
    }

    @Test func wayTypesAreLoaded() async throws {
        let model = makeModel()
        let directions = model.startDirections(to: nil)
        for _ in 0..<100 where directions.wayTypes.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(directions.wayTypes.map(\.title) == ["stairs", "escalator", "elevator", "freight elevator", "angel-assisted path"])
    }

    // MARK: - Dropped pins

    @Test func pinsAreOnlyDroppedWhenAllowed() {
        let model = makeModel()
        model.dropPin(at: CGPoint(x: 200, y: 400))
        #expect(model.droppedPin == nil)
    }

    @Test func droppingAPin() throws {
        let model = makeModel()
        model.allowsDroppingPins = true
        model.selectedLocationID = 95
        model.selectedLevelID = 2
        model.dropPin(at: CGPoint(x: 200, y: 400))
        let pin = try #require(model.droppedPin)
        #expect(pin.levelID == 2)
        #expect(pin.levelShortLabel == "1")
        #expect(pin.point == model.viewport.mapPoint(for: CGPoint(x: 200, y: 400), in: model.viewSize))
        #expect(pin.subtitle.hasSuffix("Level 1"))
        #expect(model.selectedLocationID == nil)

        // Selecting a location removes it.
        model.selectedLocationID = 95
        #expect(model.droppedPin == nil)
    }

    @Test func centerPoint() throws {
        let model = makeModel()
        let center = try #require(model.centerPoint)
        #expect(center.point == model.viewport.center)
        #expect(center.levelID == model.selectedLevelID)

        // A sheet covering the bottom half: the center of the top half.
        model.setContentInsets(EdgeInsets(top: 0, leading: 0, bottom: 400, trailing: 0), animated: false)
        let covered = try #require(model.centerPoint)
        #expect(covered.point == model.viewport.mapPoint(for: CGPoint(x: 200, y: 200), in: model.viewSize))
    }

    @Test func pinAsOrigin() async throws {
        server.setResponse(Fixtures.recorded("route-custom-origin"), for: C3NavClient.Path.route)
        let model = makeModel()
        model.allowsDroppingPins = true
        model.dropPin(at: CGPoint(x: 200, y: 400))
        let pin = try #require(model.droppedPin)
        let directions = model.startDirections(to: .location(destination), from: .point(pin))
        try await settled(directions)
        #expect(routeRequests.first?["origin"] as? String == pin.customLocationID)
        #expect(directions.route?.originTitle == "In Main Elevator 2 (A01.2) (Level 0)")
    }
}
