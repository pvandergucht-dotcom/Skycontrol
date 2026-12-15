import SkyCore
import SwiftUI
import UIKit

/// Hosts the detail panel for `router.panel` — inside the iPad inspector or the iPhone
/// bottom sheet. Feature modules replace the individual placeholder panels below.
struct PanelHostView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let router = model.router
        NavigationStack {
            Group {
                if let panel = router.panel {
                    content(for: panel)
                } else {
                    EmptyStateView(String(localized: "Nothing selected"), systemImage: "hand.tap",
                                   message: String(localized: "Tap an aerodrome, navaid or airspace on the map."))
                }
            }
            .navigationTitle(router.panel?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        router.dismissPanel()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(Text("Close"))
                }
            }
        }
    }

    @ViewBuilder
    private func content(for panel: AppRouter.Panel) -> some View {
        switch panel {
        case .airport(let id):
            if let airport = model.airport(id: id) {
                AirportPanel(airport: airport)
            } else {
                missing
            }
        case .navaid(let id):
            if let navaid = model.navaid(id: id) {
                NavaidPanel(navaid: navaid)
            } else {
                missing
            }
        case .reportingPoint(let id):
            if let point = model.reportingPoint(id: id) {
                ReportingPointPanel(point: point)
            } else {
                missing
            }
        case .obstacle(let id):
            if let obstacle = model.obstacle(id: id) {
                ObstaclePanel(obstacle: obstacle)
            } else {
                missing
            }
        case .userWaypoint:
            EmptyStateView(String(localized: "User waypoint"), systemImage: "mappin",
                           message: String(localized: "User waypoints arrive with the Library module."))
        case .routeWaypoint(let id):
            RouteWaypointPanel(waypointID: id)
        case .traffic:
            EmptyStateView(String(localized: "Traffic"), systemImage: "airplane.circle",
                           message: String(localized: "Traffic details arrive with the traffic module (GDL90 / FLARM)."))
        case .weatherStation(let id):
            EmptyStateView(id, systemImage: "cloud.sun",
                           message: String(localized: "METAR and TAF arrive with the weather module."))
        case .airspaceStack(let ids, let coordinate):
            AirspaceStackView(airspaces: model.airspaces(ids: ids), coordinate: coordinate,
                              formatter: model.formatter, isNight: model.isNightModeActive,
                              militaryCTRsActive: model.militaryCTRsActive,
                              currentAltitudeFt: model.router.mode == .fly ? model.location.latestFix?.altitudeFt : nil,
                              highlightedIDs: highlightBinding)
        case .mapPoint(let coordinate):
            MapPointPanel(coordinate: coordinate)
        case .route:
            RoutePanel()
        case .nearest:
            NearestPanel()
        }
    }

    private var highlightBinding: Binding<Set<String>> {
        Binding(get: { model.router.highlightedAirspaceIDs },
                set: { model.router.highlightedAirspaceIDs = $0 })
    }

    private var missing: some View {
        EmptyStateView(String(localized: "Not found"), systemImage: "questionmark.circle",
                       message: String(localized: "This item is no longer in the loaded data."))
    }
}

// MARK: - Shared pieces

/// Names for aerodrome types (badges and lists).
enum AirportTypeText {
    static func name(_ type: AirportType) -> String {
        switch type {
        case .international: String(localized: "International")
        case .regional: String(localized: "Regional")
        case .airfield: String(localized: "Airfield")
        case .military: String(localized: "Military")
        case .ulm: String(localized: "ULM field")
        case .glider: String(localized: "Glider site")
        case .heliport: String(localized: "Heliport")
        case .privateStrip: String(localized: "Private strip")
        case .water: String(localized: "Water aerodrome")
        case .closed: String(localized: "Closed")
        }
    }
}

/// Coordinate, plus distance and magnetic bearing from ownship when known.
struct PositionSummary: View {
    @Environment(AppModel.self) private var model
    var coordinate: Coordinate

    var body: some View {
        let formatter = model.formatter
        VStack(alignment: .leading, spacing: 6) {
            KeyValueRow(String(localized: "Position"),
                        value: CoordinateFormat.format(coordinate, style: .degreesMinutesSeconds), monospaced: true)
            if let fix = model.location.latestFix, fix.hasValidPosition {
                let distance = Geodesy.distanceNM(fix.coordinate, coordinate)
                let bearing = MagneticVariation.magnetic(fromTrue: Geodesy.initialBearing(fix.coordinate, coordinate),
                                                         at: fix.coordinate)
                KeyValueRow(String(localized: "From present position"),
                            value: "\(formatter.heading(bearing)) · \(formatter.distance(nm: distance))", monospaced: true)
            }
        }
    }
}

/// Direct-to / add-to-route / centre actions for a point.
struct PanelActions: View {
    @Environment(AppModel.self) private var model
    var coordinate: Coordinate
    var waypoint: RouteWaypoint?

    var body: some View {
        let router = model.router
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons(router: router) }
            VStack(alignment: .leading, spacing: 8) { buttons(router: router) }
        }
    }

    @ViewBuilder
    private func buttons(router: AppRouter) -> some View {
        if let waypoint {
            PillButton(String(localized: "Direct To"), systemImage: "arrow.up.right.circle", prominent: true) {
                model.directTo(waypoint)
            }
            PillButton(String(localized: "Add to Route"), systemImage: "plus.circle") {
                model.appendToRoute(waypoint)
            }
        }
        PillButton(String(localized: "Centre"), systemImage: "scope") {
            router.followOwnship = false
            router.sendCamera(.center(coordinate, radiusNM: 5))
        }
    }
}

// MARK: - Panels (placeholders until the feature modules)

struct AirportPanel: View {
    @Environment(AppModel.self) private var model
    var airport: Airport

    var body: some View {
        let formatter = model.formatter
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(airport.displayIdent).font(.aviationCode)
                    StatusBadge(text: AirportTypeText.name(airport.type), color: Color.accentColor, filled: false)
                    if airport.ppr { StatusBadge(text: "PPR", color: Palette.caution) }
                }
                Text(airport.name).font(.title3.bold())
                if let city = airport.city { Text(city).foregroundStyle(.secondary) }

                PanelActions(coordinate: airport.coordinate, waypoint: .airport(airport))

                SectionCard(String(localized: "Aerodrome"), systemImage: "info.circle") {
                    KeyValueRow(String(localized: "Elevation"), value: formatter.altitude(ft: airport.elevationFt))
                    if let circuit = airport.circuitAltitudeFt {
                        KeyValueRow(String(localized: "Circuit altitude"), value: formatter.altitude(ft: circuit))
                    }
                    if !airport.fuel.isEmpty {
                        KeyValueRow(String(localized: "Fuel"), value: airport.fuel.map(\.rawValue).joined(separator: ", "))
                    }
                    KeyValueRow(String(localized: "Customs"), value: airport.customs ? String(localized: "Yes") : String(localized: "No"))
                    PositionSummary(coordinate: airport.coordinate)
                }
                if !airport.runways.isEmpty {
                    SectionCard(String(localized: "Runways"), systemImage: "road.lanes") {
                        ForEach(airport.runways) { runway in
                            KeyValueRow(runway.designator,
                                        value: "\(formatter.runwayLength(meters: runway.lengthM)) · \(runway.surface.rawValue)",
                                        monospaced: true)
                        }
                    }
                }
                if !airport.frequencies.isEmpty {
                    SectionCard(String(localized: "Frequencies"), systemImage: "antenna.radiowaves.left.and.right") {
                        ForEach(Array(airport.frequencies.enumerated()), id: \.offset) { _, frequency in
                            FrequencyLabel(frequency)
                        }
                    }
                }
                if let remarks = airport.remarks {
                    Text(remarks).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
    }
}

struct NavaidPanel: View {
    var navaid: Navaid

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(navaid.ident).font(.aviationCode)
                    StatusBadge(text: navaid.type.rawValue, color: Color(uiColor: Palette.navaidBlueUI), filled: false)
                }
                Text(navaid.name).font(.title3.bold())
                PanelActions(coordinate: navaid.coordinate, waypoint: .navaid(navaid))
                SectionCard {
                    KeyValueRow(String(localized: "Frequency"), value: navaid.frequencyText, monospaced: true)
                    if let channel = navaid.channel {
                        KeyValueRow(String(localized: "Channel"), value: channel, monospaced: true)
                    }
                    PositionSummary(coordinate: navaid.coordinate)
                }
            }
            .padding()
        }
    }
}

struct ReportingPointPanel: View {
    var point: ReportingPoint

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(point.ident).font(.aviationCode)
                    if point.compulsory {
                        StatusBadge(text: String(localized: "Compulsory"), color: Palette.caution)
                    }
                    if let icao = point.airportICAO {
                        StatusBadge(text: icao, color: Color.secondary, filled: false)
                    }
                }
                Text(point.name).font(.title3.bold())
                PanelActions(coordinate: point.coordinate, waypoint: .reportingPoint(point))
                SectionCard {
                    PositionSummary(coordinate: point.coordinate)
                }
            }
            .padding()
        }
    }
}

struct ObstaclePanel: View {
    @Environment(AppModel.self) private var model
    var obstacle: Obstacle

    var body: some View {
        let formatter = model.formatter
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(obstacle.name ?? obstacle.type.rawValue).font(.title3.bold())
                SectionCard {
                    KeyValueRow(String(localized: "Top (AMSL)"), value: formatter.altitude(ft: obstacle.elevationFt))
                    KeyValueRow(String(localized: "Height (AGL)"), value: formatter.altitude(ft: obstacle.heightAGLFt))
                    KeyValueRow(String(localized: "Lit"), value: obstacle.lighted ? String(localized: "Yes") : String(localized: "No"))
                    PositionSummary(coordinate: obstacle.coordinate)
                }
                PanelActions(coordinate: obstacle.coordinate, waypoint: nil)
            }
            .padding()
        }
    }
}

struct RouteWaypointPanel: View {
    @Environment(AppModel.self) private var model
    var waypointID: UUID

    var body: some View {
        if let route = model.draftRoute, let index = route.waypoints.firstIndex(where: { $0.id == waypointID }) {
            let waypoint = route.waypoints[index]
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        StatusBadge(text: "\(index + 1)", color: Palette.route)
                        Text(waypoint.label).font(.aviationCode)
                    }
                    Text(waypoint.name).font(.title3.bold())
                    SectionCard {
                        KeyValueRow(String(localized: "Leg altitude"),
                                    value: model.formatter.altitudeOrFlightLevel(ft: route.altitude(forLegStartingAt: index)))
                        PositionSummary(coordinate: waypoint.coordinate)
                    }
                    HStack(spacing: 8) {
                        PillButton(String(localized: "Direct To"), systemImage: "arrow.up.right.circle", prominent: true) {
                            model.directTo(waypoint)
                        }
                        PillButton(String(localized: "Remove"), systemImage: "trash", role: .destructive) {
                            model.removeRouteWaypoint(id: waypointID)
                        }
                    }
                    Text("Drag the waypoint on the map to move it; long-press a leg to insert a point.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
        } else {
            EmptyStateView(String(localized: "Waypoint removed"), systemImage: "mappin.slash")
        }
    }
}

struct MapPointPanel: View {
    @Environment(AppModel.self) private var model
    var coordinate: Coordinate

    var body: some View {
        let router = model.router
        let formatter = model.formatter
        let waypoint = model.routeWaypoint(near: coordinate)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(waypoint.kind == .coordinate ? String(localized: "Map point") : waypoint.name)
                    .font(.title3.bold())
                SectionCard {
                    PositionSummary(coordinate: coordinate)
                }
                PanelActions(coordinate: coordinate, waypoint: waypoint)
                PillButton(String(localized: "What's Here?"), systemImage: "square.stack.3d.up") {
                    let ids = model.airspaces(at: coordinate).map(\.id)
                    router.present(.airspaceStack(ids: ids, coordinate: coordinate))
                }
                let nearest = model.nearestAirports(to: coordinate, limit: 3)
                if !nearest.isEmpty {
                    SectionCard(String(localized: "Nearest aerodromes"), systemImage: "building.2") {
                        ForEach(nearest) { item in
                            KeyValueRow(item.airport.displayIdent,
                                        value: "\(formatter.heading(MagneticVariation.magnetic(fromTrue: item.bearingTrue, at: coordinate))) · \(formatter.distance(nm: item.distanceNM))",
                                        monospaced: true)
                        }
                    }
                }
            }
            .padding()
        }
    }
}

struct RoutePanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let router = model.router
        let formatter = model.formatter
        if let route = model.draftRoute {
            List {
                Section {
                    KeyValueRow(String(localized: "Route"), value: route.title)
                    KeyValueRow(String(localized: "Distance"), value: formatter.distance(nm: route.totalDistanceNM))
                    KeyValueRow(String(localized: "Cruise"), value: formatter.altitudeOrFlightLevel(ft: route.cruiseAltitudeFt))
                }
                Section(String(localized: "Legs")) {
                    ForEach(route.legs) { leg in
                        let course = MagneticVariation.magnetic(fromTrue: leg.trueCourse, at: leg.from.coordinate)
                        HStack {
                            Text("\(leg.from.label) → \(leg.to.label)")
                                .font(.aviationCodeSmall)
                            Spacer()
                            Text("\(formatter.heading(course)) · \(formatter.distance(nm: leg.distanceNM))")
                                .font(.aviationCodeSmall)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Button("Fit Route on Map", systemImage: "arrow.up.left.and.arrow.down.right") {
                        router.followOwnship = false
                        router.sendCamera(.route)
                    }
                    Button("Reverse Route", systemImage: "arrow.uturn.left") {
                        model.draftRoute = route.reversed()
                    }
                    Button("Clear Route", systemImage: "trash", role: .destructive) {
                        model.clearRoute()
                        router.dismissPanel()
                    }
                }
            }
        } else {
            EmptyStateView(String(localized: "No route"), systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                           message: String(localized: "Long-press the map to add waypoints, or load a route from the Library."))
        }
    }
}

struct NearestPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let router = model.router
        let formatter = model.formatter
        let reference = model.location.latestFix.flatMap { $0.hasValidPosition ? $0.coordinate : nil }
            ?? router.visibleRegion?.center
            ?? AppModel.referenceCoordinate
        List(model.nearestAirports(to: reference, limit: 15)) { item in
            Button {
                router.followOwnship = false
                router.sendCamera(.center(item.airport.coordinate, radiusNM: 5))
                router.select(.airport(id: item.airport.id))
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.airport.displayIdent).font(.aviationCode)
                        Text(item.airport.name).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(formatter.distance(nm: item.distanceNM)).font(.aviationCodeSmall)
                        Text(formatter.heading(MagneticVariation.magnetic(fromTrue: item.bearingTrue, at: reference)))
                            .font(.aviationCodeSmall)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Search

/// Search sheet over the loaded aeronautical data.
struct SearchSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var router = model.router
        NavigationStack {
            List {
                let results = model.search(router.searchText)
                if router.searchText.isEmpty {
                    Section {
                        Text("Search aerodromes by ICAO code, name or town, navaids by ident, and reporting points.")
                            .foregroundStyle(.secondary)
                        Button("Nearest Aerodromes", systemImage: "location.circle") {
                            router.present(.nearest)
                        }
                    }
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: router.searchText)
                } else {
                    ForEach(results) { result in
                        Button {
                            model.show(result)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.title).font(.aviationCode)
                                    Text(result.subtitle).font(.footnote).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: result.systemImage)
                            }
                        }
                    }
                }
            }
            .searchable(text: $router.searchText, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: Text("ICAO, name, navaid…"))
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { router.sheet = nil }
                }
            }
        }
    }
}
