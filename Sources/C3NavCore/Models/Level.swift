import Foundation

/// A floor of the venue, from `/api/v2/mapdata/levels/`.
public struct Level: Identifiable, Hashable, Sendable, Decodable {
    public let id: Int
    public let slug: String
    /// Localized title, e.g. "Level 1".
    public let title: String
    /// Compact label for level pickers, e.g. "1".
    public let shortLabel: String
    public let levelIndex: String
    /// The level this one sits on top of. Set for intermediate levels (e.g. "Level 0 → 1"),
    /// which the c3nav frontend doesn't offer in its level picker.
    public let onTopOf: Int?
    /// Altitude of the floor in meters.
    public let baseAltitude: Double

    public var isIntermediate: Bool { onTopOf != nil }

    public init(
        id: Int,
        slug: String,
        title: String,
        shortLabel: String,
        levelIndex: String,
        onTopOf: Int? = nil,
        baseAltitude: Double
    ) {
        self.id = id
        self.slug = slug
        self.title = title
        self.shortLabel = shortLabel
        self.levelIndex = levelIndex
        self.onTopOf = onTopOf
        self.baseAltitude = baseAltitude
    }
}
