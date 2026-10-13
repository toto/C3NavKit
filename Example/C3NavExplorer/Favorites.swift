import C3NavKit
import Foundation
import Observation

/// The person's favorite locations of one instance, kept in UserDefaults. C3NavKit doesn't
/// store favorites; the app does, and hands them to ``C3NavMapModel/favoriteLocationIDs``.
///
/// Location IDs belong to an instance (39C3's and 38C3's differ), so favorites are kept
/// per host.
@MainActor
@Observable
final class Favorites {
    private(set) var ids: Set<Int>
    @ObservationIgnored private let defaultsKey: String

    init(instance: URL) {
        defaultsKey = "favorites.\(instance.host() ?? instance.absoluteString)"
        ids = Set(UserDefaults.standard.array(forKey: defaultsKey) as? [Int] ?? [])
    }

    func contains(_ location: Location) -> Bool {
        ids.contains(location.id)
    }

    func toggle(_ location: Location) {
        if ids.contains(location.id) {
            ids.remove(location.id)
        } else {
            ids.insert(location.id)
        }
        UserDefaults.standard.set(ids.sorted(), forKey: defaultsKey)
    }

    /// The favorites that are in the catalog, by title.
    func locations(in catalog: LocationCatalog?) -> [Location] {
        guard let catalog else { return [] }
        return ids.compactMap(catalog.location(id:))
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
