import SkyCore
import SwiftUI

/// The app shell: a full-screen moving map with a glass top bar (Library, Plan | Fly,
/// search, layers), floating map controls, the Fly-mode instrument strip, and the detail
/// panel — an `.inspector` column on iPad, a bottom sheet with detents on iPhone.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var showsSampleDataBanner = true
    @State private var panelDetent: PresentationDetent = .medium

    private var isRegularWidth: Bool { horizontalSizeClass == .regular }

    var body: some View {
        @Bindable var model = model
        @Bindable var router = model.router

        mapLayer
            .ignoresSafeArea()
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    topBar(map: $model.settings.map)
                    if router.mode == .fly {
                        FlyInstrumentStrip()
                            .padding(.horizontal, 12)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
            }
            .overlay(alignment: .trailing) {
                MapControlsView(orientation: $model.settings.map.orientation,
                                isFollowingOwnship: $router.followOwnship,
                                hasOwnship: model.location.latestFix?.hasValidPosition == true,
                                onZoomIn: { router.sendCamera(.zoomIn) },
                                onZoomOut: { router.sendCamera(.zoomOut) },
                                onCenterOnOwnship: { router.sendCamera(.ownship) })
            }
            .overlay(alignment: .bottom) {
                if showsSampleDataBanner, router.mode == .plan {
                    DisclaimerBanner(String(localized: "Sample data — approximate, not for navigation")) {
                        showsSampleDataBanner = false
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
            }
            .animation(.snappy, value: router.mode)
            .inspector(isPresented: inspectorBinding) {
                PanelHostView()
                    .inspectorColumnWidth(min: 320, ideal: 380, max: 480)
            }
            .sheet(item: sheetBinding) { item in
                sheetContent(item)
            }
            .fullScreenCover(isPresented: disclaimerBinding) {
                DisclaimerView { model.acceptDisclaimer() }
            }
            .task { model.start() }
            .onChange(of: model.settings) { old, new in
                model.settingsChanged(from: old, to: new)
            }
            .preferredColorScheme(model.isNightModeActive ? .dark : nil)
    }

    // MARK: Map

    private var mapLayer: some View {
        let router = model.router
        return AviationMapView(
            content: model.mapContent,
            presentation: model.mapPresentation,
            cameraCommand: router.cameraCommand,
            onTap: { _ in
                if router.panel != nil { router.dismissPanel() }
            },
            onLongPress: { coordinate in
                router.present(.mapPoint(coordinate))
            },
            onSelect: { selection in
                router.select(selection)
            },
            onRouteWaypointMoved: { id, coordinate in
                model.moveRouteWaypoint(id: id, to: coordinate)
            },
            onRouteLegLongPress: { legIndex, coordinate in
                model.insertIntoRouteLeg(legIndex, at: coordinate)
            },
            onVisibleRegionChange: { region, zoom in
                router.updateVisibleRegion(region, zoom: zoom)
            },
            onUserInteractedWithCamera: {
                router.userMovedMap()
            }
        )
    }

    // MARK: Top bar

    private func topBar(map: Binding<MapSettings>) -> some View {
        let router = model.router
        return HStack(spacing: 10) {
            MapControlButton(systemImage: "line.3.horizontal", accessibilityLabel: String(localized: "Library")) {
                router.openLibrary()
            }

            Picker("Mode", selection: modeBinding) {
                ForEach(AppRouter.Mode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 220)
            .padding(4)
            .skyGlassCapsule()

            if router.mode == .fly {
                GPSStatusBadge()
            }

            Spacer(minLength: 0)

            MapControlButton(systemImage: "magnifyingglass", accessibilityLabel: String(localized: "Search")) {
                router.sheet = .search
            }

            MapLayersMenu(map: map, onShowAll: { router.sheet = .layers })
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 46, height: 46)
                .skyGlass(in: Circle(), interactive: true)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private var modeBinding: Binding<AppRouter.Mode> {
        Binding(get: { model.router.mode }, set: { model.setMode($0) })
    }

    // MARK: Presentation

    /// iPad / regular width: the panel is an inspector column.
    private var inspectorBinding: Binding<Bool> {
        Binding(
            get: { isRegularWidth && model.router.panel != nil },
            set: { presented in
                if !presented, isRegularWidth { model.router.dismissPanel() }
            }
        )
    }

    /// One sheet slot: modal sheets everywhere, plus the panel on compact width.
    private var sheetBinding: Binding<ShellSheet?> {
        Binding(
            get: {
                let router = model.router
                if let sheet = router.sheet { return .modal(sheet) }
                if !isRegularWidth, let panel = router.panel { return .panel(panel) }
                return nil
            },
            set: { newValue in
                guard newValue == nil else { return }
                let router = model.router
                if router.sheet != nil {
                    router.sheet = nil
                } else if router.panel != nil {
                    router.dismissPanel()
                }
            }
        )
    }

    private var mapSettingsBinding: Binding<MapSettings> {
        Binding(get: { model.settings.map }, set: { model.settings.map = $0 })
    }

    /// The disclaimer stays up until accepted.
    private var disclaimerBinding: Binding<Bool> {
        Binding(get: { !model.settings.flags.disclaimerAccepted }, set: { _ in })
    }

    @ViewBuilder
    private func sheetContent(_ item: ShellSheet) -> some View {
        switch item {
        case .panel:
            PanelHostView()
                .presentationDetents([.height(120), .medium, .large], selection: $panelDetent)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationContentInteraction(.scrolls)
                .presentationDragIndicator(.visible)
        case .modal(.library):
            LibraryView()
        case .modal(.layers):
            MapLayersSheet(map: mapSettingsBinding)
                .presentationDetents([.medium, .large])
        case .modal(.search):
            SearchSheet()
        }
    }
}

/// What the shell's single sheet slot shows. Every panel shares one id so switching
/// panels swaps the content without dismissing the sheet.
nonisolated enum ShellSheet: Identifiable, Hashable, Sendable {
    case panel(AppRouter.Panel)
    case modal(AppRouter.Sheet)

    var id: String {
        switch self {
        case .panel: "panel"
        case .modal(let sheet): "modal:\(sheet.rawValue)"
        }
    }
}

// MARK: - Fly mode

/// GS / TRK / ALT / VS plus destination distance and ETE (placeholder for the
/// FlightController's next-waypoint data).
struct FlyInstrumentStrip: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        InstrumentStrip(items: items)
    }

    private var items: [InstrumentItem] {
        let formatter = model.formatter
        let fix = model.location.latestFix
        let valid = fix?.hasValidPosition == true
        let groundSpeed = valid ? fix?.groundSpeedKt : nil
        var magneticTrack: Double?
        if valid, let fix, let track = fix.trackTrue, (fix.groundSpeedKt ?? 0) > 3 {
            magneticTrack = MagneticVariation.magnetic(fromTrue: track, at: fix.coordinate)
        }
        var items: [InstrumentItem] = [
            InstrumentItem(id: "gs", title: String(localized: "GS"), value: formatter.speedParts(kt: groundSpeed)),
            InstrumentItem(id: "trk", title: String(localized: "TRK"), value: formatter.headingParts(magneticTrack)),
            InstrumentItem(id: "alt", title: String(localized: "ALT"),
                           value: formatter.altitudeParts(ft: valid ? fix?.altitudeFt : nil)),
            InstrumentItem(id: "vs", title: String(localized: "VS"),
                           value: formatter.verticalSpeedParts(fpm: valid ? fix?.verticalSpeedFpm : nil)),
        ]

        if let destination = model.draftRoute?.destination {
            var distance: Double?
            var ete: TimeInterval?
            if valid, let fix {
                let nm = Geodesy.distanceNM(fix.coordinate, destination.coordinate)
                distance = nm
                if let speed = fix.groundSpeedKt, speed > 20 { ete = nm / speed * 3600 }
            }
            items.append(InstrumentItem(id: "dest", title: String(localized: "DEST"),
                                        value: ValueWithUnit(value: destination.label, unit: "")))
            items.append(InstrumentItem(id: "dist", title: String(localized: "DIST"), value: formatter.distanceParts(nm: distance)))
            items.append(InstrumentItem(id: "ete", title: String(localized: "ETE"), value: formatter.durationParts(seconds: ete)))
        }
        return items
    }
}

/// GPS source and quality in Fly mode.
struct GPSStatusBadge: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let state = Self.describe(status: model.location.status, fix: model.location.latestFix)
        StatusBadge(text: state.text, color: state.color)
            .accessibilityLabel(Text("GPS status: \(state.text)"))
    }

    private static func describe(status: LocationService.Status, fix: PositionFix?) -> (text: String, color: Color) {
        if fix?.source == .externalGPS, fix?.hasValidPosition == true {
            return (String(localized: "EXT GPS"), Palette.vfr)
        }
        switch status {
        case .tracking, .stationary: return (String(localized: "GPS"), Palette.vfr)
        case .accuracyLimited: return (String(localized: "GPS approx."), Palette.caution)
        case .waitingForFix: return (String(localized: "GPS…"), Palette.caution)
        case .stopped, .unavailable: return (String(localized: "NO GPS"), Palette.warning)
        }
    }
}

// MARK: - Disclaimer

/// First-launch gate: SkyControl is a situational-awareness aid; the pilot remains
/// responsible and must use official sources.
struct DisclaimerView: View {
    var onAccept: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(Palette.caution)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    Text("Before you fly")
                        .font(.largeTitle.bold())
                    Text("SkyControl is a planning and situational-awareness aid for VFR flight. It does not replace official aeronautical information, NOTAMs, weather briefings or your own judgement.")
                    Text("Data may be incomplete, approximate or out of date. Always cross-check with the Belgian AIP (skeyes / Belgian Defence), the current AIRAC cycle and NOTAMs.")
                    Text("GPS positions, airspace warnings and traffic information can be wrong or late. Look outside — the pilot in command remains responsible for the safe conduct of the flight.")
                    Text("Never operate the app in a way that distracts you from flying the aircraft.")
                }
                .padding(24)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    onAccept()
                } label: {
                    Text("I Understand and Accept")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .skyGlassButtonStyle(prominent: true)
                .padding(20)
            }
            .navigationTitle("SkyControl")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }
}

// MARK: - Library

/// The Library (menu button): every feature outside the map. Each destination shows its
/// `<Feature>PlaceholderView` until the feature module replaces it.
struct LibraryView: View {
    @Environment(AppModel.self) private var model

    private static let planning: [AppRouter.LibraryDestination] = [.routes, .aircraft, .weather, .notams, .airports, .briefing, .flightPlan]
    private static let flying: [AppRouter.LibraryDestination] = [.logbook, .documents, .checklists, .tools]

    var body: some View {
        @Bindable var router = model.router
        NavigationStack(path: $router.libraryPath) {
            List {
                Section("Planning") {
                    ForEach(Self.planning) { destination in row(destination) }
                }
                Section("In flight & records") {
                    ForEach(Self.flying) { destination in row(destination) }
                }
                Section {
                    row(.settings)
                }
                Section("Data") {
                    KeyValueRow(String(localized: "AIRAC cycle"), value: AIRACCycle.current(at: model.now).ident, monospaced: true)
                    KeyValueRow(String(localized: "Aeronautical data"), value: String(localized: "Sample (approximate)"))
                }
                if let pending = router.pendingImport {
                    Section("Waiting to import") {
                        Label(pending.lastPathComponent, systemImage: "tray.and.arrow.down")
                        Button("Discard", role: .destructive) { router.pendingImport = nil }
                    }
                }
            }
            .navigationTitle("Library")
            .navigationDestination(for: AppRouter.LibraryDestination.self) { destination in
                LibraryDestinationView(destination: destination)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { router.sheet = nil }
                }
            }
        }
    }

    private func row(_ destination: AppRouter.LibraryDestination) -> some View {
        NavigationLink(value: destination) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(destination.title)
                    Text(destination.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: destination.systemImage)
            }
        }
    }
}

/// Routes a Library destination to its feature view. Feature modules replace the
/// placeholder in their case only.
struct LibraryDestinationView: View {
    var destination: AppRouter.LibraryDestination

    var body: some View {
        switch destination {
        case .routes: RoutesPlaceholderView()
        case .aircraft: AircraftPlaceholderView()
        case .weather: WeatherPlaceholderView()
        case .notams: NotamsPlaceholderView()
        case .airports: AirportsPlaceholderView()
        case .briefing: BriefingPlaceholderView()
        case .flightPlan: FlightPlanPlaceholderView()
        case .logbook: LogbookPlaceholderView()
        case .documents: DocumentsPlaceholderView()
        case .checklists: ChecklistsPlaceholderView()
        case .tools: ToolsPlaceholderView()
        case .settings: SettingsPlaceholderView()
        }
    }
}

// MARK: - Feature placeholders (replaced by the feature modules)

/// Shared body for the placeholder screens.
struct FeaturePlaceholder: View {
    var destination: AppRouter.LibraryDestination
    var details: [String] = []

    var body: some View {
        List {
            Section {
                EmptyStateView(destination.title, systemImage: destination.systemImage, message: destination.subtitle)
                    .frame(minHeight: 220)
            }
            if !details.isEmpty {
                Section("Coming in this module") {
                    ForEach(details, id: \.self) { detail in
                        Label(detail, systemImage: "checkmark.circle")
                    }
                }
            }
        }
        .navigationTitle(destination.title)
    }
}

struct RoutesPlaceholderView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            Section("Current route") {
                if let route = model.draftRoute {
                    KeyValueRow(String(localized: "Route"), value: route.title)
                    KeyValueRow(String(localized: "Distance"), value: model.formatter.distance(nm: route.totalDistanceNM))
                    Button("Show on Map") {
                        model.router.sheet = nil
                        model.router.present(.route)
                        model.router.sendCamera(.route)
                    }
                    Button("Clear Route", role: .destructive) { model.clearRoute() }
                } else {
                    Text("No route. Long-press the map to start one.")
                        .foregroundStyle(.secondary)
                    Button("Load Sample Route") {
                        model.draftRoute = SampleAviationData.sampleRoute
                        model.router.sheet = nil
                        model.router.sendCamera(.route)
                    }
                }
            }
            Section("Coming in this module") {
                Label("Saved routes and folders", systemImage: "folder")
                Label("Import/export GPX, KML, PLN, SkyDemon .flightplan", systemImage: "square.and.arrow.down")
                Label("Reverse route, alternates, VFR levels", systemImage: "arrow.uturn.left")
            }
        }
        .navigationTitle(AppRouter.LibraryDestination.routes.title)
    }
}

struct AircraftPlaceholderView: View {
    var body: some View {
        FeaturePlaceholder(destination: .aircraft,
                           details: ["Aircraft profiles (TAS, fuel flow, climb/descent)", "Mass & balance envelopes", "Equipment and ICAO codes"])
    }
}

struct WeatherPlaceholderView: View {
    var body: some View {
        FeaturePlaceholder(destination: .weather,
                           details: ["METAR / TAF decoding", "Winds and temperatures aloft", "Rain radar and satellite", "Flight-category map dots"])
    }
}

struct NotamsPlaceholderView: View {
    var body: some View {
        FeaturePlaceholder(destination: .notams,
                           details: ["Route-filtered NOTAMs", "NOTAM areas on the map", "AUP/UUP activations (TRA/TSA/CBA)"])
    }
}

struct AirportsPlaceholderView: View {
    var body: some View {
        FeaturePlaceholder(destination: .airports,
                           details: ["Aerodrome directory and favourites", "Runways, frequencies, circuits, PPR", "VAC charts"])
    }
}

struct BriefingPlaceholderView: View {
    var body: some View {
        FeaturePlaceholder(destination: .briefing,
                           details: ["Navigation log (PLOG) with winds", "Fuel planning and reserves", "Airspace and NOTAM briefing", "Vertical profile"])
    }
}

struct FlightPlanPlaceholderView: View {
    var body: some View {
        FeaturePlaceholder(destination: .flightPlan,
                           details: ["ICAO FPL form", "Filing via autorouter", "Cross-border (Schengen) reminders"])
    }
}

struct LogbookPlaceholderView: View {
    var body: some View {
        FeaturePlaceholder(destination: .logbook,
                           details: ["Automatic flight recording", "Track replay and export", "Pilot logbook entries"])
    }
}

struct DocumentsPlaceholderView: View {
    var body: some View {
        FeaturePlaceholder(destination: .documents,
                           details: ["PDF and image documents", "Geo-referenced plates with ownship", "AIP supplements"])
    }
}

struct ChecklistsPlaceholderView: View {
    var body: some View {
        FeaturePlaceholder(destination: .checklists,
                           details: ["Normal, abnormal and emergency checklists", "Per-aircraft checklists"])
    }
}

struct ToolsPlaceholderView: View {
    var body: some View {
        FeaturePlaceholder(destination: .tools,
                           details: ["E6B wind triangle", "Unit conversions", "Sunrise / sunset and night", "Density altitude"])
    }
}

/// Minimal working settings until the Settings module lands.
struct SettingsPlaceholderView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Display") {
                Picker("Night mode", selection: $model.settings.map.nightMode) {
                    ForEach(NightModeSetting.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }
            Section("Alerts") {
                Toggle("Spoken alerts", isOn: $model.settings.alerts.spokenAlerts)
                Toggle("Military CTRs active", isOn: $model.settings.alerts.militaryCTRsConsideredActive)
            }
            Section {
                Toggle("Prefer external GPS", isOn: $model.settings.devices.preferExternalGPS)
                Toggle("GDL90 (UDP)", isOn: $model.settings.devices.gdl90Enabled)
                LabeledContent("GDL90 status", value: model.deviceLink.udpState.displayText)
            } header: {
                Text("Devices")
            } footer: {
                Text("SkyEcho, Stratux and other GDL90 receivers broadcast on UDP port \(model.settings.devices.gdl90Port).")
            }
            Section {
                Button("Reset Settings", role: .destructive) { model.settingsController.resetToDefaults() }
            }
        }
        .navigationTitle(AppRouter.LibraryDestination.settings.title)
    }
}
