import C3NavKit
import Foundation
import Synchronization

/// While the "Simulate Positioning" debug switch is on, the explorer ranges made-up
/// beacons (``C3NavBeaconPositioning/simulated(client:beacons:maximumBeaconAge:)``), and
/// this answers c3nav's `positioning/locate/` in its place: no c3nav instance locates
/// with iBeacons yet. The position walks around the middle of the venue, once a minute.
///
/// Everything else, from the beacons to the request and the response, goes through
/// C3NavKit as it would with real beacons.
nonisolated final class PositioningSimulation: URLProtocol {
    static let defaultsKey = "simulatePositioning"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: defaultsKey)
    }

    /// Where the simulated position walks around.
    struct Area: Sendable {
        var level: Level
        var center: MapPoint
        var grid: MapSettings.Grid?

        /// The middle of the venue on the level it opens on.
        init?(manifest: MapManifest) {
            guard let level = manifest.initialLevel else { return nil }
            self.level = level
            center = (manifest.settings.initialBounds ?? manifest.bounds).center
            grid = manifest.settings.grid
        }
    }

    private static let area = Mutex<Area?>(nil)

    static func setArea(_ newValue: Area?) {
        area.withLock { $0 = newValue }
    }

    /// How far from the center the position walks, in meters.
    static let radius = 15.0

    override class func canInit(with request: URLRequest) -> Bool {
        isEnabled && request.httpMethod == "POST" && request.url?.path().hasSuffix("/api/v2/\(C3NavClient.Path.locate)") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let body = Self.area.withLock { $0 }.map { Self.response(in: $0, at: .now) }
            ?? ["location": NSNull(), "precision": NSNull(), "suggested_peers": [Any]()]
        let data = try! JSONSerialization.data(withJSONObject: body)
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// A response like c3nav's, with a custom location on the walk.
    static func response(in area: Area, at date: Date) -> [String: Any] {
        let angle = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60) / 60 * 2 * .pi
        let x = ((area.center.x + radius * cos(angle)) * 100).rounded() / 100
        let y = ((area.center.y + radius * sin(angle)) * 100).rounded() / 100
        let id = "c:\(area.level.shortLabel):\(x):\(y)"
        let square = area.grid?.square(at: MapPoint(x: x, y: y))
        return [
            "location": [
                "id": id,
                "slug": id,
                "effective_slug": id,
                "icon": NSNull(),
                "effective_icon": "my_location",
                "title": "Coordinates",
                "subtitle": [square, area.level.title].compactMap { $0 }.joined(separator: ", "),
                "level": area.level.id,
                "space": NSNull(),
                "areas": [Int](),
                "grid_square": square ?? NSNull(),
                "near_area": NSNull(),
                "near_poi": NSNull(),
                "nearby": [Int](),
                "altitude": NSNull(),
                "geometry": ["type": "Point", "coordinates": [x, y]],
            ] as [String: Any],
            "precision": 3.0,
            "suggested_peers": [Any](),
        ]
    }
}
