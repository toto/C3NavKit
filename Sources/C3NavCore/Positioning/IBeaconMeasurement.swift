import Foundation
#if canImport(CoreLocation)
import CoreLocation
#endif

/// One iBeacon as measured by the device, sent to c3nav to locate it; see
/// ``C3NavClient/locate(wifi:ibeacons:)``.
public struct IBeaconMeasurement: Hashable, Sendable {
    /// The UUID c3nav's own locator beacons use, the one the c3nav website scans for.
    public static let c3navUUID = UUID(uuidString: "A142621A-2F42-09B3-245B-E1AC6356E9B0")!

    public var uuid: UUID
    public var major: UInt16
    public var minor: UInt16
    /// The estimated distance to the beacon in meters, if known.
    public var distance: Double?
    /// How long ago the beacon was last seen, if it wasn't just now.
    ///
    /// Newer c3nav instances prefer ``movedSince``; this is sent along for older ones.
    public var lastSeenAgo: Duration?
    /// How many meters the device may have moved at most since the beacon was measured, if
    /// known. Lets c3nav trust older measurements less.
    public var movedSince: Double?

    public init(
        uuid: UUID,
        major: UInt16,
        minor: UInt16,
        distance: Double? = nil,
        lastSeenAgo: Duration? = nil,
        movedSince: Double? = nil
    ) {
        self.uuid = uuid
        self.major = major
        self.minor = minor
        // c3nav ignores negative distances, like CoreLocation's -1 for "unknown".
        self.distance = distance.flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
        self.lastSeenAgo = lastSeenAgo
        self.movedSince = movedSince
    }

    /// Identifies a beacon: its UUID, major and minor value.
    public struct Identity: Hashable, Sendable {
        public var uuid: UUID
        public var major: UInt16
        public var minor: UInt16

        public init(uuid: UUID, major: UInt16, minor: UInt16) {
            self.uuid = uuid
            self.major = major
            self.minor = minor
        }
    }

    public var identity: Identity {
        Identity(uuid: uuid, major: major, minor: minor)
    }
}

#if canImport(CoreLocation) && !os(visionOS) && !os(watchOS) && !os(tvOS)
extension IBeaconMeasurement {
    /// A beacon as CoreLocation ranged it. Its `accuracy` becomes the distance; c3nav
    /// gets no distance for beacons whose proximity is unknown.
    public init(_ beacon: CLBeacon, lastSeenAgo: Duration? = nil, movedSince: Double? = nil) {
        self.init(
            uuid: beacon.uuid,
            major: beacon.major.uint16Value,
            minor: beacon.minor.uint16Value,
            distance: beacon.proximity == .unknown ? nil : beacon.accuracy,
            lastSeenAgo: lastSeenAgo,
            movedSince: movedSince
        )
    }
}
#endif

extension IBeaconMeasurement: Encodable {
    // Keys are camelCase here; the client's encoder converts them to snake_case.
    private enum CodingKeys: String, CodingKey {
        case uuid, major, minor, distance, lastSeenAgo, movedSince
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // c3nav writes UUIDs in lowercase.
        try container.encode(uuid.uuidString.lowercased(), forKey: .uuid)
        try container.encode(major, forKey: .major)
        try container.encode(minor, forKey: .minor)
        try container.encodeIfPresent(distance, forKey: .distance)
        if let lastSeenAgo {
            // Milliseconds, as a non-negative integer.
            let milliseconds = Int((lastSeenAgo.timeInterval * 1000).rounded())
            try container.encode(max(0, milliseconds), forKey: .lastSeenAgo)
        }
        try container.encodeIfPresent(movedSince, forKey: .movedSince)
    }
}

/// Collects beacon sightings over time and turns them into the measurements to send to
/// c3nav: the latest sighting of each beacon seen recently, with how long ago that was and
/// how far the device may have moved since.
///
/// CoreLocation reports beacons about once a second, and a beacon can be missing from
/// one report and back in the next. Keeping sightings for a while (``maximumAge``) gives
/// c3nav a steadier picture.
public struct IBeaconSightings: Sendable {
    /// How long a sighting counts.
    public var maximumAge: Duration
    /// How fast the device may be moving, in meters per second, to tell how far it may have
    /// moved since a sighting (``IBeaconMeasurement/movedSince``).
    public var maximumSpeed: Double
    private var latest: [IBeaconMeasurement.Identity: (measurement: IBeaconMeasurement, seenAt: Date)] = [:]

    /// - Parameter maximumSpeed: 1.5 m/s by default, a brisk walk, as c3nav suggests.
    public init(maximumAge: Duration = .seconds(10), maximumSpeed: Double = 1.5) {
        self.maximumAge = maximumAge
        self.maximumSpeed = maximumSpeed
    }

    /// Records beacons seen at a moment, e.g. one CoreLocation ranging report.
    public mutating func record(_ measurements: some Sequence<IBeaconMeasurement>, at date: Date = .now) {
        for measurement in measurements {
            latest[measurement.identity] = (measurement, date)
        }
        prune(at: date)
    }

    /// The beacons seen within ``maximumAge`` before `date`, closest first, each with how
    /// long ago it was last seen and how far the device may have moved since.
    public func measurements(at date: Date = .now) -> [IBeaconMeasurement] {
        let maximumAge = maximumAge.timeInterval
        return latest.values
            .compactMap { entry -> IBeaconMeasurement? in
                let age = max(0, date.timeIntervalSince(entry.seenAt))
                guard age <= maximumAge else { return nil }
                var measurement = entry.measurement
                measurement.lastSeenAgo = .milliseconds(Int((age * 1000).rounded()))
                // To the centimeter.
                measurement.movedSince = (age * maximumSpeed * 100).rounded() / 100
                return measurement
            }
            .sorted { lhs, rhs in
                switch (lhs.distance, rhs.distance) {
                case let (l?, r?) where l != r: l < r
                case (_?, nil): true
                case (nil, _?): false
                default: (lhs.major, lhs.minor, lhs.uuid.uuidString) < (rhs.major, rhs.minor, rhs.uuid.uuidString)
                }
            }
    }

    /// Whether no beacon was seen within ``maximumAge`` before `date`.
    public func isEmpty(at date: Date = .now) -> Bool {
        measurements(at: date).isEmpty
    }

    /// Forgets all sightings.
    public mutating func removeAll() {
        latest.removeAll()
    }

    private mutating func prune(at date: Date) {
        let maximumAge = maximumAge.timeInterval
        latest = latest.filter { date.timeIntervalSince($0.value.seenAt) <= maximumAge }
    }
}

extension Duration {
    var timeInterval: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
