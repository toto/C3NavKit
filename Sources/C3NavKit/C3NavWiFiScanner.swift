#if os(macOS) || targetEnvironment(macCatalyst)
import C3NavCore
#if os(macOS)
import CoreWLAN
#endif
import Foundation

/// Finds the Wi-Fi access points around a Mac with CoreWLAN, for
/// ``C3NavClient/locate(wifi:ibeacons:)``. For macOS and Mac Catalyst apps; iOS doesn't
/// let apps scan.
///
/// ``C3NavGPSPositioning`` does this by itself with ``C3NavGPSPositioning/usesWiFi``. Use the
/// scanner directly to ask c3nav for a position from Wi-Fi only:
///
/// ```swift
/// let position = try await client.locate(wifi: C3NavWiFiScanner.scan())
/// ```
///
/// macOS only tells the access points' addresses to apps with location access, which the
/// scanner doesn't ask for. Sandboxed apps also need the *Outgoing Connections* and
/// *Location* capabilities.
public enum C3NavWiFiScanner {
    public enum Failure: Error, Hashable, Sendable, LocalizedError {
        /// The Mac has no Wi-Fi, or the app isn't allowed to use it.
        case unavailable
        /// There are networks, but macOS doesn't tell their addresses.
        case locationAccessDenied

        public var errorDescription: String? {
            switch self {
            case .unavailable: String(localized: "Wi-Fi isn't available on this Mac.", bundle: .module)
            case .locationAccessDenied: String(localized: "Location access is off. Allow it in Settings to find your position.", bundle: .module)
            }
        }
    }

    // CoreWLAN blocks. Scans queue up, but don't hold up asking for the connected one.
    private static let scanQueue = DispatchQueue(label: "C3NavKit.WiFiScan", qos: .userInitiated)
    private static let connectionQueue = DispatchQueue(label: "C3NavKit.WiFiConnection", qos: .userInitiated)

    /// Scans for access points, which takes several seconds and can't be interrupted.
    ///
    /// - Returns: The access points, strongest first. Without hidden networks, and those
    ///   that opted out of being used for positioning with a name ending in `_nomap`.
    /// - Throws: ``Failure``, or CoreWLAN's errors, e.g. if Wi-Fi is off.
    public static func scan() async throws -> [WiFiMeasurement] {
        try await withCheckedThrowingContinuation { continuation in
            scanQueue.async {
                continuation.resume(with: Result {
                    guard let interface = WiFiInterface() else { throw Failure.unavailable }
                    let sightings = try interface.scan()
                    if !sightings.isEmpty, sightings.allSatisfy({ $0.bssid == nil }) {
                        throw Failure.locationAccessDenied
                    }
                    return measurements(from: sightings)
                })
            }
        }
    }

    /// The access point the Mac is connected to; `nil` without one or location access.
    public static func connectedAccessPoint() async -> WiFiMeasurement? {
        await withCheckedContinuation { continuation in
            connectionQueue.async {
                continuation.resume(returning: WiFiInterface()?.connected.flatMap { measurements(from: [$0]).first })
            }
        }
    }

    /// An access point as CoreWLAN reports it.
    struct Sighting: Hashable, Sendable {
        var bssid: String?
        var ssid: String?
        var signalStrength: Int
    }

    static func measurements(from sightings: [Sighting]) -> [WiFiMeasurement] {
        var strongest: [String: WiFiMeasurement] = [:]
        for sighting in sightings {
            // CoreWLAN reports 0 dBm when it doesn't know the signal strength.
            guard let bssid = sighting.bssid, let ssid = sighting.ssid, !ssid.isEmpty, !ssid.hasSuffix("_nomap"),
                  sighting.signalStrength < 0,
                  let measurement = WiFiMeasurement(bssid: bssid, ssid: ssid, signalStrength: sighting.signalStrength)
            else { continue }
            if let known = strongest[measurement.bssid], known.signalStrength >= measurement.signalStrength { continue }
            strongest[measurement.bssid] = measurement
        }
        return strongest.values.sorted { ($1.signalStrength, $0.bssid) < ($0.signalStrength, $1.bssid) }
    }
}

// MARK: - CoreWLAN

#if os(macOS)
/// The Mac's default Wi-Fi interface.
private struct WiFiInterface {
    private let interface: CWInterface

    init?() {
        guard let interface = CWWiFiClient.shared().interface() else { return nil }
        self.interface = interface
    }

    var connected: C3NavWiFiScanner.Sighting? {
        .init(bssid: interface.bssid(), ssid: interface.ssid(), signalStrength: interface.rssiValue())
    }

    func scan() throws -> [C3NavWiFiScanner.Sighting] {
        try interface.scanForNetworks(withName: nil).map {
            .init(bssid: $0.bssid, ssid: $0.ssid, signalStrength: $0.rssiValue)
        }
    }
}
#else
/// The Mac's default Wi-Fi interface.
///
/// CoreWLAN works in Mac Catalyst apps, but its headers mark everything as unavailable
/// there. So its classes are looked up at runtime, and these protocols declare the methods
/// used, exactly as in the headers. Should any be missing, there's no interface.
private struct WiFiInterface {
    @objc private protocol Client {
        @objc(interface) func interface() -> NSObject?
    }

    @objc private protocol Interface {
        @objc(bssid) func bssid() -> String?
        @objc(ssid) func ssid() -> String?
        @objc(rssiValue) func rssiValue() -> Int
        @objc(scanForNetworksWithName:error:) func scanForNetworks(withName name: String?) throws -> NSSet
    }

    @objc private protocol Network {
        @objc(bssid) func bssid() -> String?
        @objc(ssid) func ssid() -> String?
        @objc(rssiValue) func rssiValue() -> Int
    }

    private static let clientClass: NSObject.Type? = {
        guard dlopen("/System/Library/Frameworks/CoreWLAN.framework/CoreWLAN", RTLD_LAZY) != nil else { return nil }
        return NSClassFromString("CWWiFiClient") as? NSObject.Type
    }()

    private let interface: any Interface

    init?() {
        let shared = NSSelectorFromString("sharedWiFiClient")
        guard let clientClass = Self.clientClass, clientClass.responds(to: shared),
              let client = clientClass.perform(shared)?.takeUnretainedValue() as? NSObject,
              client.responds(to: #selector(Client.interface)),
              let interface = unsafeBitCast(client, to: (any Client).self).interface(),
              [
                  #selector(Interface.bssid), #selector(Interface.ssid), #selector(Interface.rssiValue),
                  #selector(Interface.scanForNetworks(withName:)),
              ].allSatisfy(interface.responds(to:))
        else { return nil }
        self.interface = unsafeBitCast(interface, to: (any Interface).self)
    }

    var connected: C3NavWiFiScanner.Sighting? {
        .init(bssid: interface.bssid(), ssid: interface.ssid(), signalStrength: interface.rssiValue())
    }

    func scan() throws -> [C3NavWiFiScanner.Sighting] {
        try interface.scanForNetworks(withName: nil).compactMap { element in
            guard let object = element as? NSObject,
                  [#selector(Network.bssid), #selector(Network.ssid), #selector(Network.rssiValue)].allSatisfy(object.responds(to:))
            else { return nil }
            let network = unsafeBitCast(object, to: (any Network).self)
            return .init(bssid: network.bssid(), ssid: network.ssid(), signalStrength: network.rssiValue())
        }
    }
}
#endif
#endif
