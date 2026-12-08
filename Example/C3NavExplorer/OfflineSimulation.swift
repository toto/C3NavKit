import Foundation

/// Fails every request while the "Simulate Offline" debug switch is on, so offline
/// behavior can be tried without turning off the network.
nonisolated final class OfflineSimulation: URLProtocol {
    static let defaultsKey = "simulateOffline"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: defaultsKey)
    }

    /// A session that goes through the simulation, and through the positioning simulation
    /// (``PositioningSimulation``) unless offline.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.protocolClasses = [OfflineSimulation.self, PositioningSimulation.self] + (configuration.protocolClasses ?? [])
        return URLSession(configuration: configuration)
    }()

    override class func canInit(with request: URLRequest) -> Bool {
        isEnabled
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}
