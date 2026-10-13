import Foundation

/// A location shown on the map: a round icon with a label, or just a label.
public struct MapMarker: Identifiable, Hashable, Sendable {
    public enum Style: Hashable, Sendable {
        /// A round icon with the title next to it, for POIs, assemblies, …
        case pin
        /// Just the title, for large areas like halls.
        case label
    }

    /// The ID of the marked ``Location``.
    public var id: Int
    public var levelID: Int
    public var point: MapPoint
    public var title: String
    public var style: Style
    /// A Material Symbols name from c3nav, e.g. `restaurant`.
    public var icon: String?
    /// The color of the location's most important colored group. c3nav uses these
    /// pastels to fill areas.
    public var groupColor: SRGBColor?
    /// Hidden below this zoom.
    public var minZoom: Double
    /// Hidden above this zoom, e.g. a hall's name once its rooms have markers of their own.
    public var maxZoom: Double
    /// c3nav's label font size on the website, which also signals importance.
    public var fontSize: Double
    /// The priority of the location's most important group.
    public var groupPriority: Int
    /// Raise this to show a marker before others, e.g. for favorites. Only the selected
    /// marker comes before markers with a higher rank.
    public var rank: Int
    /// Whether the location is one of the person's favorites. The map model sets this
    /// for its `favoriteLocationIDs`; favorites come before other markers of
    /// the same ``rank``, and the standard marker style gives them a star.
    public var isFavorite: Bool

    public init(
        id: Int,
        levelID: Int,
        point: MapPoint,
        title: String,
        style: Style = .pin,
        icon: String? = nil,
        groupColor: SRGBColor? = nil,
        minZoom: Double = -10,
        maxZoom: Double = 10,
        fontSize: Double = 16,
        groupPriority: Int = 0,
        rank: Int = 0,
        isFavorite: Bool = false
    ) {
        self.id = id
        self.levelID = levelID
        self.point = point
        self.title = title
        self.style = style
        self.icon = icon
        self.groupColor = groupColor
        self.minZoom = minZoom
        self.maxZoom = maxZoom
        self.fontSize = fontSize
        self.groupPriority = groupPriority
        self.rank = rank
        self.isFavorite = isFavorite
    }

    /// The default marker for a location. Like the c3nav website's labels, this covers
    /// every location with a point and label settings; others return `nil`.
    public init?(location: Location, catalog: LocationCatalog) {
        guard let settings = location.labelSettings else { return nil }
        self.init(location: location, catalog: catalog, labelSettings: settings)
    }

    /// A marker for any location with a point, even one c3nav doesn't label, e.g. to show
    /// a selected location that has no marker of its own.
    public init?(anyLocation location: Location, catalog: LocationCatalog) {
        self.init(location: location, catalog: catalog, labelSettings: location.labelSettings ?? LabelSettings())
    }

    private init?(location: Location, catalog: LocationCatalog, labelSettings settings: LabelSettings) {
        guard let point = location.point else { return nil }
        let groups = catalog.groups(of: location).sorted {
            $0.priority != $1.priority ? $0.priority > $1.priority : $0.id < $1.id
        }
        self.init(
            id: location.id,
            levelID: point.levelID,
            point: point.point,
            title: location.labelOverride ?? location.title,
            style: location.icon == nil ? .label : .pin,
            icon: location.icon,
            groupColor: groups.lazy.compactMap(\.color).first,
            minZoom: settings.minZoom,
            maxZoom: settings.maxZoom,
            fontSize: settings.fontSize,
            groupPriority: groups.first?.priority ?? 0
        )
    }

    /// Whether the marker may be shown at `zoom` at all: within ``minZoom`` and
    /// ``maxZoom``, like labels on the c3nav website.
    public func isVisible(atZoom zoom: Double) -> Bool {
        zoom >= minZoom && zoom <= maxZoom
    }

    /// Whether this marker claims space before `other`. This is a strict total order:
    ///
    /// 1. The selected marker
    /// 2. Higher ``rank``
    /// 3. Favorites (``isFavorite``)
    /// 4. Lower ``minZoom``: markers shown from further out matter more
    /// 5. Higher ``groupPriority``
    /// 6. Larger ``fontSize``
    /// 7. Lower ``id``, to break ties
    ///
    /// The order doesn't depend on `zoom`: markers outside their zoom range aren't laid
    /// out at all (see ``isVisible(atZoom:)``), except for the selected one, which is first.
    public func precedes(_ other: MapMarker, atZoom zoom: Double, selectedID: Int? = nil) -> Bool {
        let isSelected = id == selectedID
        if isSelected != (other.id == selectedID) { return isSelected }
        if rank != other.rank { return rank > other.rank }
        if isFavorite != other.isFavorite { return isFavorite }
        if minZoom != other.minZoom { return minZoom < other.minZoom }
        if groupPriority != other.groupPriority { return groupPriority > other.groupPriority }
        if fontSize != other.fontSize { return fontSize > other.fontSize }
        return id < other.id
    }
}
