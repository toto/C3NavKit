import Foundation
import Testing
@testable import C3NavCore

struct LocationSearchTests {
    private static func location(
        _ id: Int,
        _ title: String,
        subtitle: String = "",
        searchTerms: String = "",
        level: Int? = 1,
        canSearch: Bool = true
    ) -> Location {
        Location(
            id: id,
            kind: .area,
            slug: "s:\(id)",
            title: title,
            subtitle: subtitle,
            point: level.map { LevelPoint(levelID: $0, point: .zero) },
            searchTerms: searchTerms,
            canSearch: canSearch
        )
    }

    let catalog = LocationCatalog(
        locations: [
            location(1, "Assembly Hall", subtitle: "Area, Level 1", level: 2),
            location(2, "Hall H", subtitle: "Space, Level 0", searchTerms: "Halle H"),
            location(3, "Hall 3", subtitle: "Space, Level 0"),
            location(4, "Bits & Bäume", subtitle: "Assembly, Hall 3, Level 0"),
            location(5, "Hallway Lounge", subtitle: "Area, Level 2", level: 3),
            location(6, "Secret Hall", canSearch: false),
            location(7, "Hall Level", level: nil),
        ],
        groups: []
    )

    @Test func rankingFollowsTheWebsite() {
        // Titles starting with the word (ties by title length, then order), then titles
        // starting with it as a prefix, then other whole-word matches, shorter first.
        #expect(catalog.search("hall").map(\.id) == [2, 3, 5, 4, 1])
    }

    @Test func moreLeadingTitleWordsRankHigher() {
        // Like the website, words match anywhere, so "h" alone matches a lot.
        #expect(catalog.search("hall h").first?.id == 2)
    }

    @Test func everyWordMustMatch() {
        #expect(catalog.search("hall nowhere").isEmpty)
    }

    @Test func searchesAcrossLevels() {
        #expect(Set(catalog.search("level").compactMap(\.point?.levelID)) == [1, 2, 3])
    }

    @Test func matchesSearchTermsAndSubtitles() {
        #expect(catalog.search("halle").map(\.id) == [2])
        #expect(catalog.search("assembly").map(\.id) == [1, 4])
    }

    @Test func ignoresCaseAndDiacritics() {
        #expect(catalog.search("BAUME").map(\.id) == [4])
        #expect(catalog.search("bäume").map(\.id) == [4])
    }

    @Test func skipsUnsearchableLocationsAndLocationsWithoutPoint() {
        #expect(!catalog.search("secret").contains { $0.id == 6 })
        #expect(!catalog.search("hall level").contains { $0.id == 7 })
    }

    @Test func emptyQueryFindsNothing() {
        #expect(catalog.search("   ").isEmpty)
    }

    @Test func respectsLimit() {
        #expect(catalog.search("hall", limit: 2).map(\.id) == [2, 3])
    }
}
