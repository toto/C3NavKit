import Foundation

/// A group of locations, e.g. "Bar" or "WC", from `/api/v2/map/locations/full/`.
public struct LocationGroup: Identifiable, Hashable, Sendable {
    public let id: Int
    /// Identifies the group in c3nav URLs, e.g. `wc`.
    public let slug: String
    public let title: String
    /// What the group is, e.g. "WC Group, 44 locations".
    public let subtitle: String
    public let categoryID: Int
    /// Higher is more important, e.g. Helpdesk 200, Assembly 180, Project 140.
    public let priority: Int
    public let hierarchy: Int
    /// The (usually pastel) color c3nav fills the group's areas with.
    public let color: SRGBColor?
    /// A Material Symbols name, e.g. `local_bar`.
    public let icon: String?
    public let locationIDs: [Int]
    /// Extra words the group can be found by, e.g. its German title.
    public let searchTerms: String
    /// Whether the group should show up in search results and filters. c3nav's technical
    /// groups (e.g. the ones that only set a color) aren't searchable.
    public let canSearch: Bool

    public init(
        id: Int,
        slug: String,
        title: String,
        subtitle: String = "",
        categoryID: Int = 0,
        priority: Int = 0,
        hierarchy: Int = 0,
        color: SRGBColor? = nil,
        icon: String? = nil,
        locationIDs: [Int] = [],
        searchTerms: String = "",
        canSearch: Bool = true
    ) {
        self.id = id
        self.slug = slug
        self.title = title
        self.subtitle = subtitle
        self.categoryID = categoryID
        self.priority = priority
        self.hierarchy = hierarchy
        self.color = color
        self.icon = icon
        self.locationIDs = locationIDs
        self.searchTerms = searchTerms
        self.canSearch = canSearch
    }
}

extension LocationGroup: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case slug
        case effectiveSlug
        case title
        case subtitle
        case categoryID = "category"
        case priority
        case hierarchy
        case color
        case icon = "effectiveIcon"
        case locationIDs = "locations"
        case searchTerms = "addSearch"
        case canSearch
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(Int.self, forKey: .id),
            // Many locations have no slug of their own; the effective one (e.g. `s:51`)
            // is what c3nav uses in URLs.
            slug: try container.decodeIfPresent(String.self, forKey: .effectiveSlug)
                ?? container.decodeIfPresent(String.self, forKey: .slug)
                ?? String(container.decode(Int.self, forKey: .id)),
            title: try container.decode(String.self, forKey: .title),
            subtitle: try container.decodeIfPresent(String.self, forKey: .subtitle) ?? "",
            categoryID: try container.decodeIfPresent(Int.self, forKey: .categoryID) ?? 0,
            priority: try container.decodeIfPresent(Int.self, forKey: .priority) ?? 0,
            hierarchy: try container.decodeIfPresent(Int.self, forKey: .hierarchy) ?? 0,
            color: try container.decodeIfPresent(String.self, forKey: .color).flatMap(SRGBColor.init(hex:)),
            icon: try container.decodeIfPresent(String.self, forKey: .icon),
            locationIDs: try container.decodeIfPresent([Int].self, forKey: .locationIDs) ?? [],
            searchTerms: try container.decodeIfPresent(String.self, forKey: .searchTerms) ?? "",
            canSearch: try container.decodeIfPresent(Bool.self, forKey: .canSearch) ?? true
        )
    }
}
