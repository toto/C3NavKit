import Foundation

extension LocationCatalog {
    /// Finds locations on all levels, the way the c3nav website does.
    ///
    /// Every word of the query must appear in a location's title, subtitle, slug or
    /// ``Location/searchTerms`` (case- and diacritic-insensitively). Results are ranked by
    ///
    /// 1. how many query words match the title's words from its start, the last one as a
    ///    prefix ("hall" finds "Hall H" before "Assembly Hall"),
    /// 2. how many query words match whole words,
    /// 3. how many query words match the start of a word,
    /// 4. shorter titles,
    /// 5. catalog order.
    ///
    /// Only returns searchable locations with a point on the map.
    public func search(_ query: String, limit: Int = 50) -> [Location] {
        let queryWords = LocationSearchIndex.words(in: query)
        guard !queryWords.isEmpty else { return [] }

        return searchIndex.entries
            .compactMap { entry in entry.rank(for: queryWords).map { (entry, $0) } }
            .sorted { $0.1 < $1.1 }
            .prefix(limit)
            .map { locations[$0.0.index] }
    }

    /// Finds groups, e.g. "WC" or "Bar", to show all their locations at once (see
    /// ``LocationFilter``). Searches ``filterGroups`` by title, subtitle, slug and
    /// ``LocationGroup/searchTerms``, matching and ranking like ``search(_:limit:)``.
    public func searchGroups(_ query: String, limit: Int = 10) -> [LocationGroup] {
        let queryWords = LocationSearchIndex.words(in: query)
        guard !queryWords.isEmpty else { return [] }

        return groupSearchIndex.entries
            .compactMap { entry in entry.rank(for: queryWords).map { (entry, $0) } }
            .sorted { $0.1 < $1.1 }
            .prefix(limit)
            .map { filterGroups[$0.0.index] }
    }
}

/// Normalized search text for each searchable location (or group), built once per catalog.
struct LocationSearchIndex: Sendable {
    struct Entry: Sendable {
        /// The position of the location or group in the array the index was built from.
        let index: Int
        let titleWords: [String]
        let titleLength: Int
        /// All searchable words, separated and surrounded by single spaces.
        let text: String

        init(index: Int, title: String, more: [String]) {
            self.index = index
            titleWords = LocationSearchIndex.words(in: title)
            titleLength = title.count
            text = " " + (titleWords + more.flatMap(LocationSearchIndex.words(in:))).joined(separator: " ") + " "
        }

        /// `nil` if the location doesn't match.
        func rank(for queryWords: [String]) -> Rank? {
            guard queryWords.allSatisfy({ text.contains($0) }) else { return nil }

            var leadingTitleWords = 0
            for (index, word) in queryWords.enumerated() {
                guard index < titleWords.count else { break }
                let isLast = index == queryWords.count - 1
                guard titleWords[index] == word || (isLast && titleWords[index].hasPrefix(word)) else { break }
                leadingTitleWords += 1
            }

            var wholeWords = 0
            var wordStarts = 0
            for word in queryWords {
                if text.contains(" \(word) ") {
                    wholeWords += 1
                } else if text.contains(" \(word)") {
                    wordStarts += 1
                }
            }

            return Rank(
                leadingTitleWords: leadingTitleWords,
                wholeWords: wholeWords,
                wordStarts: wordStarts,
                titleLength: titleLength,
                index: index
            )
        }
    }

    /// Smaller is better.
    struct Rank: Comparable {
        let leadingTitleWords: Int
        let wholeWords: Int
        let wordStarts: Int
        let titleLength: Int
        let index: Int

        static func < (lhs: Rank, rhs: Rank) -> Bool {
            if lhs.leadingTitleWords != rhs.leadingTitleWords { return lhs.leadingTitleWords > rhs.leadingTitleWords }
            if lhs.wholeWords != rhs.wholeWords { return lhs.wholeWords > rhs.wholeWords }
            if lhs.wordStarts != rhs.wordStarts { return lhs.wordStarts > rhs.wordStarts }
            if lhs.titleLength != rhs.titleLength { return lhs.titleLength < rhs.titleLength }
            return lhs.index < rhs.index
        }
    }

    let entries: [Entry]

    init(locations: [Location]) {
        entries = locations.enumerated().compactMap { index, location in
            guard location.canSearch, location.point != nil else { return nil }
            return Entry(index: index, title: location.title, more: [location.subtitle, location.slug, location.searchTerms])
        }
    }

    init(groups: [LocationGroup]) {
        entries = groups.enumerated().map { index, group in
            Entry(index: index, title: group.title, more: [group.subtitle, group.slug, group.searchTerms])
        }
    }

    static func words(in string: String) -> [String] {
        string
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }
}
