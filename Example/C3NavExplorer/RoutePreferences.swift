import C3NavKit
import Foundation
import Observation

/// The person's route options and recent start points on one instance, kept in
/// UserDefaults. C3NavKit doesn't store them; the app does, and hands the options to new
/// directions.
///
/// Way type and location IDs belong to an instance, so everything is kept per host.
@MainActor
@Observable
final class RoutePreferences {
    /// Applied to new directions; updated whenever the person changes them.
    var options: RouteOptions {
        didSet { save() }
    }

    /// Start points, newest first.
    private(set) var recentOrigins: [RouteEndpoint.Reference]

    static let recentLimit = 10

    @ObservationIgnored private let defaultsKey: String

    init(instance: URL) {
        defaultsKey = "routePreferences.\(instance.host() ?? instance.absoluteString)"
        let stored = UserDefaults.standard.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        options = stored?.options ?? RouteOptions()
        recentOrigins = stored?.recentOrigins ?? []
    }

    /// Remembers a start point, moving it to the front.
    func addRecentOrigin(_ endpoint: RouteEndpoint) {
        guard let reference = endpoint.reference else { return }
        recentOrigins.removeAll { $0 == reference }
        recentOrigins.insert(reference, at: 0)
        recentOrigins = Array(recentOrigins.prefix(Self.recentLimit))
        save()
    }

    /// The recent start points that still exist.
    func recentOrigins(in catalog: LocationCatalog?) -> [RouteEndpoint] {
        guard let catalog else { return [] }
        return recentOrigins.compactMap(catalog.endpoint(for:))
    }

    /// Drops preferences for way types the instance no longer has.
    func restrict(to wayTypes: [WayType]) {
        guard !wayTypes.isEmpty else { return }
        let restricted = options.restricted(to: wayTypes)
        if restricted != options {
            options = restricted
        }
    }

    private struct Stored: Codable {
        var options: RouteOptions
        var recentOrigins: [RouteEndpoint.Reference]
    }

    private func save() {
        let data = try? JSONEncoder().encode(Stored(options: options, recentOrigins: recentOrigins))
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}
