import Foundation
import Observation
import SkyCore
import SwiftUI

/// The composition root. Created once by `SkyControlApp`, injected with
/// `.environment(model)` and read in views with `@Environment(AppModel.self)`.
///
/// It owns every service and controller, wires them together and holds app-wide state
/// that does not belong to a single feature. Feature controllers added in phase 2 are
/// declared in the marked section below and receive the services they need through
/// their initialisers.
@Observable
final class AppModel {
    // MARK: Core services

    /// Persistent settings. Views usually go through `settings` / `formatter` below.
    let settingsController: SettingsController
    let location: LocationService
    let speech: SpeechService
    let keychain: KeychainService
    let deviceLink: DeviceLinkService
    let liveActivity: LiveActivityService
    let screen: ScreenService
    let haptics: HapticsService
    /// Navigation state (mode, panel, sheets, Library path, camera).
    let router: AppRouter

    // MARK: Engine controllers (added in phase 2)
    //
    // Declare each as `let` here and create it in `init` with the services it needs:
    //   let data: DataController            — SkyData seed, openAIP sync, AIRAC cycle, search, visible-region queries
    //   let library: LibraryController      — routes, aircraft, documents, checklists, logbook persistence
    //   let planning: PlanningController    — route editing, PLOG, fuel, mass & balance, vertical profile, briefing
    //   let weather: WeatherController      — METAR/TAF, winds aloft, rain radar frames
    //   let notams: NotamController         — NOTAM fetch, decoding and route filtering
    //   let flight: FlightController        — navigation, airspace/terrain alerts, recording, Live Activity feed
    //   let traffic: TrafficController      — GDL90 / FLARM decoding (via deviceLink), collision alerts
    //
    // When they land, delete the placeholder sections marked "(placeholder)" below.

    // MARK: App state

    /// Clock that ticks once a minute so time-dependent UI (night mode, relative times) refreshes.
    private(set) var now = Date()
    /// Recorded ownship track in Fly mode (placeholder until FlightController records flights).
    private(set) var breadcrumbs: [Coordinate] = []

    // MARK: Placeholder data (removed in phase 2)

    /// Approximate sample data until `DataController` exists. **Not for navigation.**
    private(set) var placeholderDatabase: AviationDatabase = SampleAviationData.database
    /// The route on the map (placeholder until `PlanningController` owns routes).
    var draftRoute: Route?

    @ObservationIgnored private var fixTask: Task<Void, Never>?
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var hasStartedServices = false

    /// Brussels — night-mode reference when there is no position.
    static let referenceCoordinate = Coordinate(latitude: 50.85, longitude: 4.35)

    init(settingsController: SettingsController = SettingsController()) {
        self.settingsController = settingsController
        self.location = LocationService()
        self.speech = SpeechService()
        self.keychain = KeychainService()
        self.deviceLink = DeviceLinkService()
        self.liveActivity = LiveActivityService()
        self.screen = ScreenService()
        self.haptics = HapticsService()
        self.router = AppRouter()
        applyServiceSettings(settingsController.settings)
    }

    // MARK: Settings shortcuts

    /// The settings document. Writable; changes are saved automatically (debounced).
    var settings: AppSettings {
        get { settingsController.settings }
        set { settingsController.settings = newValue }
    }

    /// Formatter matching the pilot's unit preferences.
    var formatter: DisplayFormatter { settingsController.formatter }

    // MARK: Lifecycle

    /// Call once when the root view appears. Services that need permissions start only
    /// after the disclaimer has been accepted.
    func start() {
        if clockTask == nil {
            clockTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    guard let self else { return }
                    self.now = Date()
                }
            }
        }
        if settings.flags.disclaimerAccepted {
            startServices()
        }
    }

    /// The pilot accepted the "not for navigation / pilot in command" disclaimer.
    func acceptDisclaimer() {
        settings.flags.disclaimerAccepted = true
        settingsController.flush()
        startServices()
    }

    private func startServices() {
        guard !hasStartedServices else { return }
        hasStartedServices = true
        location.start()
        applyDeviceSettings()
        fixTask = Task { [weak self, location] in
            for await fix in location.fixes() {
                guard let self else { return }
                self.handle(fix)
            }
        }
    }

    /// Scene phase changes from `SkyControlApp`.
    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            settingsController.flush()
        case .active:
            now = Date()
            screen.reapply()
            location.refreshAuthorization()
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    /// A URL or file handed to the app (AirDrop, Files, share sheet, `skycontrol://`).
    /// Stored in `router.pendingImport` for the import feature; the Library opens at the
    /// section that will handle it.
    func handleOpenURL(_ url: URL) {
        router.pendingImport = url
        switch url.pathExtension.lowercased() {
        case "pdf", "png", "jpg", "jpeg", "heic":
            router.openLibrary(.documents)
        case "gpx", "kml", "kmz", "fpl", "pln", "plog", "csv", "json":
            router.openLibrary(.routes)
        default:
            router.openLibrary(nil)
        }
    }

    /// Hook for `.onChange(of: model.settings)` in the root view.
    func settingsChanged(from old: AppSettings, to new: AppSettings) {
        if old.alerts != new.alerts {
            applyServiceSettings(new)
        }
        if old.devices != new.devices {
            applyDeviceSettings()
        }
    }

    // MARK: Modes

    /// Switches Plan/Fly and adapts services: Fly keeps the screen on, requests
    /// background location and follows ownship.
    func setMode(_ mode: AppRouter.Mode) {
        guard router.mode != mode else { return }
        router.mode = mode
        haptics.selectionChanged()
        switch mode {
        case .fly:
            if !hasStartedServices, settings.flags.disclaimerAccepted { startServices() }
            location.beginFlightSession()
            screen.setKeepScreenAwake(true)
            breadcrumbs = []
            if location.latestFix?.hasValidPosition == true {
                router.sendCamera(.ownship)
            } else {
                router.followOwnship = true
            }
        case .plan:
            location.endFlightSession()
            screen.setKeepScreenAwake(false)
            router.followOwnship = false
            speech.stopAll()
            if liveActivity.isActive { liveActivity.end() }
        }
    }

    // MARK: Derived state

    /// Night palette resolved from the auto/on/off setting (sun below the horizon at
    /// ownship, or at Brussels without a position).
    var isNightModeActive: Bool {
        switch settings.map.nightMode {
        case .on: return true
        case .off: return false
        case .auto:
            let coordinate = location.latestFix?.coordinate ?? Self.referenceCoordinate
            return SunCalculator.isNight(at: now, coordinate: coordinate)
        }
    }

    /// Belgian military CTRs considered active (styling and alerts).
    var militaryCTRsActive: Bool { settings.alerts.militaryCTRsConsideredActive }

    /// How the map draws.
    var mapPresentation: MapPresentation {
        MapPresentation(map: settings.map, isNight: isNightModeActive, followOwnship: router.followOwnship,
                        isRouteEditable: router.mode == .plan, militaryCTRsActive: militaryCTRsActive)
    }

    /// What the map draws (placeholder composition until the engine controllers exist).
    var mapContent: MapContent {
        let map = settings.map
        let database = placeholderDatabase
        var content = MapContent()
        content.airspaces = database.airspaces.filter { map.shows($0) }
        content.airports = map.showAirports ? database.airports.filter { map.shows($0) } : []
        content.navaids = map.showNavaids ? database.navaids : []
        content.reportingPoints = map.showReportingPoints ? database.reportingPoints : []
        content.obstacles = map.showObstacles ? database.obstacles : []
        content.route = draftRoute
        content.alternates = draftRoute?.alternates ?? []
        content.highlightedAirspaceIDs = router.highlightedAirspaceIDs

        if router.mode == .fly {
            content.breadcrumbs = breadcrumbs
        }
        if let fix = location.latestFix, fix.hasValidPosition {
            content.ownship = fix
            if map.showRangeRings {
                content.rangeRingCenter = fix.coordinate
                content.rangeRingRadiiNM = map.rangeRingRadiiNM
            }
            if map.trackVectorMinutes > 0, let track = fix.trackTrue, let speed = fix.groundSpeedKt, speed > 3 {
                content.trackVectorEnd = Geodesy.destination(from: fix.coordinate, bearing: track,
                                                             distanceNM: speed * Double(map.trackVectorMinutes) / 60)
            }
        }
        return content
    }

    // MARK: Lookups (placeholder until DataController)

    func airport(id: String) -> Airport? { placeholderDatabase.airports.first { $0.id == id } }
    func navaid(id: String) -> Navaid? { placeholderDatabase.navaids.first { $0.id == id } }
    func reportingPoint(id: String) -> ReportingPoint? { placeholderDatabase.reportingPoints.first { $0.id == id } }
    func obstacle(id: String) -> Obstacle? { placeholderDatabase.obstacles.first { $0.id == id } }

    /// Airspaces in the order of `ids` (unknown ids skipped).
    func airspaces(ids: [String]) -> [Airspace] {
        let byID = Dictionary(placeholderDatabase.airspaces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }

    /// Every loaded airspace laterally containing `coordinate`.
    func airspaces(at coordinate: Coordinate) -> [Airspace] {
        placeholderDatabase.airspaces.filter { $0.contains(coordinate) }
    }

    /// Aerodromes by distance from `coordinate` (open for GA only), nearest first.
    func nearestAirports(to coordinate: Coordinate, limit: Int = 10) -> [NearestAirport] {
        placeholderDatabase.airports
            .filter { $0.type.isOpenForGA }
            .map { NearestAirport(airport: $0,
                                  distanceNM: Geodesy.distanceNM(coordinate, $0.coordinate),
                                  bearingTrue: Geodesy.initialBearing(coordinate, $0.coordinate)) }
            .sorted { $0.distanceNM < $1.distanceNM }
            .prefix(limit)
            .map { $0 }
    }

    /// Search aerodromes, navaids and reporting points by ident or name.
    func search(_ text: String, limit: Int = 30) -> [SearchResult] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        func matches(_ fields: String?...) -> Bool {
            fields.contains { field in
                guard let field else { return false }
                return field.localizedStandardContains(query)
            }
        }
        var results: [SearchResult] = []
        for airport in placeholderDatabase.airports where matches(airport.icao, airport.iata, airport.name, airport.city) {
            results.append(SearchResult(id: "airport:\(airport.id)", title: airport.displayIdent,
                                        subtitle: airport.name, systemImage: "airplane.circle",
                                        coordinate: airport.coordinate, selection: .airport(id: airport.id)))
        }
        for navaid in placeholderDatabase.navaids where matches(navaid.ident, navaid.name) {
            results.append(SearchResult(id: "navaid:\(navaid.id)", title: navaid.ident,
                                        subtitle: "\(navaid.name) \(navaid.type.rawValue)",
                                        systemImage: "dot.radiowaves.left.and.right",
                                        coordinate: navaid.coordinate, selection: .navaid(id: navaid.id)))
        }
        for point in placeholderDatabase.reportingPoints where matches(point.ident, point.name, point.airportICAO) {
            results.append(SearchResult(id: "vrp:\(point.id)", title: point.ident, subtitle: point.name,
                                        systemImage: "triangle", coordinate: point.coordinate,
                                        selection: .reportingPoint(id: point.id)))
        }
        return Array(results.prefix(limit))
    }

    /// Centres the map on a search result and opens its panel.
    func show(_ result: SearchResult) {
        router.followOwnship = false
        router.sendCamera(.center(result.coordinate, radiusNM: 8))
        router.select(result.selection)
    }

    // MARK: Route editing (placeholder until PlanningController)

    /// Snap radius for dragged/inserted points, NM.
    var snapRadiusNM: Double {
        // ~1 NM at zoom 10, shrinking as the pilot zooms in.
        let zoom = max(router.visibleZoom, 6)
        return min(2, max(0.2, 1.0 * pow(2, 10 - zoom)))
    }

    /// A route waypoint for `coordinate`, snapped to the nearest aerodrome, navaid or
    /// reporting point within `snapRadiusNM`, else a plain coordinate.
    func routeWaypoint(near coordinate: Coordinate) -> RouteWaypoint {
        let radius = snapRadiusNM
        var best: (waypoint: RouteWaypoint, distance: Double)?
        func consider(_ waypoint: RouteWaypoint) {
            let distance = Geodesy.distanceNM(coordinate, waypoint.coordinate)
            guard distance <= radius else { return }
            if let current = best, current.distance <= distance { return }
            best = (waypoint, distance)
        }
        for airport in placeholderDatabase.airports { consider(.airport(airport)) }
        for navaid in placeholderDatabase.navaids { consider(.navaid(navaid)) }
        for point in placeholderDatabase.reportingPoints { consider(.reportingPoint(point)) }
        if let best { return best.waypoint }
        return RouteWaypoint(name: CoordinateFormat.icaoMinutes(coordinate), kind: .coordinate, coordinate: coordinate)
    }

    /// Adds a point at the end of the draft route (creating it when needed).
    func appendToRoute(_ waypoint: RouteWaypoint) {
        var route = draftRoute ?? Route(cruiseAltitudeFt: settings.planning.defaultCruiseAltitudeFt)
        route.waypoints.append(waypoint)
        route.updatedAt = Date()
        draftRoute = route
    }

    /// Replaces the draft route with present position → `waypoint` and fits it on the map.
    /// Without a valid position the waypoint is simply appended.
    func directTo(_ waypoint: RouteWaypoint) {
        guard let fix = location.latestFix, fix.hasValidPosition else {
            appendToRoute(waypoint)
            return
        }
        let presentPosition = RouteWaypoint(name: String(localized: "PPOS"), kind: .coordinate, coordinate: fix.coordinate)
        draftRoute = Route(name: String(localized: "Direct \(waypoint.label)"), waypoints: [presentPosition, waypoint],
                           cruiseAltitudeFt: fix.altitudeFt ?? settings.planning.defaultCruiseAltitudeFt)
        router.sendCamera(.route)
        haptics.success()
    }

    /// Moves a route waypoint (drag on the map), keeping its id and leg altitude.
    func moveRouteWaypoint(id: UUID, to coordinate: Coordinate) {
        guard var route = draftRoute, let index = route.waypoints.firstIndex(where: { $0.id == id }) else { return }
        var replacement = routeWaypoint(near: coordinate)
        replacement.id = id
        replacement.legAltitudeFt = route.waypoints[index].legAltitudeFt
        route.waypoints[index] = replacement
        route.updatedAt = Date()
        draftRoute = route
        haptics.selectionChanged()
    }

    /// Inserts a point into leg `legIndex` (rubber-banding on the map).
    func insertIntoRouteLeg(_ legIndex: Int, at coordinate: Coordinate) {
        guard var route = draftRoute, legIndex >= 0, legIndex < route.waypoints.count - 1 else { return }
        route.waypoints.insert(routeWaypoint(near: coordinate), at: legIndex + 1)
        route.updatedAt = Date()
        draftRoute = route
        haptics.selectionChanged()
    }

    /// Removes a waypoint from the draft route.
    func removeRouteWaypoint(id: UUID) {
        guard var route = draftRoute else { return }
        route.waypoints.removeAll { $0.id == id }
        route.updatedAt = Date()
        draftRoute = route.waypoints.isEmpty ? nil : route
        if case .routeWaypoint(let selected)? = router.panel, selected == id { router.dismissPanel() }
    }

    /// Clears the draft route.
    func clearRoute() {
        draftRoute = nil
    }

    // MARK: Services wiring

    /// Applies device settings (GDL90 / FLARM links, GPS preference).
    func applyDeviceSettings() {
        let devices = settings.devices
        location.preferExternal = devices.preferExternalGPS
        deviceLink.apply(devices)
    }

    private func applyServiceSettings(_ settings: AppSettings) {
        speech.isEnabled = settings.alerts.spokenAlerts
        speech.followsAppLanguage = settings.alerts.voiceFollowsAppLanguage
    }

    private func handle(_ fix: PositionFix) {
        guard router.mode == .fly, fix.hasValidPosition else { return }
        if let last = breadcrumbs.last, Geodesy.distanceNM(last, fix.coordinate) < 0.05 { return }
        breadcrumbs.append(fix.coordinate)
        if breadcrumbs.count > 20_000 {
            breadcrumbs.removeFirst(breadcrumbs.count - 20_000)
        }
    }
}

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
