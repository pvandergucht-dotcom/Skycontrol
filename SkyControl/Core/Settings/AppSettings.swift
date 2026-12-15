import Foundation
import SkyCore

// Every user preference of SkyControl in one Codable value, persisted as JSON by
// `SettingsController`. Decoding is deliberately forgiving: every property has a default
// and missing keys, unknown enum values or wrong types fall back to that default, so an
// older (or newer) settings.json never fails to load.

// MARK: - Enums

/// Base layer of the moving map.
nonisolated enum MapBaseLayer: String, Codable, CaseIterable, Identifiable, Sendable {
    case appleStandard, appleSatellite, appleHybrid, openStreetMap, openTopoMap, openAIP

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleStandard: return String(localized: "Standard")
        case .appleSatellite: return String(localized: "Satellite")
        case .appleHybrid: return String(localized: "Hybrid")
        case .openStreetMap: return "OpenStreetMap"
        case .openTopoMap: return "OpenTopoMap"
        case .openAIP: return String(localized: "openAIP chart")
        }
    }

    var systemImage: String {
        switch self {
        case .appleStandard: return "map"
        case .appleSatellite: return "globe.europe.africa.fill"
        case .appleHybrid: return "square.2.layers.3d"
        case .openStreetMap: return "map.fill"
        case .openTopoMap: return "mountain.2"
        case .openAIP: return "airplane.circle"
        }
    }

    /// Attribution that must be shown on the map when the layer is visible.
    var attribution: String? {
        switch self {
        case .appleStandard, .appleSatellite, .appleHybrid: return nil
        case .openStreetMap: return "© OpenStreetMap contributors"
        case .openTopoMap: return "© OpenTopoMap (CC-BY-SA), © OpenStreetMap contributors"
        case .openAIP: return "© openAIP"
        }
    }

    /// Whether the layer downloads raster tiles (needs network or cache).
    var usesRasterTiles: Bool {
        switch self {
        case .appleStandard, .appleSatellite, .appleHybrid: return false
        case .openStreetMap, .openTopoMap, .openAIP: return true
        }
    }
}

/// Map orientation.
nonisolated enum MapOrientation: String, Codable, CaseIterable, Identifiable, Sendable {
    case northUp, trackUp

    var id: String { rawValue }
    var title: String {
        switch self {
        case .northUp: return String(localized: "North up")
        case .trackUp: return String(localized: "Track up")
        }
    }
    var systemImage: String {
        switch self {
        case .northUp: return "location.north.line"
        case .trackUp: return "location.north.line.fill"
        }
    }
}

/// Night mode preference.
nonisolated enum NightModeSetting: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Night between civil dusk and dawn at the aircraft's position.
    case auto
    case on
    case off

    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return String(localized: "Automatic")
        case .on: return String(localized: "On")
        case .off: return String(localized: "Off")
        }
    }
}

/// Where NOTAMs come from.
nonisolated enum NotamSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, autorouter, manual

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return String(localized: "None")
        case .autorouter: return "autorouter"
        case .manual: return String(localized: "Paste / import")
        }
    }
}

// MARK: - Sections

/// Moving-map settings.
nonisolated struct MapSettings: Codable, Equatable, Sendable {
    var baseLayer: MapBaseLayer = .appleStandard

    // Overlay toggles
    var showAirspaces = true
    var showAirports = true
    var showULMAndGliderSites = true
    var showHeliports = false
    var showNavaids = true
    var showReportingPoints = true
    var showObstacles = true
    var showUserWaypoints = true
    var showRainRadar = false
    var showMETARDots = true
    var showNOTAMAreas = true
    var showRunwayCenterlines = true
    var showRangeRings = false
    /// Range-ring radii in NM.
    var rangeRingRadiiNM: [Double] = [5, 10, 20]
    /// Track-vector length in minutes; 0 = off. One of `trackVectorOptions`.
    var trackVectorMinutes = 2
    var showGlideRange = false

    /// Airspace whose LOWER limit is above this altitude (ft AMSL) is hidden
    /// ("hide airspace above FL65").
    var airspaceCeilingFt: Double = 6500
    /// Airspace types never drawn.
    var hiddenAirspaceTypes: Set<AirspaceType> = [.uir, .airway]

    var orientation: MapOrientation = .northUp
    var nightMode: NightModeSetting = .auto
    /// Multiplier for symbol labels (0.8 … 1.6).
    var labelScale: Double = 1.0

    /// Allowed values for `trackVectorMinutes`.
    static let trackVectorOptions = [0, 1, 2, 5, 10]

    init() {}

    nonisolated enum CodingKeys: String, CodingKey {
        case baseLayer, showAirspaces, showAirports, showULMAndGliderSites, showHeliports, showNavaids
        case showReportingPoints, showObstacles, showUserWaypoints, showRainRadar, showMETARDots, showNOTAMAreas
        case showRunwayCenterlines, showRangeRings, rangeRingRadiiNM, trackVectorMinutes, showGlideRange
        case airspaceCeilingFt, hiddenAirspaceTypes, orientation, nightMode, labelScale
    }

    init(from decoder: any Decoder) throws {
        let d = MapSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseLayer = c.value(.baseLayer, default: d.baseLayer)
        showAirspaces = c.value(.showAirspaces, default: d.showAirspaces)
        showAirports = c.value(.showAirports, default: d.showAirports)
        showULMAndGliderSites = c.value(.showULMAndGliderSites, default: d.showULMAndGliderSites)
        showHeliports = c.value(.showHeliports, default: d.showHeliports)
        showNavaids = c.value(.showNavaids, default: d.showNavaids)
        showReportingPoints = c.value(.showReportingPoints, default: d.showReportingPoints)
        showObstacles = c.value(.showObstacles, default: d.showObstacles)
        showUserWaypoints = c.value(.showUserWaypoints, default: d.showUserWaypoints)
        showRainRadar = c.value(.showRainRadar, default: d.showRainRadar)
        showMETARDots = c.value(.showMETARDots, default: d.showMETARDots)
        showNOTAMAreas = c.value(.showNOTAMAreas, default: d.showNOTAMAreas)
        showRunwayCenterlines = c.value(.showRunwayCenterlines, default: d.showRunwayCenterlines)
        showRangeRings = c.value(.showRangeRings, default: d.showRangeRings)
        rangeRingRadiiNM = c.value(.rangeRingRadiiNM, default: d.rangeRingRadiiNM)
        let minutes = c.value(.trackVectorMinutes, default: d.trackVectorMinutes)
        trackVectorMinutes = Self.trackVectorOptions.contains(minutes) ? minutes : d.trackVectorMinutes
        showGlideRange = c.value(.showGlideRange, default: d.showGlideRange)
        airspaceCeilingFt = c.value(.airspaceCeilingFt, default: d.airspaceCeilingFt)
        hiddenAirspaceTypes = c.rawValueSet(.hiddenAirspaceTypes, default: d.hiddenAirspaceTypes)
        orientation = c.value(.orientation, default: d.orientation)
        nightMode = c.value(.nightMode, default: d.nightMode)
        labelScale = min(1.6, max(0.8, c.value(.labelScale, default: d.labelScale)))
    }
}

/// In-flight alerting settings.
nonisolated struct AlertSettings: Codable, Equatable, Sendable {
    /// Airspace ahead within this many minutes → caution.
    var airspaceCautionMinutes: Double = 5
    /// Airspace ahead within this many minutes → warning.
    var airspaceWarningMinutes: Double = 2
    /// Horizontal buffer around airspace boundaries, NM.
    var lateralBufferNM: Double = 0.5
    /// Vertical buffer above/below airspace limits, ft.
    var verticalBufferFt: Double = 300
    /// Airspace classes that trigger alerts.
    var alertClasses: Set<AirspaceClass> = [.a, .b, .c, .d]
    /// Airspace types that trigger alerts regardless of class.
    var alertTypes: Set<AirspaceType> = [.ctr, .militaryCTR, .tma, .cta, .atz, .matz, .rmz, .tmz,
                                         .restricted, .danger, .prohibited, .tra, .tsa, .cba, .notam]
    /// Treat Belgian military CTRs as active (MIL ON) unless the pilot knows otherwise.
    var militaryCTRsConsideredActive = true
    /// Minimum clearance above obstacles before alerting, ft.
    var obstacleClearanceFt: Double = 500
    /// Traffic alert: horizontal threshold, NM.
    var trafficHorizontalNM: Double = 2
    /// Traffic alert: vertical threshold, ft.
    var trafficVerticalFt: Double = 1000
    /// Traffic alert: time to closest point of approach, s.
    var trafficTimeToCPASeconds: Double = 60
    /// Speak alerts aloud.
    var spokenAlerts = true
    /// Spoken alerts use the app language (otherwise English).
    var voiceFollowsAppLanguage = true

    init() {}

    nonisolated enum CodingKeys: String, CodingKey {
        case airspaceCautionMinutes, airspaceWarningMinutes, lateralBufferNM, verticalBufferFt, alertClasses
        case alertTypes, militaryCTRsConsideredActive, obstacleClearanceFt, trafficHorizontalNM, trafficVerticalFt
        case trafficTimeToCPASeconds, spokenAlerts, voiceFollowsAppLanguage
    }

    init(from decoder: any Decoder) throws {
        let d = AlertSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        airspaceCautionMinutes = c.value(.airspaceCautionMinutes, default: d.airspaceCautionMinutes)
        airspaceWarningMinutes = c.value(.airspaceWarningMinutes, default: d.airspaceWarningMinutes)
        lateralBufferNM = c.value(.lateralBufferNM, default: d.lateralBufferNM)
        verticalBufferFt = c.value(.verticalBufferFt, default: d.verticalBufferFt)
        alertClasses = c.rawValueSet(.alertClasses, default: d.alertClasses)
        alertTypes = c.rawValueSet(.alertTypes, default: d.alertTypes)
        militaryCTRsConsideredActive = c.value(.militaryCTRsConsideredActive, default: d.militaryCTRsConsideredActive)
        obstacleClearanceFt = c.value(.obstacleClearanceFt, default: d.obstacleClearanceFt)
        trafficHorizontalNM = c.value(.trafficHorizontalNM, default: d.trafficHorizontalNM)
        trafficVerticalFt = c.value(.trafficVerticalFt, default: d.trafficVerticalFt)
        trafficTimeToCPASeconds = c.value(.trafficTimeToCPASeconds, default: d.trafficTimeToCPASeconds)
        spokenAlerts = c.value(.spokenAlerts, default: d.spokenAlerts)
        voiceFollowsAppLanguage = c.value(.voiceFollowsAppLanguage, default: d.voiceFollowsAppLanguage)
    }
}

/// Personal weather and wind minima.
nonisolated struct PersonalMinima: Codable, Equatable, Sendable {
    var ceilingFt: Double = 1500
    var visibilityM: Double = 5000
    var maxCrosswindKt: Double = 12
    var maxWindKt: Double = 25
    var nightAllowed = false

    init() {}

    nonisolated enum CodingKeys: String, CodingKey { case ceilingFt, visibilityM, maxCrosswindKt, maxWindKt, nightAllowed }

    init(from decoder: any Decoder) throws {
        let d = PersonalMinima()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ceilingFt = c.value(.ceilingFt, default: d.ceilingFt)
        visibilityM = c.value(.visibilityM, default: d.visibilityM)
        maxCrosswindKt = c.value(.maxCrosswindKt, default: d.maxCrosswindKt)
        maxWindKt = c.value(.maxWindKt, default: d.maxWindKt)
        nightAllowed = c.value(.nightAllowed, default: d.nightAllowed)
    }
}

/// Route-planning defaults.
nonisolated struct PlanningSettings: Codable, Equatable, Sendable {
    /// Default cruise altitude for new routes, ft AMSL.
    var defaultCruiseAltitudeFt: Double = 2500
    /// Overrides the aircraft's cruise TAS when set, kt.
    var tasOverrideKt: Double?
    /// Transition altitude — 4500 ft in the Brussels FIR.
    var transitionAltitudeFt: Double = 4500
    /// Half-width of the NOTAM corridor around the route, NM.
    var notamCorridorHalfWidthNM: Double = 5
    /// Buffer used by the route airspace briefing, NM.
    var airspaceBriefingBufferNM: Double = 1
    /// Contingency fuel, percent of trip fuel.
    var contingencyPercent: Double = 5
    /// Final reserve by day, minutes (Part-NCO: 30).
    var finalReserveDayMinutes: Double = 30
    /// Final reserve by night, minutes (Part-NCO: 45).
    var finalReserveNightMinutes: Double = 45
    /// Taxi fuel, litres.
    var taxiFuelL: Double = 4

    init() {}

    nonisolated enum CodingKeys: String, CodingKey {
        case defaultCruiseAltitudeFt, tasOverrideKt, transitionAltitudeFt, notamCorridorHalfWidthNM
        case airspaceBriefingBufferNM, contingencyPercent, finalReserveDayMinutes, finalReserveNightMinutes, taxiFuelL
    }

    init(from decoder: any Decoder) throws {
        let d = PlanningSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultCruiseAltitudeFt = c.value(.defaultCruiseAltitudeFt, default: d.defaultCruiseAltitudeFt)
        tasOverrideKt = c.optionalValue(.tasOverrideKt, default: d.tasOverrideKt)
        transitionAltitudeFt = c.value(.transitionAltitudeFt, default: d.transitionAltitudeFt)
        notamCorridorHalfWidthNM = c.value(.notamCorridorHalfWidthNM, default: d.notamCorridorHalfWidthNM)
        airspaceBriefingBufferNM = c.value(.airspaceBriefingBufferNM, default: d.airspaceBriefingBufferNM)
        contingencyPercent = c.value(.contingencyPercent, default: d.contingencyPercent)
        finalReserveDayMinutes = c.value(.finalReserveDayMinutes, default: d.finalReserveDayMinutes)
        finalReserveNightMinutes = c.value(.finalReserveNightMinutes, default: d.finalReserveNightMinutes)
        taxiFuelL = c.value(.taxiFuelL, default: d.taxiFuelL)
    }
}

/// Data sources.
nonisolated struct DataSettings: Codable, Equatable, Sendable {
    /// Countries downloaded from openAIP (ISO 3166 alpha-2).
    var openAIPCountries: [String] = ["BE", "LU", "NL", "FR", "DE"]
    var useAviationWeather = true
    var useOpenMeteoWinds = true
    var useRainViewer = true
    var notamSource: NotamSource = .manual
    /// autorouter account e-mail / user name. The password lives in the Keychain
    /// (`KeychainService.Account.autorouterPassword`).
    var autorouterUsername = ""

    init() {}

    nonisolated enum CodingKeys: String, CodingKey {
        case openAIPCountries, useAviationWeather, useOpenMeteoWinds, useRainViewer, notamSource, autorouterUsername
    }

    init(from decoder: any Decoder) throws {
        let d = DataSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        openAIPCountries = c.value(.openAIPCountries, default: d.openAIPCountries)
        useAviationWeather = c.value(.useAviationWeather, default: d.useAviationWeather)
        useOpenMeteoWinds = c.value(.useOpenMeteoWinds, default: d.useOpenMeteoWinds)
        useRainViewer = c.value(.useRainViewer, default: d.useRainViewer)
        notamSource = c.value(.notamSource, default: d.notamSource)
        autorouterUsername = c.value(.autorouterUsername, default: d.autorouterUsername)
    }
}

/// External devices (ADS-B / FLARM receivers, GPS).
nonisolated struct DeviceSettings: Codable, Equatable, Sendable {
    /// Listen for GDL90 on UDP (SkyEcho, Stratux, PilotAware-compatible).
    var gdl90Enabled = false
    var gdl90Port: UInt16 = 4000
    /// Connect to a FLARM / NMEA TCP server.
    var flarmTCPEnabled = false
    var flarmHost = ""
    var flarmPort: UInt16 = 2000
    /// Prefer the receiver's GPS over the device's own when both are available.
    var preferExternalGPS = true

    init() {}

    nonisolated enum CodingKeys: String, CodingKey { case gdl90Enabled, gdl90Port, flarmTCPEnabled, flarmHost, flarmPort, preferExternalGPS }

    init(from decoder: any Decoder) throws {
        let d = DeviceSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gdl90Enabled = c.value(.gdl90Enabled, default: d.gdl90Enabled)
        gdl90Port = c.value(.gdl90Port, default: d.gdl90Port)
        flarmTCPEnabled = c.value(.flarmTCPEnabled, default: d.flarmTCPEnabled)
        flarmHost = c.value(.flarmHost, default: d.flarmHost)
        flarmPort = c.value(.flarmPort, default: d.flarmPort)
        preferExternalGPS = c.value(.preferExternalGPS, default: d.preferExternalGPS)
    }
}

/// The pilot.
nonisolated struct PilotSettings: Codable, Equatable, Sendable {
    var name = ""
    /// Home aerodrome ICAO code (e.g. "EBAW"); empty when not set.
    var homeBaseICAO = ""
    var defaultPersonsOnBoard = 1

    init() {}

    nonisolated enum CodingKeys: String, CodingKey { case name, homeBaseICAO, defaultPersonsOnBoard }

    init(from decoder: any Decoder) throws {
        let d = PilotSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.value(.name, default: d.name)
        homeBaseICAO = c.value(.homeBaseICAO, default: d.homeBaseICAO)
        defaultPersonsOnBoard = max(1, c.value(.defaultPersonsOnBoard, default: d.defaultPersonsOnBoard))
    }
}

/// Simulator mode.
nonisolated struct SimulatorSettings: Codable, Equatable, Sendable {
    /// Time acceleration (1× … 16×).
    var speedUpFactor: Double = 1

    init() {}

    nonisolated enum CodingKeys: String, CodingKey { case speedUpFactor }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        speedUpFactor = min(16, max(1, c.value(.speedUpFactor, default: 1.0)))
    }
}

/// One-time flags.
nonisolated struct AppFlags: Codable, Equatable, Sendable {
    /// The pilot accepted the "not for navigation as sole means" disclaimer.
    var disclaimerAccepted = false
    var onboardingCompleted = false

    init() {}

    nonisolated enum CodingKeys: String, CodingKey { case disclaimerAccepted, onboardingCompleted }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        disclaimerAccepted = c.value(.disclaimerAccepted, default: false)
        onboardingCompleted = c.value(.onboardingCompleted, default: false)
    }
}

// MARK: - AppSettings

/// All user preferences. Defaults follow Belgian/European VFR practice.
nonisolated struct AppSettings: Codable, Equatable, Sendable {
    /// Bumped when a migration is needed.
    static let currentSchemaVersion = 1

    var schemaVersion = AppSettings.currentSchemaVersion
    var units = UnitPreferences()
    var map = MapSettings()
    var alerts = AlertSettings()
    var minima = PersonalMinima()
    var planning = PlanningSettings()
    var data = DataSettings()
    var devices = DeviceSettings()
    var pilot = PilotSettings()
    var simulator = SimulatorSettings()
    var flags = AppFlags()

    init() {}

    /// The factory defaults.
    static let defaults = AppSettings()

    nonisolated enum CodingKeys: String, CodingKey {
        case schemaVersion, units, map, alerts, minima, planning, data, devices, pilot, simulator, flags
    }

    /// Keys of SkyCore's `UnitPreferences` (its synthesized Codable requires every key,
    /// so the units are decoded field by field here).
    nonisolated private enum UnitKeys: String, CodingKey {
        case distance, speed, altitude, verticalSpeed, fuel, mass, pressure, temperature, runwayInMeters, windInKnots
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = c.value(.schemaVersion, default: Self.currentSchemaVersion)
        units = Self.decodeUnits(from: c)
        map = c.value(.map, default: MapSettings())
        alerts = c.value(.alerts, default: AlertSettings())
        minima = c.value(.minima, default: PersonalMinima())
        planning = c.value(.planning, default: PlanningSettings())
        data = c.value(.data, default: DataSettings())
        devices = c.value(.devices, default: DeviceSettings())
        pilot = c.value(.pilot, default: PilotSettings())
        simulator = c.value(.simulator, default: SimulatorSettings())
        flags = c.value(.flags, default: AppFlags())
    }

    private static func decodeUnits(from container: KeyedDecodingContainer<CodingKeys>) -> UnitPreferences {
        var u = UnitPreferences()
        guard let c = try? container.nestedContainer(keyedBy: UnitKeys.self, forKey: .units) else { return u }
        u.distance = c.value(.distance, default: u.distance)
        u.speed = c.value(.speed, default: u.speed)
        u.altitude = c.value(.altitude, default: u.altitude)
        u.verticalSpeed = c.value(.verticalSpeed, default: u.verticalSpeed)
        u.fuel = c.value(.fuel, default: u.fuel)
        u.mass = c.value(.mass, default: u.mass)
        u.pressure = c.value(.pressure, default: u.pressure)
        u.temperature = c.value(.temperature, default: u.temperature)
        u.runwayInMeters = c.value(.runwayInMeters, default: u.runwayInMeters)
        u.windInKnots = c.value(.windInKnots, default: u.windInKnots)
        return u
    }

    /// Decodes settings from JSON, returning the defaults when the data is unreadable.
    static func decodeOrDefault(_ data: Data) -> AppSettings {
        (try? JSONDecoder().decode(AppSettings.self, from: data)) ?? AppSettings()
    }
}

// MARK: - Forgiving decoding helpers

extension KeyedDecodingContainer {
    /// The decoded value for `key`, or `defaultValue` when the key is missing, null or of
    /// the wrong type / unknown enum case.
    nonisolated func value<T: Decodable>(_ key: Key, default defaultValue: T) -> T {
        guard let decoded = try? decodeIfPresent(T.self, forKey: key) else { return defaultValue }
        return decoded
    }

    /// Like `value(_:default:)` for optional properties: a missing key yields
    /// `defaultValue`, an explicit null yields nil.
    nonisolated func optionalValue<T: Decodable>(_ key: Key, default defaultValue: T?) -> T? {
        guard contains(key) else { return defaultValue }
        if (try? decodeNil(forKey: key)) == true { return nil }
        return (try? decode(T.self, forKey: key)) ?? defaultValue
    }

    /// A set of string-backed enum values; unknown raw values are skipped instead of
    /// failing the whole set.
    nonisolated func rawValueSet<E>(_ key: Key, default defaultValue: Set<E>) -> Set<E>
    where E: RawRepresentable & Hashable, E.RawValue == String {
        guard let raw = try? decodeIfPresent([String].self, forKey: key) else { return defaultValue }
        return Set(raw.compactMap(E.init(rawValue:)))
    }
}
