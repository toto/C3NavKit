import Foundation

/// A place people can search for, from `/api/v2/map/locations/full/`: a level, space,
/// area or point of interest.
public struct Location: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case level
        case space
        case area
        case poi
    }

    public let id: Int
    public let kind: Kind
    /// Identifies the location in c3nav URLs, e.g. `hall-h` or `s:51`.
    public let slug: String
    /// Localized title, e.g. "Gate H2: Delivery West/Hall H".
    public let title: String
    /// Kind and whereabouts, e.g. "Gate, B8, Outside North, Level 0".
    public let subtitle: String
    /// A shorter title for map labels, e.g. "Gate H2", if the editors set one.
    public let labelOverride: String?
    /// A [Material Symbols](https://fonts.google.com/icons) name, e.g. `restaurant`,
    /// inherited from the location's groups if it has none of its own.
    public let icon: String?
    /// When and how large c3nav labels this location. `nil` means no label.
    public let labelSettings: LabelSettings?
    /// Where the location is shown on the map.
    public let point: LevelPoint?
    public let bounds: MapRect?
    /// IDs of the ``LocationGroup``s the location belongs to.
    public let groupIDs: [Int]
    /// Extra words the location can be found by, e.g. its German title.
    public let searchTerms: String
    /// Whether the location should show up in search results.
    public let canSearch: Bool
    /// The ID of the space an area or POI is in, e.g. the hall a stage is in. `nil` for
    /// spaces and levels.
    public let spaceID: Int?

    public init(
        id: Int,
        kind: Kind,
        slug: String,
        title: String,
        subtitle: String = "",
        labelOverride: String? = nil,
        icon: String? = nil,
        labelSettings: LabelSettings? = nil,
        point: LevelPoint? = nil,
        bounds: MapRect? = nil,
        groupIDs: [Int] = [],
        searchTerms: String = "",
        canSearch: Bool = true,
        spaceID: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.slug = slug
        self.title = title
        self.subtitle = subtitle
        self.labelOverride = labelOverride
        self.icon = icon
        self.labelSettings = labelSettings
        self.point = point
        self.bounds = bounds
        self.groupIDs = groupIDs
        self.searchTerms = searchTerms
        self.canSearch = canSearch
        self.spaceID = spaceID
    }
}

extension Location: Decodable {
    // Raw values are the API's snake_case keys after `.convertFromSnakeCase`.
    private enum CodingKeys: String, CodingKey {
        case id
        case kind = "locationtype"
        case slug
        case effectiveSlug
        case title
        case subtitle
        case labelOverride
        case icon = "effectiveIcon"
        case labelSettings = "effectiveLabelSettings"
        case point
        case bounds
        case groupIDs = "groups"
        case searchTerms = "addSearch"
        case canSearch
        case spaceID = "space"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kindName = try container.decode(String.self, forKey: .kind)
        guard let kind = Kind(rawValue: kindName) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "Unknown location type \(kindName)")
        }
        self.init(
            id: try container.decode(Int.self, forKey: .id),
            kind: kind,
            // Many locations have no slug of their own; the effective one (e.g. `s:51`)
            // is what c3nav uses in URLs.
            slug: try container.decodeIfPresent(String.self, forKey: .effectiveSlug)
                ?? container.decodeIfPresent(String.self, forKey: .slug)
                ?? String(container.decode(Int.self, forKey: .id)),
            title: try container.decode(String.self, forKey: .title),
            subtitle: try container.decodeIfPresent(String.self, forKey: .subtitle) ?? "",
            labelOverride: try container.decodeIfPresent(String.self, forKey: .labelOverride).flatMap { $0.isEmpty ? nil : $0 },
            icon: try container.decodeIfPresent(String.self, forKey: .icon),
            labelSettings: try container.decodeIfPresent(LabelSettings.self, forKey: .labelSettings),
            point: try container.decodeIfPresent(LevelPoint.self, forKey: .point),
            bounds: try container.decodeIfPresent(MapRect.self, forKey: .bounds),
            groupIDs: try container.decodeIfPresent([Int].self, forKey: .groupIDs) ?? [],
            searchTerms: try container.decodeIfPresent(String.self, forKey: .searchTerms) ?? "",
            canSearch: try container.decodeIfPresent(Bool.self, forKey: .canSearch) ?? true,
            spaceID: try container.decodeIfPresent(Int.self, forKey: .spaceID)
        )
    }
}

/// A point on a particular level.
public struct LevelPoint: Hashable, Sendable {
    public var levelID: Int
    public var point: MapPoint

    public init(levelID: Int, point: MapPoint) {
        self.levelID = levelID
        self.point = point
    }
}

extension LevelPoint: Decodable {
    // The API encodes these as `[levelID, x, y]`.
    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        levelID = try container.decode(Int.self)
        point = MapPoint(x: try container.decode(Double.self), y: try container.decode(Double.self))
    }
}

/// When and how large c3nav labels a location.
public struct LabelSettings: Hashable, Sendable {
    /// Hidden below this zoom.
    public var minZoom: Double
    /// Above this zoom, the website shows the label only where there's room left over.
    public var maxZoom: Double
    /// The label's font size on the website, in CSS pixels.
    public var fontSize: Double

    public init(minZoom: Double = -10, maxZoom: Double = 10, fontSize: Double = 16) {
        self.minZoom = minZoom
        self.maxZoom = maxZoom
        self.fontSize = fontSize
    }
}

extension LabelSettings: Decodable {
    private enum CodingKeys: String, CodingKey {
        case minZoom, maxZoom, fontSize
    }

    // Missing values fall back to what the website assumes.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            minZoom: try container.decodeIfPresent(Double.self, forKey: .minZoom) ?? -10,
            maxZoom: try container.decodeIfPresent(Double.self, forKey: .maxZoom) ?? 10,
            fontSize: try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? 16
        )
    }
}
