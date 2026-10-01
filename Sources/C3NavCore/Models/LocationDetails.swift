import Foundation

/// Everything c3nav says about a location, from `/api/v2/map/locations/{id}/display/`:
/// label/value rows (translated by the server into the request's language), and an
/// optional external link, e.g. to an assembly's page in the congress hub.
public struct LocationDetails: Hashable, Sendable {
    /// A reference to another location, e.g. the space an area is in.
    public struct Reference: Identifiable, Hashable, Sendable, Decodable {
        public let id: Int
        public let slug: String?
        public let title: String
        /// Whether the location can be searched for (and so selected).
        public let canSearch: Bool

        public init(id: Int, slug: String?, title: String, canSearch: Bool = true) {
            self.id = id
            self.slug = slug
            self.title = title
            self.canSearch = canSearch
        }

        private enum CodingKeys: String, CodingKey {
            case id, slug, title, canSearch
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                id: try container.decode(Int.self, forKey: .id),
                slug: try container.decodeIfPresent(String.self, forKey: .slug),
                title: try container.decode(String.self, forKey: .title),
                canSearch: try container.decodeIfPresent(Bool.self, forKey: .canSearch) ?? true
            )
        }
    }

    public enum Value: Hashable, Sendable {
        case text(String)
        case location(Reference)
        case locations([Reference])
        /// No value, e.g. no access restriction.
        case empty
    }

    public struct Row: Identifiable, Hashable, Sendable {
        /// The row's position.
        public let id: Int
        /// Translated, e.g. "Space" or "Raum".
        public let title: String
        public let value: Value
        /// Rows that only matter to c3nav's editors: ID, slug, icon, and whether the
        /// location is searchable or can be described.
        public let isTechnical: Bool

        public init(id: Int, title: String, value: Value, isTechnical: Bool = false) {
            self.id = id
            self.title = title
            self.value = value
            self.isTechnical = isTechnical
        }
    }

    public struct ExternalLink: Hashable, Sendable, Decodable {
        /// E.g. "view in hub".
        public let title: String
        public let url: URL

        public init(title: String, url: URL) {
            self.title = title
            self.url = url
        }
    }

    public let id: Int
    public let levelID: Int?
    public let rows: [Row]
    public let externalLink: ExternalLink?

    public init(id: Int, levelID: Int? = nil, rows: [Row], externalLink: ExternalLink? = nil) {
        self.id = id
        self.levelID = levelID
        self.rows = rows
        self.externalLink = externalLink
    }

    /// The rows worth showing to people: no technical or empty ones.
    public var visibleRows: [Row] {
        rows.filter { !$0.isTechnical && $0.value != .empty }
    }
}

extension LocationDetails: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case level
        case display
        case externalLink = "externalUrl"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(Int.self, forKey: .id)
        let pairs = try container.decode([DisplayPair].self, forKey: .display)
        let startsWithID = pairs.count > 1 && pairs[1].value == .text(String(id))
        let rows = pairs.enumerated().map { index, pair in
            Row(
                id: index,
                title: pair.title,
                value: pair.value,
                isTechnical: Self.isTechnical(title: pair.title, index: index, startsWithID: startsWithID)
            )
        }
        self.init(
            id: id,
            levelID: try? container.decodeIfPresent(Int.self, forKey: .level),
            rows: rows,
            externalLink: try? container.decodeIfPresent(ExternalLink.self, forKey: .externalLink)
        )
    }

    /// Row titles are translated, so technical rows are recognized by where c3nav puts
    /// them and by their value: the ID is always second, followed by the slug; the
    /// searchable, can-describe and icon rows by their (English or German) titles.
    static func isTechnical(title: String, index: Int, startsWithID: Bool) -> Bool {
        if startsWithID, index == 1 || index == 2 {
            return true
        }
        return technicalTitles.contains(title.lowercased().replacingOccurrences(of: "\u{AD}", with: ""))
    }

    private static let technicalTitles: Set<String> = ["searchable", "suchbar", "can describe", "beschreibend", "icon"]

    /// A `[title, value]` pair, where the value is text, a location, a list of locations
    /// or null.
    private struct DisplayPair: Decodable {
        let title: String
        let value: Value

        init(from decoder: any Decoder) throws {
            var container = try decoder.unkeyedContainer()
            title = try container.decode(String.self)
            if try container.decodeNil() {
                value = .empty
            } else if let text = try? container.decode(String.self) {
                value = .text(text)
            } else if let number = try? container.decode(Double.self) {
                value = .text(number.formatted())
            } else if let reference = try? container.decode(Reference.self) {
                value = .location(reference)
            } else if let references = try? container.decode([Reference].self) {
                value = references.isEmpty ? .empty : .locations(references)
            } else {
                value = .empty
            }
        }
    }
}

extension Location {
    /// The location's page on the c3nav website, e.g. for sharing:
    /// `https://39c3.c3nav.de/l/chaospost/`.
    public func shareURL(instance: URL) -> URL {
        instance.appending(path: "l/\(slug)/")
    }
}
