import Foundation
import Testing
@testable import C3NavCore
@testable import C3NavKit

struct LocalizationTests {
    /// The String Catalogs in the source tree.
    static let catalogs = ["C3NavKit", "C3NavCore"].map { module in
        URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/\(module)/Resources/Localizable.xcstrings")
    }

    @Test(arguments: catalogs)
    func everyStringIsTranslatedToGerman(catalog: URL) throws {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as! [String: Any]
        let strings = json["strings"] as! [String: [String: Any]]
        #expect(!strings.isEmpty)
        for (key, entry) in strings {
            let localizations = entry["localizations"] as? [String: Any]
            #expect(localizations?["de"] != nil, "missing German for \"\(key)\"")
        }
    }

    private func german(_ bundle: Bundle) throws -> Bundle {
        try #require(bundle.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
    }

    @Test func germanLookups() throws {
        let kit = try german(KitResources.bundle)
        #expect(kit.localizedString(forKey: "Offline Map", value: nil, table: nil) == "Offline-Karte")
        #expect(kit.localizedString(forKey: "Favorite", value: nil, table: nil) == "Favorit")
        let plural = kit.localizedString(forKey: "%lld tiles couldn't be downloaded. Try again to finish the download.", value: nil, table: nil)
        #expect(String(format: plural, locale: Locale(identifier: "de"), 1).hasPrefix("1 Kachel konnte"))
        #expect(String(format: plural, locale: Locale(identifier: "de"), 3).hasPrefix("3 Kacheln konnten"))

        let core = try german(CoreResources.bundle)
        #expect(core.localizedString(forKey: "The server sent an invalid response.", value: nil, table: nil) == "Der Server hat eine ungültige Antwort gesendet.")
    }

    @Test func errorMessagesComeFromTheCatalogs() {
        #expect(OfflineMap.Failure.incomplete(failedTiles: 1).errorDescription == "1 tile couldn't be downloaded. Try again to finish the download.")
        #expect(OfflineMap.Failure.incomplete(failedTiles: 2).errorDescription == "2 tiles couldn't be downloaded. Try again to finish the download.")
        #expect(C3NavError.httpStatus(503, body: nil).errorDescription == "The server responded with HTTP 503.")
    }
}
