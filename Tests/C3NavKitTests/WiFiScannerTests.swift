#if os(macOS) || targetEnvironment(macCatalyst)
import C3NavCore
import Foundation
import Testing
@testable import C3NavKit

struct WiFiScannerTests {
    @Test func keepsUsableAccessPointsOnly() {
        let measurements = C3NavWiFiScanner.measurements(from: [
            .init(bssid: "0:1:2:3:4:5", ssid: "40C3", signalStrength: -70),
            .init(bssid: "00:01:02:03:04:06", ssid: "40C3", signalStrength: -50),
            // Seen twice.
            .init(bssid: "00:01:02:03:04:05", ssid: "40C3", signalStrength: -60),
            .init(bssid: "00:01:02:03:04:07", ssid: "Home_nomap", signalStrength: -40),
            .init(bssid: "00:01:02:03:04:08", ssid: nil, signalStrength: -40),
            .init(bssid: "00:01:02:03:04:09", ssid: "", signalStrength: -40),
            .init(bssid: "00:01:02:03:04:0a", ssid: "Unknown strength", signalStrength: 0),
            .init(bssid: nil, ssid: "No location access", signalStrength: -40),
        ])
        #expect(measurements.map(\.bssid) == ["00:01:02:03:04:06", "00:01:02:03:04:05"])
        #expect(measurements.map(\.signalStrength) == [-50, -60])
    }

    /// Needs a Mac with Wi-Fi, so it only runs on request: `C3NAV_WIFI_TESTS=1`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["C3NAV_WIFI_TESTS"] != nil))
    func talksToCoreWLAN() async throws {
        do {
            let measurements = try await C3NavWiFiScanner.scan()
            #expect(measurements.allSatisfy { $0.signalStrength < 0 })
        } catch C3NavWiFiScanner.Failure.locationAccessDenied {
            // Networks were found, but tests usually have no location access.
        }
        _ = await C3NavWiFiScanner.connectedAccessPoint()
    }
}
#endif
