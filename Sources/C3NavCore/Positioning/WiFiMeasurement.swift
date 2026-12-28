import Foundation

/// One Wi-Fi access point as seen by the device, sent to c3nav to locate it; see
/// ``C3NavClient/locate(wifi:ibeacons:)``.
public struct WiFiMeasurement: Hashable, Sendable {
    /// Sent when the signal strength isn't known, as c3nav requires one. It makes no
    /// difference with a single access point.
    public static let assumedSignalStrength = -50

    /// The access point's MAC address, as c3nav writes it: lowercase, with two digits for
    /// each byte, e.g. `00:1a:2b:03:04:05`.
    public let bssid: String
    /// The network's name. Some instances only use access points of certain networks.
    public var ssid: String
    /// The received signal strength in dBm, always negative.
    public var signalStrength: Int

    /// - Parameters:
    ///   - bssid: The access point's MAC address. Leading zeros may be missing, as in what
    ///     iOS reports.
    ///   - signalStrength: In dBm. Leave it out if you don't know it.
    /// - Returns: `nil` if `bssid` isn't the address of an access point.
    public init?(bssid: String, ssid: String, signalStrength: Int = assumedSignalStrength) {
        let bytes = bssid.split(separator: ":", omittingEmptySubsequences: false).compactMap { part in
            part.count <= 2 && part.allSatisfy(\.isHexDigit) ? UInt8(part, radix: 16) : nil
        }
        guard bytes.count == 6, bssid.count(where: { $0 == ":" }) == 5, bytes.contains(where: { $0 != 0 }) else { return nil }
        self.bssid = bytes.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined(separator: ":")
        self.ssid = ssid
        self.signalStrength = min(signalStrength, -1)
    }
}

extension WiFiMeasurement: Encodable {
    private enum CodingKeys: String, CodingKey {
        case bssid, ssid
        case signalStrength = "rssi"
    }
}
