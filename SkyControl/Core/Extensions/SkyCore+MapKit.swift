import CoreLocation
import Foundation
import MapKit
import SkyCore

// Bridges between the platform-independent SkyCore value types and Core Location /
// MapKit. Everything here is a pure conversion and therefore `nonisolated`, so it can
// be used from background tasks (tile loading, track import, tests) as well as the UI.

// MARK: - Coordinate ⇄ CLLocationCoordinate2D

extension Coordinate {
    /// Creates a SkyCore coordinate from a Core Location coordinate.
    nonisolated init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    /// The Core Location equivalent, for MapKit and Core Location APIs.
    nonisolated var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// The MapKit map point (Web-Mercator plane) of this coordinate.
    nonisolated var mapPoint: MKMapPoint { MKMapPoint(clCoordinate) }

    /// A `CLLocation` at this coordinate (no altitude, accuracy or speed).
    nonisolated var clLocation: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}

extension CLLocationCoordinate2D {
    /// Creates a Core Location coordinate from a SkyCore coordinate.
    nonisolated init(_ coordinate: Coordinate) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    /// The SkyCore equivalent.
    nonisolated var skyCoordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
}

// MARK: - BoundingBox ⇄ MKCoordinateRegion / MKMapRect

extension BoundingBox {
    /// The box covered by a MapKit region (centre ± half span).
    nonisolated init(_ region: MKCoordinateRegion) {
        let halfLat = region.span.latitudeDelta / 2
        let halfLon = region.span.longitudeDelta / 2
        self.init(minLatitude: max(-90, region.center.latitude - halfLat),
                  minLongitude: region.center.longitude - halfLon,
                  maxLatitude: min(90, region.center.latitude + halfLat),
                  maxLongitude: region.center.longitude + halfLon)
    }

    /// The box covered by a MapKit map rect. MapKit's y axis grows southwards, so the
    /// rect's origin is the north-west corner.
    nonisolated init(_ mapRect: MKMapRect) {
        let northWest = MKMapPoint(x: mapRect.minX, y: mapRect.minY).coordinate
        let southEast = MKMapPoint(x: mapRect.maxX, y: mapRect.maxY).coordinate
        self.init(minLatitude: min(northWest.latitude, southEast.latitude),
                  minLongitude: min(northWest.longitude, southEast.longitude),
                  maxLatitude: max(northWest.latitude, southEast.latitude),
                  maxLongitude: max(northWest.longitude, southEast.longitude))
    }

    /// A MapKit region with the same centre and span.
    nonisolated var coordinateRegion: MKCoordinateRegion {
        MKCoordinateRegion(center: center.clCoordinate,
                           span: MKCoordinateSpan(latitudeDelta: max(0.0001, maxLatitude - minLatitude),
                                                  longitudeDelta: max(0.0001, maxLongitude - minLongitude)))
    }

    /// The MapKit map rect spanning the box.
    nonisolated var mapRect: MKMapRect {
        let a = MKMapPoint(CLLocationCoordinate2D(latitude: maxLatitude, longitude: minLongitude))
        let b = MKMapPoint(CLLocationCoordinate2D(latitude: minLatitude, longitude: maxLongitude))
        return MKMapRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
}

// MARK: - MKMapRect helpers

extension MKMapRect {
    /// The smallest map rect containing every coordinate, or `MKMapRect.null` for none.
    nonisolated init(coordinates: some Sequence<Coordinate>) {
        var rect = MKMapRect.null
        for coordinate in coordinates {
            let point = coordinate.mapPoint
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
        }
        self = rect
    }

    /// Whether the rect contains the coordinate.
    nonisolated func contains(_ coordinate: Coordinate) -> Bool {
        contains(coordinate.mapPoint)
    }

    /// Whether the rect contains at least one of the coordinates.
    nonisolated func containsAny(of coordinates: some Sequence<Coordinate>) -> Bool {
        coordinates.contains { contains($0.mapPoint) }
    }

    /// The rect grown by `fraction` of its size on every side (negative shrinks it).
    nonisolated func padded(byFraction fraction: Double) -> MKMapRect {
        guard !isNull else { return self }
        return insetBy(dx: -width * fraction, dy: -height * fraction)
    }
}

// MARK: - PositionFix ⇄ CLLocation

extension PositionFix {
    /// Converts a Core Location fix to a SkyCore `PositionFix`.
    ///
    /// * altitude: metres MSL → feet (nil when `verticalAccuracy` is negative = invalid)
    /// * speed: m/s → knots (nil when negative = invalid)
    /// * course: degrees true (nil when negative = invalid)
    /// * vertical speed: always nil — Core Location does not provide it; `LocationService`
    ///   derives it from successive altitudes.
    /// * accuracies: metres, nil when negative.
    nonisolated init(location: CLLocation, source: PositionFix.Source = .internalGPS) {
        let altitudeValid = location.verticalAccuracy >= 0
        self.init(timestamp: location.timestamp,
                  coordinate: Coordinate(location.coordinate),
                  altitudeFt: altitudeValid ? UnitConversion.metersToFeet(location.altitude) : nil,
                  pressureAltitudeFt: nil,
                  groundSpeedKt: location.speed >= 0 ? UnitConversion.mpsToKt(location.speed) : nil,
                  trackTrue: location.course >= 0 ? Geodesy.normalize(location.course) : nil,
                  verticalSpeedFpm: nil,
                  horizontalAccuracyM: location.horizontalAccuracy >= 0 ? location.horizontalAccuracy : nil,
                  verticalAccuracyM: altitudeValid ? location.verticalAccuracy : nil,
                  source: source)
    }

    /// A `CLLocation` carrying the same position, altitude, speed and course
    /// (invalid values are encoded as -1 as Core Location expects).
    nonisolated var clLocation: CLLocation {
        CLLocation(coordinate: coordinate.clCoordinate,
                   altitude: UnitConversion.feetToMeters(altitudeFt ?? 0),
                   horizontalAccuracy: horizontalAccuracyM ?? 0,
                   verticalAccuracy: altitudeFt == nil ? -1 : (verticalAccuracyM ?? 0),
                   course: trackTrue ?? -1,
                   speed: groundSpeedKt.map(UnitConversion.ktToMps) ?? -1,
                   timestamp: timestamp)
    }

    /// Whether the horizontal position is usable for navigation.
    nonisolated var hasValidPosition: Bool {
        coordinate.isValid && (horizontalAccuracyM.map { $0 >= 0 } ?? true)
    }

    /// Age of the fix relative to `now`, in seconds.
    nonisolated func age(at now: Date = Date()) -> TimeInterval { now.timeIntervalSince(timestamp) }
}
