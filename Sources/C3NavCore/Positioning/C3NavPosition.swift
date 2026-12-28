import Foundation

/// Where the device is: where c3nav puts it, from `/api/v2/positioning/locate/`, or made
/// from GPS on the device.
public struct C3NavPosition: Hashable, Sendable {
    /// The custom location ID c3nav gave the position, e.g. `c:0:191.53:164.01`.
    public var id: String
    /// Localized, e.g. "Coordinates".
    public var title: String
    /// Whereabouts, e.g. "Hall H, B8, Level 0".
    public var subtitle: String
    public var levelID: Int
    public var point: MapPoint
    /// How far off the position may be, in meters, if c3nav could tell.
    public var precision: Double?
    /// The smaller radius, in meters, of the ellipse the position is in, where
    /// ``precision`` is the larger one. `nil` on instances that only tell the precision.
    public var precisionY: Double?
    /// How the ellipse of ``precision`` and ``precisionY`` is rotated, counterclockwise, as
    /// c3nav sends it. c3nav doesn't document whether that's in degrees or radians.
    public var precisionRotation: Double?
    /// How far off the altitude may be, in meters, if c3nav could tell.
    public var precisionZ: Double?
    /// The space the position is in, if any.
    public var spaceID: Int?
    /// The areas the position is in.
    public var areaIDs: [Int]
    /// The grid square the position is in, e.g. "B8", on instances with a grid.
    public var gridSquare: String?
    /// An area near the position, if any.
    public var nearAreaID: Int?
    /// A point of interest near the position, if any.
    public var nearPOIID: Int?
    /// Locations near the position.
    public var nearbyIDs: [Int]
    /// The ground altitude at the position, if c3nav knows it.
    public var altitude: Double?
    /// Whether ``levelID`` is a guess, as GPS can't tell levels apart.
    public var isLevelAssumed: Bool

    public init(
        id: String,
        title: String,
        subtitle: String = "",
        levelID: Int,
        point: MapPoint,
        precision: Double? = nil,
        precisionY: Double? = nil,
        precisionRotation: Double? = nil,
        precisionZ: Double? = nil,
        spaceID: Int? = nil,
        areaIDs: [Int] = [],
        gridSquare: String? = nil,
        nearAreaID: Int? = nil,
        nearPOIID: Int? = nil,
        nearbyIDs: [Int] = [],
        altitude: Double? = nil,
        isLevelAssumed: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.levelID = levelID
        self.point = point
        self.precision = precision
        self.precisionY = precisionY
        self.precisionRotation = precisionRotation
        self.precisionZ = precisionZ
        self.spaceID = spaceID
        self.areaIDs = areaIDs
        self.gridSquare = gridSquare
        self.nearAreaID = nearAreaID
        self.nearPOIID = nearPOIID
        self.nearbyIDs = nearbyIDs
        self.altitude = altitude
        self.isLevelAssumed = isLevelAssumed
    }

    /// A position found on the device, without c3nav, on a level that's assumed. Pass a
    /// main level: c3nav doesn't route from intermediate ones.
    public init(point: MapPoint, assumedLevel level: Level, precision: Double?, grid: MapSettings.Grid? = nil) {
        let custom = DroppedPoint(point: point, level: level, grid: grid)
        self.init(
            id: custom.customLocationID,
            title: String(localized: "My Location", bundle: .module),
            subtitle: custom.subtitle,
            levelID: level.id,
            point: point,
            precision: precision,
            gridSquare: grid?.square(at: point),
            isLevelAssumed: true
        )
    }

    public var levelPoint: LevelPoint {
        LevelPoint(levelID: levelID, point: point)
    }
}

extension C3NavPosition: Decodable {
    // Raw values are the API's snake_case keys after `.convertFromSnakeCase`.
    private enum CodingKeys: String, CodingKey {
        case id, title, subtitle, level, geometry, space, areas, gridSquare, nearArea, nearPoi, nearby, altitude
    }

    private struct Geometry: Decodable {
        let coordinates: MapPoint
    }

    /// Decodes c3nav's custom location; the precision comes from the response around it.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        levelID = try container.decode(Int.self, forKey: .level)
        point = try container.decode(Geometry.self, forKey: .geometry).coordinates
        precision = nil
        precisionY = nil
        precisionRotation = nil
        precisionZ = nil
        spaceID = try container.decodeIfPresent(Int.self, forKey: .space)
        areaIDs = try container.decodeIfPresent([Int].self, forKey: .areas) ?? []
        gridSquare = try container.decodeIfPresent(String.self, forKey: .gridSquare).flatMap { $0.isEmpty ? nil : $0 }
        nearAreaID = try container.decodeIfPresent(Int.self, forKey: .nearArea)
        nearPOIID = try container.decodeIfPresent(Int.self, forKey: .nearPoi)
        nearbyIDs = try container.decodeIfPresent([Int].self, forKey: .nearby) ?? []
        altitude = try container.decodeIfPresent(Double.self, forKey: .altitude)
        isLevelAssumed = false
    }
}
