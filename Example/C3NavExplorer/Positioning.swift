import C3NavKit
import SwiftUI

/// "Where Am I?" and the live position, with GPS, real beacons or, with the "Simulate
/// Beacons" debug switch, made-up ones; see ``PositioningSimulation``.
@Observable
final class ExplorerPositioning {
    enum Source: String, CaseIterable {
        case beacons
        case gps
    }

    private(set) var beacons: C3NavBeaconPositioning
    private(set) var gps: C3NavGPSPositioning
    private(set) var isLocating = false
    /// Why the last "Where Am I?" found nothing, for an alert.
    var failure: String?

    /// What finds the position.
    var source = Source.beacons {
        didSet {
            guard source != oldValue else { return }
            beacons.stop()
            gps.stop()
            startIfLive()
        }
    }

    /// Whether GPS also uses the connected Wi-Fi access point, e.g. to tell the level, and on
    /// Macs all access points around.
    var usesWiFi = false {
        didSet {
            guard usesWiFi != oldValue else { return }
            gps.stop()
            gps.usesWiFi = usesWiFi
            if source == .gps { startIfLive() }
        }
    }

    /// Whether the position is updated continuously, shown in ``LivePositionChip``.
    var isLive = false {
        didSet {
            guard isLive != oldValue else { return }
            beacons.stop()
            gps.stop()
            startIfLive()
        }
    }

    /// The last position found, from the current source.
    var position: C3NavPosition? {
        switch source {
        case .beacons: beacons.position
        case .gps: gps.position
        }
    }

    init(model: C3NavMapModel, simulated: Bool) {
        beacons = Self.makeBeacons(client: model.client, simulated: simulated)
        gps = Self.makeGPS(model: model)
    }

    /// Starts over, e.g. for another instance or after switching the simulation.
    func reset(model: C3NavMapModel, simulated: Bool) {
        beacons.stop()
        gps.stop()
        beacons = Self.makeBeacons(client: model.client, simulated: simulated)
        gps = Self.makeGPS(model: model)
        gps.usesWiFi = usesWiFi
        startIfLive()
    }

    private func startIfLive() {
        guard isLive else { return }
        switch source {
        case .beacons: beacons.start()
        case .gps: gps.start()
        }
    }

    /// Finds the position once; sets ``failure`` if there is none.
    func requestPosition() async -> C3NavPosition? {
        isLocating = true
        defer { isLocating = false }
        do {
            switch source {
            case .gps:
                return try await gps.requestPosition()
            case .beacons:
                guard let position = try await beacons.requestPosition() else {
                    failure = String(localized: "c3nav couldn't tell where you are from the beacons around you.")
                    return nil
                }
                return position
            }
        } catch is CancellationError {
            return nil
        } catch {
            failure = error.localizedDescription
            return nil
        }
    }

    // The purpose keys are in the Info.plist's NSLocationTemporaryUsageDescriptionDictionary.

    private static func makeBeacons(client: C3NavClient, simulated: Bool) -> C3NavBeaconPositioning {
        guard !simulated else { return .simulated(client: client) }
        let positioning = C3NavBeaconPositioning(client: client)
        positioning.fullAccuracyPurposeKey = "Positioning"
        return positioning
    }

    private static func makeGPS(model: C3NavMapModel) -> C3NavGPSPositioning {
        let positioning = C3NavGPSPositioning(model: model)
        positioning.fullAccuracyPurposeKey = "Positioning"
        return positioning
    }
}

/// The live position, or why there's none; tap to show it on the map.
struct LivePositionChip: View {
    let positioning: ExplorerPositioning
    let show: () -> Void

    var body: some View {
        Button(action: show) {
            label
        }
        .buttonStyle(.plain)
        .disabled(positioning.position == nil)
        #if os(visionOS)
        .background(.regularMaterial, in: .capsule)
        #else
        .glassEffect(.regular.interactive(), in: .capsule)
        #endif
        .padding(.horizontal)
    }

    private var label: some View {
        Label(text, systemImage: positioning.position != nil ? "location.fill" : "location")
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
    }

    private var text: String {
        if let position = positioning.position {
            let whereabouts = position.subtitle.isEmpty ? position.title : position.subtitle
            guard let precision = position.precision else { return whereabouts }
            return "\(whereabouts) · ±\(precision.formatted(.number.precision(.fractionLength(0)))) m"
        }
        return switch positioning.source {
        case .beacons: beaconsStatus
        case .gps: gpsStatus
        }
    }

    private var beaconsStatus: String {
        switch positioning.beacons.state {
        case .waitingForAuthorization:
            String(localized: "Waiting for location access")
        case .denied:
            String(localized: "Location access is off")
        case .reducedAccuracy:
            String(localized: "Precise location is off")
        case .unavailable:
            String(localized: "This device can't search for beacons")
        case .stopped, .locating, .running:
            positioning.beacons.lastError == nil
                ? String(localized: "Searching for beacons…")
                : String(localized: "Position unavailable")
        }
    }

    private var gpsStatus: String {
        switch positioning.gps.state {
        case .waitingForAuthorization:
            String(localized: "Waiting for location access")
        case .denied:
            String(localized: "Location access is off")
        case .reducedAccuracy:
            String(localized: "Precise location is off")
        case .unavailable:
            String(localized: "No GPS on this map")
        case .stopped, .locating, .running:
            switch positioning.gps.failure {
            case nil: String(localized: "Searching for GPS…")
            case .outsideMap: String(localized: "Outside this map")
            default: String(localized: "Position unavailable")
            }
        }
    }
}
