/// How a level relates to the route shown on the map; see
/// ``C3NavMapModel/routeLevelHighlights``.
public enum LevelHighlight: Hashable, Sendable {
    /// The route passes through the level.
    case visited
    /// The route starts on the level.
    case origin
    /// The route ends on the level.
    case destination
}
