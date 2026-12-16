import Foundation
import SkyCore

/// Suggests which frequency to use now, in order of relevance:
/// 1. the unit of each airspace you are in (controlled / restrictive first, then the most
///    local — lowest ceiling),
/// 2. airspace you are about to enter (`.entering` airspace alerts only — passing close by or
///    just above/below is not an entry), soonest first,
/// 3. the nearest aerodrome's frequency,
/// 4. flight information (e.g. Brussels Information) — from a FIS-sector airspace containing
///    the position, the supplied FIS units (sector containing the position, else one without a
///    sector), the "information" frequency of the FIR containing the position, else the nearest
///    FIS sector,
/// 5. 121.500 (emergency / guard).
///
/// Duplicate frequencies are listed once (at their most relevant position). The advisor does
/// not know who is actually on watch — always check the AIP / VAC and the current ATIS.
public struct RadioAdvisor: Sendable {
    /// A flight information service with an optional area (sector polygon).
    public struct FISUnit: Codable, Hashable, Sendable {
        public var name: String
        public var frequency: Frequency
        /// Closed ring; nil = applies everywhere (used when no sector contains the position).
        public var area: [Coordinate]?

        public init(name: String, frequency: Frequency, area: [Coordinate]? = nil) {
            self.name = name
            self.frequency = frequency
            self.area = area
        }
    }

    /// One frequency to consider, with the reason.
    public struct Suggestion: Identifiable, Hashable, Sendable {
        public enum Reason: Hashable, Sendable {
            case insideAirspace(airspaceID: String, name: String, controlled: Bool)
            case enteringAirspace(airspaceID: String, name: String, timeToEntrySeconds: TimeInterval)
            case nearestAerodrome(airportID: String, ident: String, distanceNM: Double)
            case flightInformation(name: String)
            case emergency
        }

        public var frequency: Frequency
        public var reason: Reason
        /// Call-sign / unit, e.g. "Antwerpen Tower".
        public var title: String
        /// Why, e.g. "Inside ANTWERPEN CTR (D)".
        public var detail: String

        public init(frequency: Frequency, reason: Reason, title: String, detail: String) {
            self.frequency = frequency
            self.reason = reason
            self.title = title
            self.detail = detail
        }

        public var id: String { "\(frequency.formatted)-\(title)" }
        /// "119.705".
        public var frequencyText: String { frequency.formatted }
        /// True for the airspace currently occupied or about to be entered.
        public var isAirspaceUnit: Bool {
            switch reason {
            case .insideAirspace, .enteringAirspace: true
            default: false
            }
        }
    }

    public struct Configuration: Codable, Hashable, Sendable {
        /// Aerodromes further away than this are not suggested.
        public var nearestAerodromeMaximumDistanceNM: Double = 25
        public var includeEmergencyFrequency: Bool = true
        /// Look-ahead for "about to enter" when no alerts are supplied.
        public var lookAheadMinutes: Double = 5
        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Configuration()
            nearestAerodromeMaximumDistanceNM = c.navValue(.nearestAerodromeMaximumDistanceNM,
                                                           default: d.nearestAerodromeMaximumDistanceNM)
            includeEmergencyFrequency = c.navValue(.includeEmergencyFrequency, default: d.includeEmergencyFrequency)
            lookAheadMinutes = c.navValue(.lookAheadMinutes, default: d.lookAheadMinutes)
        }
    }

    public var configuration: Configuration
    /// Flight information services (supply them from the data set; none are built in).
    public var fisUnits: [FISUnit]

    /// 121.500 MHz.
    public static let emergencyFrequency = Frequency(mhz: 121.5, type: .emergency, name: "Emergency / Guard")

    public init(configuration: Configuration = .init(), fisUnits: [FISUnit] = []) {
        self.configuration = configuration
        self.fisUnits = fisUnits
    }

    /// Ordered suggestions.
    /// - Parameter upcomingAlerts: alerts from `AirspaceAlertEngine` / `AirspaceAlertMonitor`.
    ///   When nil, a default engine (look-ahead `lookAheadMinutes`, every airspace type with a
    ///   frequency) predicts the airspaces ahead.
    public func suggestions(for state: NavAircraftState, airspaces: [Airspace], airports: [Airport],
                            upcomingAlerts: [AirspaceAlert]? = nil, qnhHPa: Double? = nil,
                            elevationProvider: (any ElevationProvider)? = nil) -> [Suggestion] {
        let p = state.position
        guard p.isValid else { return configuration.includeEmergencyFrequency ? [emergency()] : [] }
        var result: [Suggestion] = []
        var used = Set<Int>()
        func add(_ s: Suggestion) {
            let key = Int((s.frequency.mhz * 1000).rounded())
            guard !used.contains(key) else { return }
            used.insert(key)
            result.append(s)
        }
        let ground = NavMath.finite(elevationProvider?.elevationFt(at: p))

        // 1. Inside.
        let inside = airspaces.filter { a in
            guard !AirspaceAlertConfiguration.neverAlertTypes.contains(a.type), a.contains(p) else { return false }
            guard let alt = state.altitudeFt else { return true }
            return a.verticalBand.contains(altitudeFt: alt, groundElevationFt: ground, qnh: qnhHPa)
        }
        let insideIDs = Set(inside.map(\.id))
        let sortedInside = inside.sorted { a, b in
            let ca = Self.isControlled(a), cb = Self.isControlled(b)
            if ca != cb { return ca }
            let ua = a.upper.altitudeFt(groundElevationFt: ground, qnh: qnhHPa)
            let ub = b.upper.altitudeFt(groundElevationFt: ground, qnh: qnhHPa)
            if ua != ub { return ua < ub }
            return a.name < b.name
        }
        for a in sortedInside {
            guard let f = Self.primaryFrequency(of: a) else { continue }
            add(Suggestion(frequency: f, reason: .insideAirspace(airspaceID: a.id, name: a.name, controlled: Self.isControlled(a)),
                           title: f.name ?? a.name, detail: "Inside \(a.title)"))
        }

        // 2. About to enter.
        let alerts: [AirspaceAlert]
        if let upcomingAlerts {
            alerts = upcomingAlerts
        } else {
            var config = AirspaceAlertConfiguration()
            config.cautionLookAheadMinutes = configuration.lookAheadMinutes
            config.warningLookAheadMinutes = min(config.warningLookAheadMinutes, configuration.lookAheadMinutes)
            config.alertTypes = Set(AirspaceType.allCases)
            config.alertClasses = Set(AirspaceClass.allCases)
            config.qnhHPa = qnhHPa
            config.lateralBufferNM = 0
            let engine = AirspaceAlertEngine(configuration: config, elevationProvider: elevationProvider)
            alerts = engine.evaluate(state, airspaces: airspaces.filter { !$0.frequencies.isEmpty })
        }
        let upcoming = alerts
            .filter { $0.kind == .entering && !insideIDs.contains($0.id) && $0.timeToEntrySeconds > 0 }
            .sorted { $0.timeToEntrySeconds != $1.timeToEntrySeconds
                ? $0.timeToEntrySeconds < $1.timeToEntrySeconds : $0.airspace.id < $1.airspace.id }
        for alert in upcoming {
            guard let f = Self.primaryFrequency(of: alert.airspace) else { continue }
            add(Suggestion(frequency: f,
                           reason: .enteringAirspace(airspaceID: alert.airspace.id, name: alert.airspace.name,
                                                     timeToEntrySeconds: alert.timeToEntrySeconds),
                           title: f.name ?? alert.airspace.name,
                           detail: "Entering \(alert.airspace.title) in \(NavText.ete(alert.timeToEntrySeconds))"))
        }

        // 3. Nearest aerodrome.
        var nearest: (airport: Airport, distance: Double, frequency: Frequency)?
        for airport in airports where airport.type != .closed && airport.coordinate.isValid {
            guard let f = airport.primaryFrequency else { continue }
            let d = Geodesy.distanceNM(p, airport.coordinate)
            guard d <= configuration.nearestAerodromeMaximumDistanceNM else { continue }
            if nearest.map({ d < $0.distance }) ?? true { nearest = (airport, d, f) }
        }
        if let n = nearest {
            add(Suggestion(frequency: n.frequency,
                           reason: .nearestAerodrome(airportID: n.airport.id, ident: n.airport.displayIdent, distanceNM: n.distance),
                           title: n.frequency.name ?? "\(n.airport.name) \(n.frequency.type.rawValue)",
                           detail: "Nearest aerodrome \(n.airport.displayIdent) \(n.airport.name), \(NavText.nm(n.distance))"))
        }

        // 4. Flight information.
        if let fis = flightInformation(at: p, airspaces: airspaces) {
            add(Suggestion(frequency: fis.frequency, reason: .flightInformation(name: fis.name), title: fis.name,
                           detail: "Flight information service"))
        }

        // 5. Guard.
        if configuration.includeEmergencyFrequency { add(emergency()) }
        return result
    }

    private func emergency() -> Suggestion {
        Suggestion(frequency: Self.emergencyFrequency, reason: .emergency, title: "Emergency / Guard",
                   detail: "International distress frequency")
    }

    private func flightInformation(at p: Coordinate, airspaces: [Airspace]) -> (name: String, frequency: Frequency)? {
        for a in airspaces where a.type == .fisSector && a.contains(p) {
            if let f = a.frequencies.first(where: { $0.type == .information }) ?? a.frequencies.first {
                return (f.name ?? a.name, f)
            }
        }
        if let unit = fisUnits.first(where: { u in u.area.map { $0.count >= 3 && PolygonMath.contains(p, ring: $0) } ?? false }) {
            return (unit.name, unit.frequency)
        }
        for a in airspaces where a.type == .fir && a.contains(p) {
            if let f = a.frequencies.first(where: { $0.type == .information }) { return (f.name ?? a.name, f) }
        }
        if let unit = fisUnits.first(where: { $0.area == nil }) { return (unit.name, unit.frequency) }
        // Nearest sector when outside all of them.
        var best: (unit: FISUnit, distance: Double)?
        for u in fisUnits {
            guard let ring = u.area, ring.count >= 3 else { continue }
            let d = PolygonMath.distanceToBoundaryNM(p, ring: ring)
            if best.map({ d < $0.distance }) ?? true { best = (u, d) }
        }
        return best.map { ($0.unit.name, $0.unit.frequency) }
    }

    /// Controlled (class A–D) or otherwise requiring permission.
    static func isControlled(_ a: Airspace) -> Bool {
        a.airspaceClass.requiresClearanceForVFR || a.requiresPermission
    }

    /// The frequency to call for an airspace, by type: tower for zones, approach/radar for
    /// terminal areas, else the first suitable one (never ATIS, ground or delivery).
    public static func primaryFrequency(of airspace: Airspace) -> Frequency? {
        let order: [FrequencyType]
        switch airspace.type {
        case .ctr, .militaryCTR, .atz, .matz:
            order = [.tower, .afis, .radio, .approach, .radar, .information, .unicom, .multicom]
        case .tma, .cta, .tmz, .rmz:
            order = [.approach, .radar, .departure, .tower, .information, .afis, .radio, .center]
        case .glidingSector:
            order = [.gliding, .radio, .information, .multicom]
        default:
            order = [.radar, .approach, .information, .tower, .afis, .radio, .center, .unicom, .multicom, .other]
        }
        for t in order { if let f = airspace.frequencies.first(where: { $0.type == t }) { return f } }
        let excluded: Set<FrequencyType> = [.atis, .volmet, .ground, .delivery, .apron]
        return airspace.frequencies.first { !excluded.contains($0.type) }
    }
}
