import Foundation
#if canImport(CoreLocation)
import CoreLocation
#endif

/// Converts WGS84 coordinates, e.g. from GPS, to map coordinates, from
/// `/api/v2/map/projection/`.
///
/// c3nav describes the conversion as a [PROJ](https://proj.org) pipeline: a map projection,
/// then the instance's offset and rotation. This supports what instances use, transverse
/// Mercator (`utm`, `tmerc`) on the GRS80 or WGS84 ellipsoid followed by `affine` steps, and
/// refuses anything else rather than putting people in the wrong place.
///
/// GRS80 (ETRS89) and WGS84 coordinates are taken as the same. In Europe they are less than
/// a meter apart, far less than GPS is off.
public struct MapProjection: Hashable, Sendable {
    private var mercator: TransverseMercator
    private var affineSteps: [Affine]

    /// Reads a PROJ string, either a pipeline or a single projection. `nil` if it uses
    /// anything unsupported.
    public init?(pipeline: String) {
        var steps: [[String: String]] = [[:]]
        for token in pipeline.split(whereSeparator: \.isWhitespace) {
            guard token.hasPrefix("+") else { return nil }
            let parts = token.dropFirst().split(separator: "=", maxSplits: 1).map(String.init)
            guard let key = parts.first else { return nil }
            if key == "step" {
                steps.append([:])
            } else {
                steps[steps.count - 1][key] = parts.count > 1 ? parts[1] : ""
            }
        }
        if steps[0]["proj"] == "pipeline" {
            // Only parameters without an effect here may apply to the whole pipeline.
            guard Set(steps[0].keys).isSubset(of: ["proj", "no_defs", "type"]) else { return nil }
            steps.removeFirst()
        } else if steps.count > 1 {
            return nil
        }
        guard let first = steps.first, let mercator = TransverseMercator(first) else { return nil }
        self.mercator = mercator
        affineSteps = []
        for step in steps.dropFirst() {
            guard let affine = Affine(step) else { return nil }
            affineSteps.append(affine)
        }
    }

    /// Where a coordinate, in degrees, is on the map. It may be far outside the map's
    /// bounds. `nil` for invalid coordinates and those on the other side of the world.
    public func mapPoint(latitude: Double, longitude: Double) -> MapPoint? {
        guard abs(latitude) < 90, abs(longitude) <= 180,
              var point = mercator.project(latitude: latitude, longitude: longitude)
        else { return nil }
        for step in affineSteps {
            point = step.apply(to: point)
        }
        return point
    }

    #if canImport(CoreLocation)
    /// Where a coordinate is on the map; see ``mapPoint(latitude:longitude:)``.
    public func mapPoint(for coordinate: CLLocationCoordinate2D) -> MapPoint? {
        mapPoint(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
    #endif
}

/// The projection as c3nav sends it: `null` on instances without one. Some also send the
/// parts the pipeline is made of, which aren't needed.
struct ProjectionResponse: Decodable {
    let pipeline: String?

    var projection: MapProjection? {
        pipeline.flatMap(MapProjection.init(pipeline:))
    }
}

// MARK: - Steps

private extension [String: String] {
    /// A numeric parameter: `fallback` if it's missing, `nil` if it isn't a number.
    func number(_ keys: String..., fallback: Double) -> Double? {
        for key in keys {
            if let value = self[key] {
                return Double(value).flatMap { $0.isFinite ? $0 : nil }
            }
        }
        return fallback
    }
}

/// Transverse Mercator with Krüger's series, good to well below a millimeter in and around
/// a UTM zone.
private struct TransverseMercator: Hashable {
    var centralMeridian: Double
    var scale: Double
    var falseEasting: Double
    var falseNorthing: Double
    /// The third flattening.
    var n: Double
    /// The radius of the sphere with the ellipsoid's meridian length.
    var radius: Double

    private static let known: Set = [
        "proj", "zone", "south", "lat_0", "lon_0", "k", "k_0", "x_0", "y_0",
        "ellps", "datum", "units", "no_defs", "type", "towgs84",
    ]

    init?(_ parameters: [String: String]) {
        guard Set(parameters.keys).isSubset(of: Self.known), parameters["units", default: "m"] == "m" else { return nil }
        // Shifts between ellipsoids aren't supported, but many strings have an empty one.
        if let shift = parameters["towgs84"], !shift.split(separator: ",").allSatisfy({ Double($0) == 0 }) { return nil }

        let inverseFlattening: Double
        switch (parameters["ellps"], parameters["datum"]) {
        case ("GRS80", nil): inverseFlattening = 298.257222101
        case ("WGS84", nil), (nil, "WGS84"), ("WGS84", "WGS84"): inverseFlattening = 298.257223563
        default: return nil
        }
        let flattening = 1 / inverseFlattening
        n = flattening / (2 - flattening)
        radius = 6_378_137 / (1 + n) * (1 + n * n / 4 + n * n * n * n / 64)

        switch parameters["proj"] {
        case "utm":
            guard let zone = parameters["zone"].flatMap(Int.init), (1...60).contains(zone) else { return nil }
            centralMeridian = Double(zone * 6 - 183)
            scale = 0.9996
            falseEasting = 500_000
            falseNorthing = parameters["south"] == nil ? 0 : 10_000_000
        case "tmerc":
            guard let longitude = parameters.number("lon_0", fallback: 0),
                  let latitude = parameters.number("lat_0", fallback: 0), abs(latitude) < 90,
                  let scale = parameters.number("k_0", "k", fallback: 1),
                  let x = parameters.number("x_0", fallback: 0),
                  let y = parameters.number("y_0", fallback: 0)
            else { return nil }
            centralMeridian = longitude
            self.scale = scale
            falseEasting = x
            falseNorthing = 0
            // Northings count from the latitude of origin.
            guard let origin = project(latitude: latitude, longitude: longitude) else { return nil }
            falseNorthing = y - origin.y
        default:
            return nil
        }
    }

    func project(latitude: Double, longitude: Double) -> MapPoint? {
        let phi = latitude * .pi / 180
        let lambda = (longitude - centralMeridian).remainder(dividingBy: 360) * .pi / 180
        // The series only holds near the central meridian.
        guard abs(lambda) < .pi / 4 else { return nil }

        let eccentricity = 2 * n.squareRoot() / (1 + n)
        let t = sinh(atanh(sin(phi)) - eccentricity * atanh(eccentricity * sin(phi)))
        let xi = atan2(t, cos(lambda))
        let eta = atanh(sin(lambda) / (1 + t * t).squareRoot())
        let coefficients = [
            n / 2 - 2 / 3 * n * n + 5 / 16 * n * n * n,
            13 / 48 * n * n - 3 / 5 * n * n * n,
            61 / 240 * n * n * n,
        ]
        var east = eta
        var north = xi
        for (index, coefficient) in coefficients.enumerated() {
            let factor = Double(2 * (index + 1))
            east += coefficient * cos(factor * xi) * sinh(factor * eta)
            north += coefficient * sin(factor * xi) * cosh(factor * eta)
        }
        return MapPoint(x: falseEasting + scale * radius * east, y: falseNorthing + scale * radius * north)
    }
}

/// An offset, rotation and scale.
private struct Affine: Hashable {
    var xOffset: Double
    var yOffset: Double
    var s11: Double
    var s12: Double
    var s21: Double
    var s22: Double

    /// Parameters for height and time don't change where a point is on the map.
    private static let ignored: Set = ["proj", "no_defs", "zoff", "toff", "s13", "s23", "s31", "s32", "s33", "tscale"]
    private static let known: Set = ["xoff", "yoff", "s11", "s12", "s21", "s22"]

    init?(_ parameters: [String: String]) {
        guard parameters["proj"] == "affine", Set(parameters.keys).isSubset(of: Self.known.union(Self.ignored)),
              let xOffset = parameters.number("xoff", fallback: 0),
              let yOffset = parameters.number("yoff", fallback: 0),
              let s11 = parameters.number("s11", fallback: 1),
              let s12 = parameters.number("s12", fallback: 0),
              let s21 = parameters.number("s21", fallback: 0),
              let s22 = parameters.number("s22", fallback: 1)
        else { return nil }
        self.xOffset = xOffset
        self.yOffset = yOffset
        self.s11 = s11
        self.s12 = s12
        self.s21 = s21
        self.s22 = s22
    }

    func apply(to point: MapPoint) -> MapPoint {
        MapPoint(x: xOffset + s11 * point.x + s12 * point.y, y: yOffset + s21 * point.x + s22 * point.y)
    }
}
