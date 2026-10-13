import Foundation

/// How c3nav should route: what to optimize for, how fast people walk, and which kinds
/// of ways (stairs, escalators, elevators, …) to avoid.
///
/// Options are sent with every route request; c3nav applies them on top of the instance's
/// defaults. Store them per instance: way type IDs differ between instances.
public struct RouteOptions: Hashable, Sendable, Codable {
    public enum Mode: String, Hashable, Sendable, Codable, CaseIterable {
        case fastest
        case shortest
    }

    public enum WalkSpeed: String, Hashable, Sendable, Codable, CaseIterable {
        case slow
        case `default`
        case fast
    }

    public var mode: Mode
    public var walkSpeed: WalkSpeed
    /// Preferences by ``WayType/id``. Way types without one get the instance's default.
    ///
    /// ``WayTypePreference/avoidUp`` and ``WayTypePreference/avoidDown`` only work for way
    /// types that change levels, like stairs; c3nav rejects them for others.
    public var wayTypes: [Int: WayTypePreference]

    public init(mode: Mode = .fastest, walkSpeed: WalkSpeed = .default, wayTypes: [Int: WayTypePreference] = [:]) {
        self.mode = mode
        self.walkSpeed = walkSpeed
        self.wayTypes = wayTypes
    }

    /// Whether ways of a type are avoided in some direction.
    public func avoids(_ wayTypeID: Int) -> Bool? {
        wayTypes[wayTypeID].map { $0 != .allow }
    }

    // Way type IDs are JSON object keys, so they're strings on the wire. Unknown values
    // (e.g. from a newer server) are left out.
    private enum CodingKeys: String, CodingKey {
        case mode, walkSpeed, wayTypes
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = (try? container.decode(Mode.self, forKey: .mode)) ?? .fastest
        walkSpeed = (try? container.decode(WalkSpeed.self, forKey: .walkSpeed)) ?? .default
        let raw = try container.decodeIfPresent([String: String].self, forKey: .wayTypes) ?? [:]
        wayTypes = Dictionary(uniqueKeysWithValues: raw.compactMap { key, value in
            guard let id = Int(key), let preference = WayTypePreference(rawValue: value) else { return nil }
            return (id, preference)
        })
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(mode, forKey: .mode)
        try container.encode(walkSpeed, forKey: .walkSpeed)
        try container.encode(Dictionary(uniqueKeysWithValues: wayTypes.map { (String($0.key), $0.value.rawValue) }), forKey: .wayTypes)
    }

    /// Leaves out preferences for way types the instance doesn't have, e.g. after loading
    /// options stored for an older version of the map.
    public func restricted(to wayTypes: [WayType]) -> RouteOptions {
        var options = self
        let ids = Set(wayTypes.map(\.id))
        options.wayTypes = options.wayTypes.filter { ids.contains($0.key) }
        return options
    }
}

/// Whether to use ways of a type.
public enum WayTypePreference: String, Hashable, Sendable, Codable, CaseIterable {
    case allow
    case avoidUp = "avoid_up"
    case avoidDown = "avoid_down"
    case avoid
}

/// A kind of way with its own routing rules, e.g. stairs, escalators or elevators, from
/// `/api/v2/mapdata/waytypes/`.
public struct WayType: Identifiable, Hashable, Sendable, Decodable {
    public let id: Int
    /// Localized title, e.g. "stairs".
    public let title: String

    public init(id: Int, title: String) {
        self.id = id
        self.title = title
    }
}
