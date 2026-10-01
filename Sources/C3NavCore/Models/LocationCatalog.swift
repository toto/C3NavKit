import Foundation

/// All locations of an instance and the groups they belong to.
public struct LocationCatalog: Sendable {
    public let locations: [Location]
    public let groups: [LocationGroup]
    /// The area covered by all locations with a point, on all levels: where the venue
    /// actually is. Usually much smaller than ``MapManifest/bounds``.
    public let contentBounds: MapRect?

    private let locationsByID: [Int: Location]
    private let groupsByID: [Int: LocationGroup]
    let searchIndex: LocationSearchIndex

    public init(locations: [Location], groups: [LocationGroup]) {
        self.locations = locations
        self.groups = groups
        locationsByID = Dictionary(locations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        groupsByID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        searchIndex = LocationSearchIndex(locations: locations)
        contentBounds = locations.reduce(nil) { bounds, location -> MapRect? in
            guard let point = location.point?.point else { return bounds }
            var covered = MapRect(min: point, max: point)
            if let locationBounds = location.bounds {
                covered = covered.union(locationBounds)
            }
            return bounds.map { $0.union(covered) } ?? covered
        }
    }

    public func location(id: Int) -> Location? {
        locationsByID[id]
    }

    public func group(id: Int) -> LocationGroup? {
        groupsByID[id]
    }

    /// The location's groups that are part of the catalog. Some groups aren't public, so
    /// this can be fewer than ``Location/groupIDs``.
    public func groups(of location: Location) -> [LocationGroup] {
        location.groupIDs.compactMap { groupsByID[$0] }
    }
}

extension LocationCatalog: Decodable {
    // The endpoint returns locations and groups mixed in one array. Entries of other types
    // (newer c3nav versions may add some) are skipped.
    public init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var locations: [Location] = []
        var groups: [LocationGroup] = []
        while !container.isAtEnd {
            switch try container.decode(Entry.self) {
            case .location(let location): locations.append(location)
            case .group(let group): groups.append(group)
            case .unsupported: break
            }
        }
        self.init(locations: locations, groups: groups)
    }

    private enum Entry: Decodable {
        case location(Location)
        case group(LocationGroup)
        case unsupported

        private enum CodingKeys: String, CodingKey {
            case locationtype
        }

        init(from decoder: any Decoder) throws {
            let type = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .locationtype)
            if type == "locationgroup" {
                self = .group(try LocationGroup(from: decoder))
            } else if Location.Kind(rawValue: type) != nil {
                self = .location(try Location(from: decoder))
            } else {
                self = .unsupported
            }
        }
    }
}
