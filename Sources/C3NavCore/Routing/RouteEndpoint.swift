import Foundation

/// Where a route starts or ends: a location, any point on the map, or where the device is.
public enum RouteEndpoint: Hashable, Sendable {
    case location(Location)
    case point(DroppedPoint)
    /// Where the device is, e.g. ``C3NavBeaconPositioning/position`` or
    /// ``C3NavGPSPositioning/position``. A snapshot: the route doesn't follow the device.
    case userPosition(C3NavPosition)

    /// What the endpoint is called, e.g. "Hall 1", "Dropped Pin" or "My Location".
    public var title: String {
        switch self {
        case .location(let location): location.title
        case .point(let point): point.title
        case .userPosition: String(localized: "My Location", bundle: .module)
        }
    }

    /// Where the endpoint is, e.g. "Hall H, B8, Level 0" for the user position.
    public var subtitle: String {
        switch self {
        case .location(let location): location.subtitle
        case .point(let point): point.subtitle
        case .userPosition(let position): position.subtitle
        }
    }

    /// Where the endpoint is on the map, if known.
    public var levelPoint: LevelPoint? {
        switch self {
        case .location(let location): location.point
        case .point(let point): point.levelPoint
        case .userPosition(let position): position.levelPoint
        }
    }

    /// Identifies the endpoint for storing, e.g. in a list of recent start points. `nil` for
    /// the user position, which is out of date by the next time.
    public var reference: Reference? {
        switch self {
        case .location(let location): .location(id: location.id)
        case .point(let point): .point(point)
        case .userPosition: nil
        }
    }

    /// How c3nav identifies the endpoint in a route request: a location ID, or a custom
    /// location like `c:0:191.53:164.01`.
    public var wireID: WireID {
        switch self {
        case .location(let location): .location(location.id)
        case .point(let point): .custom(point.customLocationID)
        // The position's ID is a custom location, by c3nav or like it names them.
        case .userPosition(let position): .custom(position.id)
        }
    }

    /// An endpoint as sent to c3nav.
    public enum WireID: Hashable, Sendable, Encodable, CustomStringConvertible {
        case location(Int)
        case custom(String)

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .location(let id): try container.encode(id)
            case .custom(let id): try container.encode(id)
            }
        }

        public var description: String {
            switch self {
            case .location(let id): String(id)
            case .custom(let id): id
            }
        }
    }

    /// A storable reference to a ``RouteEndpoint``. Resolve it with
    /// ``LocationCatalog/endpoint(for:)``.
    public enum Reference: Hashable, Sendable, Codable {
        case location(id: Int)
        case point(DroppedPoint)
    }
}

/// A point someone picked on the map, e.g. by long-pressing it.
public struct DroppedPoint: Hashable, Sendable, Codable {
    public var levelID: Int
    /// The level's ``Level/shortLabel``, which c3nav uses to identify custom locations.
    public var levelShortLabel: String
    public var point: MapPoint
    /// Where the point is, e.g. "K6, Level 0": its grid square, if the instance has a
    /// grid, and its level.
    public var subtitle: String

    /// Makes a point on a level. Only main levels work: c3nav doesn't route from or to
    /// points on intermediate levels (``Level/isIntermediate``).
    public init(point: MapPoint, level: Level, grid: MapSettings.Grid? = nil) {
        levelID = level.id
        levelShortLabel = level.shortLabel
        self.point = point
        subtitle = [grid?.square(at: point), level.title].compactMap { $0 }.joined(separator: ", ")
    }

    public var levelPoint: LevelPoint {
        LevelPoint(levelID: levelID, point: point)
    }

    /// "Dropped Pin", localized.
    public var title: String {
        String(localized: "Dropped Pin", bundle: .module)
    }

    /// The custom location ID c3nav understands, e.g. `c:0:191.53:164.01`.
    public var customLocationID: String {
        "c:\(levelShortLabel):\(Self.format(point.x)):\(Self.format(point.y))"
    }

    private static func format(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        // Plain decimal notation with up to two decimals, independent of the locale.
        return rounded.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }
}

extension LocationCatalog {
    /// The endpoint a stored reference stands for, or `nil` if the location no longer
    /// exists.
    public func endpoint(for reference: RouteEndpoint.Reference) -> RouteEndpoint? {
        switch reference {
        case .location(let id): location(id: id).map(RouteEndpoint.location)
        case .point(let point): .point(point)
        }
    }
}
