import C3NavKit
import SwiftUI

/// "Where Am I?" and the live position, with real beacons or, with the "Simulate
/// Positioning" debug switch, made-up ones; see ``PositioningSimulation``.
@Observable
final class ExplorerPositioning {
    private(set) var positioning: C3NavBeaconPositioning
    private(set) var isLocating = false
    /// Why the last "Where Am I?" found nothing, for an alert.
    var failure: String?

    /// Whether the position is updated continuously, shown in ``LivePositionChip``.
    var isLive = false {
        didSet {
            guard isLive != oldValue else { return }
            isLive ? positioning.start() : positioning.stop()
        }
    }

    init(client: C3NavClient, simulated: Bool) {
        positioning = Self.makePositioning(client: client, simulated: simulated)
    }

    /// Starts over, e.g. for another instance or after switching the simulation.
    func reset(client: C3NavClient, simulated: Bool) {
        positioning.stop()
        positioning = Self.makePositioning(client: client, simulated: simulated)
        if isLive {
            positioning.start()
        }
    }

    /// Finds the position once; sets ``failure`` if there is none.
    func requestPosition() async -> C3NavPosition? {
        isLocating = true
        defer { isLocating = false }
        do {
            guard let position = try await positioning.requestPosition() else {
                failure = String(localized: "c3nav couldn't tell where you are from the beacons around you.")
                return nil
            }
            return position
        } catch is CancellationError {
            return nil
        } catch {
            failure = error.localizedDescription
            return nil
        }
    }

    private static func makePositioning(client: C3NavClient, simulated: Bool) -> C3NavBeaconPositioning {
        guard !simulated else { return .simulated(client: client) }
        let positioning = C3NavBeaconPositioning(client: client)
        // In the Info.plist's NSLocationTemporaryUsageDescriptionDictionary.
        positioning.fullAccuracyPurposeKey = "Positioning"
        return positioning
    }
}

/// The live position, or why there's none; tap to show it on the map.
struct LivePositionChip: View {
    let positioning: C3NavBeaconPositioning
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
        switch positioning.state {
        case .waitingForAuthorization:
            return String(localized: "Waiting for location access")
        case .denied:
            return String(localized: "Location access is off")
        case .reducedAccuracy:
            return String(localized: "Precise location is off")
        case .unavailable:
            return String(localized: "This device can't search for beacons")
        case .stopped, .locating, .running:
            guard let position = positioning.position else {
                return positioning.lastError == nil
                    ? String(localized: "Searching for beacons…")
                    : String(localized: "Position unavailable")
            }
            let whereabouts = position.subtitle.isEmpty ? position.title : position.subtitle
            guard let precision = position.precision else { return whereabouts }
            return "\(whereabouts) · ±\(precision.formatted(.number.precision(.fractionLength(0)))) m"
        }
    }
}
