import Foundation

/// A WGS-84 position in decimal degrees. North and east are positive.
///
/// SkyCore deliberately does not depend on CoreLocation so the whole engine
/// builds on Linux; the app converts to and from `CLLocationCoordinate2D`.
public struct Coordinate: Codable, Hashable, Sendable, CustomStringConvertible {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Convenience initialiser: `Coordinate(50.9014, 4.4844)`.
    public init(_ latitude: Double, _ longitude: Double) {
        self.init(latitude: latitude, longitude: longitude)
    }

    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180
    }

    /// Longitude normalised to [-180, 180).
    public var normalized: Coordinate {
        var lon = longitude.truncatingRemainder(dividingBy: 360)
        if lon >= 180 { lon -= 360 }
        if lon < -180 { lon += 360 }
        return Coordinate(latitude: max(-90, min(90, latitude)), longitude: lon)
    }

    public var description: String {
        String(format: "%.5f,%.5f", latitude, longitude)
    }
}

/// An axis-aligned latitude/longitude box. Does not handle the antimeridian
/// (irrelevant for a European VFR EFB).
public struct BoundingBox: Codable, Hashable, Sendable {
    public var minLatitude: Double
    public var minLongitude: Double
    public var maxLatitude: Double
    public var maxLongitude: Double

    public init(minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double) {
        self.minLatitude = minLatitude
        self.minLongitude = minLongitude
        self.maxLatitude = maxLatitude
        self.maxLongitude = maxLongitude
    }

    /// The smallest box containing every coordinate. Returns nil for an empty sequence.
    public init?<S: Sequence>(containing coordinates: S) where S.Element == Coordinate {
        var it = coordinates.makeIterator()
        guard let first = it.next() else { return nil }
        var box = BoundingBox(minLatitude: first.latitude, minLongitude: first.longitude,
                              maxLatitude: first.latitude, maxLongitude: first.longitude)
        while let c = it.next() { box.extend(with: c) }
        self = box
    }

    /// A box of `radiusNM` around `center`.
    public init(center: Coordinate, radiusNM: Double) {
        let dLat = radiusNM / 60.0
        let cosLat = max(0.01, cos(center.latitude * .pi / 180))
        let dLon = radiusNM / (60.0 * cosLat)
        self.init(minLatitude: center.latitude - dLat, minLongitude: center.longitude - dLon,
                  maxLatitude: center.latitude + dLat, maxLongitude: center.longitude + dLon)
    }

    public mutating func extend(with c: Coordinate) {
        minLatitude = min(minLatitude, c.latitude)
        maxLatitude = max(maxLatitude, c.latitude)
        minLongitude = min(minLongitude, c.longitude)
        maxLongitude = max(maxLongitude, c.longitude)
    }

    public func extended(with c: Coordinate) -> BoundingBox {
        var b = self; b.extend(with: c); return b
    }

    public func union(_ other: BoundingBox) -> BoundingBox {
        BoundingBox(minLatitude: min(minLatitude, other.minLatitude),
                    minLongitude: min(minLongitude, other.minLongitude),
                    maxLatitude: max(maxLatitude, other.maxLatitude),
                    maxLongitude: max(maxLongitude, other.maxLongitude))
    }

    /// Grows the box by `nm` nautical miles on every side.
    public func expanded(byNM nm: Double) -> BoundingBox {
        let dLat = nm / 60.0
        let midLat = (minLatitude + maxLatitude) / 2
        let dLon = nm / (60.0 * max(0.01, cos(midLat * .pi / 180)))
        return BoundingBox(minLatitude: minLatitude - dLat, minLongitude: minLongitude - dLon,
                           maxLatitude: maxLatitude + dLat, maxLongitude: maxLongitude + dLon)
    }

    public func contains(_ c: Coordinate) -> Bool {
        c.latitude >= minLatitude && c.latitude <= maxLatitude &&
            c.longitude >= minLongitude && c.longitude <= maxLongitude
    }

    public func intersects(_ other: BoundingBox) -> Bool {
        !(other.minLatitude > maxLatitude || other.maxLatitude < minLatitude ||
            other.minLongitude > maxLongitude || other.maxLongitude < minLongitude)
    }

    public var center: Coordinate {
        Coordinate(latitude: (minLatitude + maxLatitude) / 2, longitude: (minLongitude + maxLongitude) / 2)
    }

    /// Belgium and Luxembourg with a margin — the default region of the app.
    public static let belgium = BoundingBox(minLatitude: 49.3, minLongitude: 2.3, maxLatitude: 51.6, maxLongitude: 6.6)
}
