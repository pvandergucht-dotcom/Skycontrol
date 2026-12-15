import Foundation
import Observation
import SkyCore

/// Top-level navigation state: Plan/Fly mode, the detail panel shown beside (iPad) or
/// below (iPhone) the map, modal sheets, the Library navigation stack and map camera
/// commands. Owned by `AppModel` (`model.router`).
@Observable
final class AppRouter {
    /// The two top-level modes, as in SkyDemon: plan on the ground, fly in the air.
    nonisolated enum Mode: String, CaseIterable, Identifiable, Hashable, Sendable {
        case plan
        case fly

        var id: String { rawValue }

        var title: String {
            switch self {
            case .plan: String(localized: "Plan")
            case .fly: String(localized: "Fly")
            }
        }

        var systemImage: String {
            switch self {
            case .plan: "map"
            case .fly: "airplane"
            }
        }
    }

    /// Contextual detail about something on the map. iPad: `.inspector`; iPhone: bottom sheet.
    nonisolated enum Panel: Hashable, Identifiable, Sendable {
        case airport(id: String)
        case navaid(id: String)
        case reportingPoint(id: String)
        case obstacle(id: String)
        case userWaypoint(id: UUID)
        case routeWaypoint(id: UUID)
        case traffic(id: String)
        case weatherStation(id: String)
        /// "What's here?" — airspace ids bottom-up at the tapped point.
        case airspaceStack(ids: [String], coordinate: Coordinate)
        /// Long-pressed point (direct-to, add waypoint, measure, what's here).
        case mapPoint(Coordinate)
        /// The route being planned (legs, totals) or flown (next waypoint, ETAs).
        case route
        /// Nearest aerodromes (emergency / diversion).
        case nearest

        var id: String {
            switch self {
            case .airport(let id): "airport:\(id)"
            case .navaid(let id): "navaid:\(id)"
            case .reportingPoint(let id): "vrp:\(id)"
            case .obstacle(let id): "obstacle:\(id)"
            case .userWaypoint(let id): "uwpt:\(id.uuidString)"
            case .routeWaypoint(let id): "rwpt:\(id.uuidString)"
            case .traffic(let id): "traffic:\(id)"
            case .weatherStation(let id): "wx:\(id)"
            case .airspaceStack(let ids, let coordinate):
                "stack:\(coordinate.latitude),\(coordinate.longitude):\(ids.joined(separator: ","))"
            case .mapPoint(let coordinate): "point:\(coordinate.latitude),\(coordinate.longitude)"
            case .route: "route"
            case .nearest: "nearest"
            }
        }

        /// Short title for the panel's navigation bar.
        var title: String {
            switch self {
            case .airport: String(localized: "Aerodrome")
            case .navaid: String(localized: "Navaid")
            case .reportingPoint: String(localized: "Reporting point")
            case .obstacle: String(localized: "Obstacle")
            case .userWaypoint: String(localized: "User waypoint")
            case .routeWaypoint: String(localized: "Route waypoint")
            case .traffic: String(localized: "Traffic")
            case .weatherStation: String(localized: "Weather")
            case .airspaceStack: String(localized: "Airspace")
            case .mapPoint: String(localized: "Map point")
            case .route: String(localized: "Route")
            case .nearest: String(localized: "Nearest")
            }
        }
    }

    /// Full-height modal sheets (the panel uses its own presentation).
    nonisolated enum Sheet: String, Identifiable, Hashable, Sendable {
        case library
        case layers
        case search

        var id: String { rawValue }
    }

    /// Library sections (menu button). Each feature module replaces its placeholder.
    nonisolated enum LibraryDestination: String, CaseIterable, Identifiable, Hashable, Sendable {
        case routes
        case aircraft
        case weather
        case notams
        case airports
        case briefing
        case flightPlan
        case logbook
        case documents
        case checklists
        case tools
        case settings

        var id: String { rawValue }

        var title: String {
            switch self {
            case .routes: String(localized: "Routes")
            case .aircraft: String(localized: "Aircraft")
            case .weather: String(localized: "Weather")
            case .notams: String(localized: "NOTAMs")
            case .airports: String(localized: "Airports")
            case .briefing: String(localized: "Briefing")
            case .flightPlan: String(localized: "Flight plan")
            case .logbook: String(localized: "Logbook")
            case .documents: String(localized: "Documents")
            case .checklists: String(localized: "Checklists")
            case .tools: String(localized: "Tools")
            case .settings: String(localized: "Settings")
            }
        }

        var systemImage: String {
            switch self {
            case .routes: "point.topleft.down.to.point.bottomright.curvepath"
            case .aircraft: "airplane"
            case .weather: "cloud.sun"
            case .notams: "exclamationmark.bubble"
            case .airports: "building.2"
            case .briefing: "doc.text.magnifyingglass"
            case .flightPlan: "paperplane"
            case .logbook: "book.closed"
            case .documents: "doc.richtext"
            case .checklists: "checklist"
            case .tools: "wrench.and.screwdriver"
            case .settings: "gearshape"
            }
        }

        /// One-line description shown in the Library list.
        var subtitle: String {
            switch self {
            case .routes: String(localized: "Saved routes, import and export")
            case .aircraft: String(localized: "Performance, fuel and mass & balance")
            case .weather: String(localized: "METAR, TAF, winds aloft and radar")
            case .notams: String(localized: "NOTAMs and supplements along the route")
            case .airports: String(localized: "Aerodrome database and favourites")
            case .briefing: String(localized: "Route briefing and PLOG")
            case .flightPlan: String(localized: "ICAO flight plan filing")
            case .logbook: String(localized: "Recorded flights and tracks")
            case .documents: String(localized: "VAC charts, PDFs and geo-referenced plates")
            case .checklists: String(localized: "Normal and emergency checklists")
            case .tools: String(localized: "E6B, conversions, sunrise/sunset")
            case .settings: String(localized: "Units, alerts, data sources and devices")
            }
        }
    }

    /// Current mode. Change through `AppModel.setMode(_:)` so services follow.
    var mode: Mode = .plan
    /// Detail panel, `nil` when closed.
    var panel: Panel?
    /// Modal sheet, `nil` when none.
    var sheet: Sheet?
    /// Library navigation stack (inside the `.library` sheet).
    var libraryPath: [LibraryDestination] = []
    /// Latest camera instruction for the map (executed once per token).
    private(set) var cameraCommand: MapCameraCommand?
    /// Keep the map centred on ownship. Cleared when the pilot pans the map.
    var followOwnship = false
    /// Airspaces emphasised on the map ("What's here?" rows).
    var highlightedAirspaceIDs: Set<String> = []
    /// A file or URL handed to the app (`.onOpenURL`), waiting for the import feature.
    var pendingImport: URL?
    /// Last settled visible map region and zoom level (0…20).
    private(set) var visibleRegion: BoundingBox?
    private(set) var visibleZoom: Double = 0
    /// Text in the search sheet.
    var searchText = ""

    init() {}

    /// Opens the panel matching a map selection.
    func select(_ selection: MapSelection) {
        switch selection {
        case .airport(let id): present(.airport(id: id))
        case .navaid(let id): present(.navaid(id: id))
        case .reportingPoint(let id): present(.reportingPoint(id: id))
        case .obstacle(let id): present(.obstacle(id: id))
        case .userWaypoint(let id): present(.userWaypoint(id: id))
        case .routeWaypoint(let id): present(.routeWaypoint(id: id))
        case .traffic(let id): present(.traffic(id: id))
        case .weatherStation(let id): present(.weatherStation(id: id))
        case .airspaceStack(let ids, let coordinate):
            highlightedAirspaceIDs = []
            present(.airspaceStack(ids: ids, coordinate: coordinate))
        }
    }

    /// Shows a panel (replacing any other) and closes modal sheets.
    func present(_ panel: Panel) {
        sheet = nil
        self.panel = panel
    }

    /// Closes the panel and clears airspace highlights.
    func dismissPanel() {
        panel = nil
        highlightedAirspaceIDs = []
    }

    /// Issues a camera instruction. Centring on ownship turns following on.
    func sendCamera(_ command: MapCameraCommand) {
        if command.action == .ownship { followOwnship = true }
        cameraCommand = command
    }

    /// Opens the Library, optionally straight at a section.
    func openLibrary(_ destination: LibraryDestination? = nil) {
        libraryPath = destination.map { [$0] } ?? []
        sheet = .library
    }

    /// Records the settled visible region (called by the map).
    func updateVisibleRegion(_ region: BoundingBox, zoom: Double) {
        if visibleRegion != region { visibleRegion = region }
        if visibleZoom != zoom { visibleZoom = zoom }
    }

    /// Stops following ownship after the pilot moved the map.
    func userMovedMap() {
        if followOwnship { followOwnship = false }
    }
}
