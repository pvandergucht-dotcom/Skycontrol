import Foundation
import SkyCore

// Value types that describe WHAT the aviation map shows (`MapContent`), HOW it shows it
// (`MapPresentation`), one-shot camera moves (`MapCameraCommand`) and what the pilot
// tapped (`MapSelection`). `AviationMapView` diffs these against what MapKit already
// displays, so callers simply rebuild them on every SwiftUI update.

/// A traffic target to draw (from ADS-B / FLARM via the future TrafficController).
nonisolated struct MapTrafficTarget: Identifiable, Hashable, Sendable {
    /// Stable identifier (ICAO 24-bit address or FLARM id).
    var id: String
    var coordinate: Coordinate
    /// Track over ground, degrees true.
    var track: Double?
    /// Altitude relative to ownship, ft (positive = above).
    var relativeAltitudeFt: Double?
    var callsign: String?
    /// Threat traffic (drawn red, label emphasised).
    var isAlert: Bool

    init(id: String, coordinate: Coordinate, track: Double? = nil, relativeAltitudeFt: Double? = nil,
         callsign: String? = nil, isAlert: Bool = false) {
        self.id = id
        self.coordinate = coordinate
        self.track = track
        self.relativeAltitudeFt = relativeAltitudeFt
        self.callsign = callsign
        self.isAlert = isAlert
    }

    /// "+03" / "-12" (hundreds of feet, ADS-B convention).
    var relativeAltitudeLabel: String? {
        guard let rel = relativeAltitudeFt else { return nil }
        let hundreds = Int((rel / 100).rounded())
        return String(format: "%@%02d", hundreds >= 0 ? "+" : "-", abs(hundreds))
    }
}

/// Flight category of a METAR dot.
nonisolated enum MapFlightCategory: String, Hashable, Sendable, CaseIterable {
    case vfr = "VFR", mvfr = "MVFR", ifr = "IFR", lifr = "LIFR", unknown = "UNKNOWN"
}

/// A METAR station dot coloured by flight category.
nonisolated struct MapWeatherDot: Identifiable, Hashable, Sendable {
    /// Station ICAO code.
    var id: String
    var coordinate: Coordinate
    var category: MapFlightCategory

    init(id: String, coordinate: Coordinate, category: MapFlightCategory) {
        self.id = id
        self.coordinate = coordinate
        self.category = category
    }
}

/// A distance/bearing measurement line.
nonisolated struct MapMeasureLine: Hashable, Sendable {
    var from: Coordinate
    var to: Coordinate

    init(from: Coordinate, to: Coordinate) {
        self.from = from
        self.to = to
    }

    var distanceNM: Double { Geodesy.distanceNM(from, to) }
    var bearingTrue: Double { Geodesy.initialBearing(from, to) }
}

/// Everything the map draws. Arrays passed unchanged between updates compare in O(1)
/// (Swift arrays short-circuit equality on shared storage), so rebuilding this value on
/// every SwiftUI update is cheap as long as controllers keep their arrays.
///
/// The data layer should pre-filter large layers (obstacles, airports) to the visible
/// region reported by `onVisibleRegionChange`.
nonisolated struct MapContent: Equatable, Sendable {
    var airspaces: [Airspace] = []
    var airports: [Airport] = []
    var navaids: [Navaid] = []
    var reportingPoints: [ReportingPoint] = []
    var obstacles: [Obstacle] = []
    var userWaypoints: [UserWaypoint] = []
    /// The active/planned route (magenta line with draggable numbered waypoints).
    var route: Route?
    /// Alternate aerodromes, drawn as dashed lines from the destination
    /// (usually `route.alternates`).
    var alternates: [RouteWaypoint] = []
    /// Index of the leg being flown (highlighted); nil when not navigating.
    var activeLegIndex: Int?
    /// Recorded track (breadcrumbs), oldest first.
    var breadcrumbs: [Coordinate] = []
    /// Own aircraft.
    var ownship: PositionFix?
    var traffic: [MapTrafficTarget] = []
    /// Temporary areas from NOTAMs (drawn orange).
    var notamAreas: [Airspace] = []
    /// Glide-range polygon (closed ring).
    var glideRange: [Coordinate]?
    /// Centre of the range rings (usually ownship); nil hides them.
    var rangeRingCenter: Coordinate?
    /// Radii of the range rings, NM.
    var rangeRingRadiiNM: [Double] = []
    /// End point of the track-vector line from ownship.
    var trackVectorEnd: Coordinate?
    /// Extended runway centre-lines, each a polyline.
    var runwayCenterlines: [[Coordinate]] = []
    var measureLine: MapMeasureLine?
    /// Airspaces drawn emphasised (e.g. rows selected in "What's here?").
    var highlightedAirspaceIDs: Set<String> = []
    /// METAR flight-category dots.
    var weatherDots: [MapWeatherDot] = []

    init() {}
}

/// How the map is presented.
nonisolated struct MapPresentation: Equatable, Sendable {
    /// Base layer, overlay toggles, airspace filter, orientation (from `AppSettings.map`).
    var map: MapSettings = MapSettings()
    /// Resolved night mode (not the auto/on/off preference).
    var isNight = false
    /// Keep ownship centred (track-up: offset towards the bottom).
    var followOwnship = false
    /// Route waypoints can be dragged and legs rubber-banded (Plan mode).
    var isRouteEditable = true
    /// Belgian military CTRs considered active (affects styling only).
    var militaryCTRsActive = true
    /// Rain-radar tile URL template with {z}/{x}/{y}; nil hides the radar.
    var radarTileTemplate: String?
    /// Identifies the radar frame (timestamp); a change reloads the tiles.
    var radarFrameID: String?
    /// Deepest zoom the radar server provides (deeper zooms are up-scaled).
    var radarMaximumZoom = 7
    /// openAIP tile URL template (including the API key) for the openAIP layer.
    var openAIPTileTemplate: String?

    init(map: MapSettings = MapSettings(), isNight: Bool = false, followOwnship: Bool = false,
         isRouteEditable: Bool = true, militaryCTRsActive: Bool = true, radarTileTemplate: String? = nil,
         radarFrameID: String? = nil, openAIPTileTemplate: String? = nil) {
        self.map = map
        self.isNight = isNight
        self.followOwnship = followOwnship
        self.isRouteEditable = isRouteEditable
        self.militaryCTRsActive = militaryCTRsActive
        self.radarTileTemplate = radarTileTemplate
        self.radarFrameID = radarFrameID
        self.openAIPTileTemplate = openAIPTileTemplate
    }

    var orientation: MapOrientation { map.orientation }
}

/// A one-shot camera instruction. Each command carries a fresh token; the map executes a
/// token once, so a command can stay in state without re-triggering.
nonisolated struct MapCameraCommand: Equatable, Sendable {
    nonisolated enum Action: Equatable, Sendable {
        /// Centre on a coordinate, optionally showing `radiusNM` around it.
        case center(Coordinate, radiusNM: Double?)
        /// Fit a region.
        case region(BoundingBox)
        /// Fit the current route (and its alternates).
        case route
        /// Centre on ownship.
        case ownship
        case zoomIn
        case zoomOut
        /// Rotate back to north up.
        case resetNorth
    }

    var token: UUID
    var action: Action

    init(_ action: Action, token: UUID = UUID()) {
        self.action = action
        self.token = token
    }

    static func center(_ coordinate: Coordinate, radiusNM: Double? = nil) -> MapCameraCommand {
        MapCameraCommand(.center(coordinate, radiusNM: radiusNM))
    }
    static func region(_ box: BoundingBox) -> MapCameraCommand { MapCameraCommand(.region(box)) }
    static var route: MapCameraCommand { MapCameraCommand(.route) }
    static var ownship: MapCameraCommand { MapCameraCommand(.ownship) }
    static var zoomIn: MapCameraCommand { MapCameraCommand(.zoomIn) }
    static var zoomOut: MapCameraCommand { MapCameraCommand(.zoomOut) }
    static var resetNorth: MapCameraCommand { MapCameraCommand(.resetNorth) }
}

/// What the pilot selected on the map.
nonisolated enum MapSelection: Hashable, Sendable {
    case airport(id: String)
    case navaid(id: String)
    case reportingPoint(id: String)
    case obstacle(id: String)
    case userWaypoint(id: UUID)
    case routeWaypoint(id: UUID)
    case traffic(id: String)
    case weatherStation(id: String)
    /// Every airspace over the tapped point ("What's here?"), bottom-up ids.
    case airspaceStack(ids: [String], coordinate: Coordinate)
}

// MARK: - Visibility rules

extension MapSettings {
    /// Whether an airspace passes the layer toggle, type filter, altitude ceiling and
    /// class-G rule.
    nonisolated func shows(_ airspace: Airspace) -> Bool {
        if airspace.type == .notam { return showNOTAMAreas }
        guard showAirspaces, !hiddenAirspaceTypes.contains(airspace.type) else { return false }
        let lower = airspace.lower.altitudeFt()
        guard lower <= airspaceCeilingFt else { return false }
        return true
    }

    /// Whether an aerodrome passes the layer toggles.
    nonisolated func shows(_ airport: Airport) -> Bool {
        guard showAirports else { return false }
        switch airport.type {
        case .ulm, .glider: return showULMAndGliderSites
        case .heliport: return showHeliports
        case .international, .regional, .airfield, .military, .privateStrip, .water, .closed: return true
        }
    }
}
