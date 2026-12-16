import Foundation
import SkyCore

/// An aerodrome with its distance and bearing from a reference point.
nonisolated struct NearestAirport: Identifiable, Hashable, Sendable {
    var airport: Airport
    var distanceNM: Double
    var bearingTrue: Double

    var id: String { airport.id }
}

/// A search hit for the search sheet.
nonisolated struct SearchResult: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var subtitle: String
    var systemImage: String
    var coordinate: Coordinate
    var selection: MapSelection
}
