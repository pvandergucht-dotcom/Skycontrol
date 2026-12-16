import Foundation
import SkyCore

/// Turns detected flight-phase events (and the recorded track) into SkyCore logbook entries.
///
/// * Departure / arrival: ICAO code (or name) of the nearest aerodrome within
///   `airportSearchRadiusNM` of the first take-off / last landing, else the position in ICAO
///   notation (`5054N00429E`).
/// * Times: off-block, take-off (first), landing (last), on-block; missing block times fall
///   back to the take-off / landing times.
/// * Night time: the period is sampled every `nightSampleSeconds` and each slice counts as
///   night when `SunCalculator.isNight` (sun more than 6° below the horizon, the EASA
///   definition) at the slice's mid time and position (interpolated from the track, or between
///   departure and arrival without one). By default the block period is used, matching the
///   EASA notion of flight time for aeroplanes (first movement for take-off → coming to rest);
///   choose `.airborne` if your logbook practice differs.
/// * Landings: every `landing` event (touch-and-goes included), split by day/night at the
///   landing time and place.
public struct NavLogbookBuilder: Sendable {
    public enum NightTimeBasis: String, Codable, Sendable {
        /// Off-block → on-block.
        case block
        /// Take-off → landing.
        case airborne
    }

    public struct Options: Codable, Hashable, Sendable {
        public var airportSearchRadiusNM: Double = 3
        public var nightTimeBasis: NightTimeBasis = .block
        public var nightSampleSeconds: Double = 30
        public var pilotInCommandName: String = "SELF"
        public var function: PilotFunction = .pilotInCommand

        public init(airportSearchRadiusNM: Double = 3, nightTimeBasis: NightTimeBasis = .block, nightSampleSeconds: Double = 30,
                    pilotInCommandName: String = "SELF", function: PilotFunction = .pilotInCommand) {
            self.airportSearchRadiusNM = airportSearchRadiusNM
            self.nightTimeBasis = nightTimeBasis
            self.nightSampleSeconds = nightSampleSeconds
            self.pilotInCommandName = pilotInCommandName
            self.function = function
        }

        /// Lenient decoding: missing or malformed keys fall back to the defaults.
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Options()
            airportSearchRadiusNM = c.navValue(.airportSearchRadiusNM, default: d.airportSearchRadiusNM)
            nightTimeBasis = c.navValue(.nightTimeBasis, default: d.nightTimeBasis)
            nightSampleSeconds = c.navValue(.nightSampleSeconds, default: d.nightSampleSeconds)
            pilotInCommandName = c.navValue(.pilotInCommandName, default: d.pilotInCommandName)
            function = c.navValue(.function, default: d.function)
        }
    }

    public var airports: [Airport]
    public var options: Options

    public init(airports: [Airport], options: Options = .init()) {
        self.airports = airports
        self.options = options
    }

    /// ICAO code (or name) of the nearest aerodrome within the search radius, else the
    /// position in ICAO notation.
    public func placeName(near coordinate: Coordinate) -> String {
        var best: (airport: Airport, distance: Double)?
        for a in airports where a.coordinate.isValid {
            let d = Geodesy.distanceNM(coordinate, a.coordinate)
            if d <= options.airportSearchRadiusNM, best.map({ d < $0.distance }) ?? true { best = (a, d) }
        }
        if let a = best?.airport { return a.icao ?? a.name }
        return CoordinateFormat.icaoMinutes(coordinate)
    }

    /// Splits the events into flights (block-off … block-on) and builds one entry per flight
    /// that contains at least one take-off or touch-and-go.
    public func entries(from events: [FlightPhaseDetector.Event], track: RecordedTrack? = nil,
                        aircraft: AircraftProfile? = nil) -> [LogbookEntry] {
        var flights: [[FlightPhaseDetector.Event]] = []
        var current: [FlightPhaseDetector.Event] = []
        for e in events.sorted(by: { $0.time < $1.time }) {
            if e.kind == .blockOff, current.contains(where: { $0.kind != .blockOff }) {
                flights.append(current)
                current = []
            }
            current.append(e)
            if e.kind == .blockOn {
                flights.append(current)
                current = []
            }
        }
        if !current.isEmpty { flights.append(current) }
        return flights.compactMap { entry(for: $0, track: track, aircraft: aircraft) }
    }

    /// One entry from the events of a single flight; nil when there was no take-off.
    public func entry(for events: [FlightPhaseDetector.Event], track: RecordedTrack? = nil,
                      aircraft: AircraftProfile? = nil) -> LogbookEntry? {
        let sorted = events.sorted { $0.time < $1.time }
        guard let firstTakeoff = sorted.first(where: { $0.kind == .takeoff || $0.kind == .touchAndGo }) else { return nil }
        let offBlock = sorted.first { $0.kind == .blockOff }
        let landings = sorted.filter { $0.kind == .landing }
        let lastLanding = landings.last
        let onBlock = sorted.last { $0.kind == .blockOn }
        let touchAndGoes = sorted.filter { $0.kind == .touchAndGo }.count

        let departureEvent = firstTakeoff
        let arrivalEvent = lastLanding ?? onBlock
        let departure = placeName(near: departureEvent.coordinate)
        let arrival = arrivalEvent.map { placeName(near: $0.coordinate) } ?? ""

        var dayLandings = 0, nightLandings = 0
        for l in landings {
            if SunCalculator.isNight(at: l.time, coordinate: l.coordinate) { nightLandings += 1 } else { dayLandings += 1 }
        }

        let start: Date, end: Date?
        switch options.nightTimeBasis {
        case .block:
            start = offBlock?.time ?? firstTakeoff.time
            end = onBlock?.time ?? lastLanding?.time ?? track?.endedAt
        case .airborne:
            start = firstTakeoff.time
            end = lastLanding?.time ?? track?.endedAt
        }
        var night: TimeInterval = 0
        if let end, end > start {
            night = nightSeconds(from: start, to: end, track: track, departure: (offBlock ?? departureEvent).coordinate,
                                 arrival: arrivalEvent?.coordinate ?? departureEvent.coordinate)
        }

        var remarks = "Auto-logged"
        if touchAndGoes > 0 { remarks += " · \(touchAndGoes) touch-and-go" + (touchAndGoes == 1 ? "" : "es") }
        if lastLanding == nil { remarks += " · no landing detected" }

        return LogbookEntry(date: offBlock?.time ?? firstTakeoff.time,
                            aircraftRegistration: aircraft?.registration ?? "",
                            aircraftType: aircraft?.icaoType ?? "",
                            departure: departure, arrival: arrival,
                            offBlock: offBlock?.time ?? firstTakeoff.time,
                            takeoff: firstTakeoff.time, landing: lastLanding?.time,
                            onBlock: onBlock?.time ?? lastLanding?.time,
                            nightTimeSeconds: night, landingsDay: dayLandings, landingsNight: nightLandings,
                            pilotInCommandName: options.pilotInCommandName, function: options.function,
                            remarks: remarks, trackID: track?.id, isAutoGenerated: true)
    }

    /// Night time between two instants, sampled along the track.
    public func nightSeconds(from start: Date, to end: Date, track: RecordedTrack?, departure: Coordinate,
                             arrival: Coordinate) -> TimeInterval {
        let total = end.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        let step = max(1, NavMath.finite(options.nightSampleSeconds) ?? 30)
        let n = min(100_000, max(1, Int((total / step).rounded(.up))))
        let points = (track?.points ?? []).filter { $0.coordinate.isValid }.sorted { $0.timestamp < $1.timestamp }
        var night: TimeInterval = 0
        for i in 0..<n {
            let t0 = Double(i) * total / Double(n)
            let t1 = Double(i + 1) * total / Double(n)
            let mid = start.addingTimeInterval((t0 + t1) / 2)
            let position = Self.position(at: mid, in: points)
                ?? Geodesy.interpolate(departure, arrival, fraction: ((t0 + t1) / 2) / total)
            if SunCalculator.isNight(at: mid, coordinate: position) { night += t1 - t0 }
        }
        return night
    }

    /// Track position at `time` (clamped to the track's ends), nil without points.
    static func position(at time: Date, in points: [PositionFix]) -> Coordinate? {
        guard let first = points.first, let last = points.last else { return nil }
        if time <= first.timestamp { return first.coordinate }
        if time >= last.timestamp { return last.coordinate }
        var lo = 0, hi = points.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if points[mid].timestamp <= time { lo = mid } else { hi = mid }
        }
        let a = points[lo], b = points[hi]
        let span = b.timestamp.timeIntervalSince(a.timestamp)
        let f = span > 0 ? time.timeIntervalSince(a.timestamp) / span : 0
        return Geodesy.interpolate(a.coordinate, b.coordinate, fraction: f)
    }
}
