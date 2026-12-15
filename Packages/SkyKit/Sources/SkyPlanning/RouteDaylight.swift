import Foundation
import SkyCore

/// Sunrise/sunset/civil twilight at departure and destination for the planned
/// times, with warnings for flight in EASA night.
///
/// EASA night (SERA / Part-NCO) is the period between the end of evening civil
/// twilight and the beginning of morning civil twilight (sun centre more than 6°
/// below the horizon). Flying VFR at night requires a night rating and complies
/// with SERA.5005(c) / national rules — SkyControl only warns.
public struct RouteDaylightReport: Codable, Hashable, Sendable {
    /// Sun information at one end of the route.
    public struct Endpoint: Codable, Hashable, Sendable {
        public var label: String
        public var coordinate: Coordinate
        /// ETD (departure) or ETA (destination).
        public var time: Date
        public var civilDawn: Date?
        public var sunrise: Date?
        public var sunset: Date?
        public var civilDusk: Date?
        /// EASA night at `time`.
        public var isNight: Bool

        public init(label: String, coordinate: Coordinate, time: Date) {
            self.label = label
            self.coordinate = coordinate
            self.time = time
            let sun = SunCalculator.sunTimes(on: time, at: coordinate)
            civilDawn = sun.civilDawn
            sunrise = sun.sunrise
            sunset = sun.sunset
            civilDusk = sun.civilDusk
            isNight = SunCalculator.isNight(at: time, coordinate: coordinate)
        }

        /// Minutes from `time` until sunset (negative once the sun has set).
        public var minutesBeforeSunset: Double? { sunset.map { $0.timeIntervalSince(time) / 60 } }
        /// Minutes from `time` until the end of civil twilight (negative = night).
        public var minutesBeforeCivilDusk: Double? { civilDusk.map { $0.timeIntervalSince(time) / 60 } }
        /// Minutes since the beginning of civil twilight (negative = still night).
        public var minutesAfterCivilDawn: Double? { civilDawn.map { time.timeIntervalSince($0) / 60 } }
        /// Minutes since sunrise (negative = before sunrise).
        public var minutesAfterSunrise: Double? { sunrise.map { time.timeIntervalSince($0) / 60 } }

        /// "Sunrise 07:43Z · Sunset 15:39Z · Civil dusk 16:20Z".
        public var summary: String {
            func t(_ d: Date?) -> String { d.map { PlanningFormat.utcTime($0) + "Z" } ?? "—" }
            return "Civil dawn \(t(civilDawn)) · Sunrise \(t(sunrise)) · Sunset \(t(sunset)) · Civil dusk \(t(civilDusk))"
        }
    }

    public struct Finding: Codable, Hashable, Sendable, Identifiable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case departureBeforeCivilDawn, departureBeforeSunrise, departureAfterSunset, departureAfterCivilDusk
            case arrivalAfterSunset, arrivalAfterCivilDusk, arrivalBeforeCivilDawn, smallDaylightMargin
        }

        public var id: String { kind.rawValue }
        public var kind: Kind
        public var severity: PlanningCheck.Severity
        /// Minutes of the relevant difference (always positive).
        public var minutes: Double
        public var message: String

        public init(kind: Kind, severity: PlanningCheck.Severity, minutes: Double, message: String) {
            self.kind = kind
            self.severity = severity
            self.minutes = minutes
            self.message = message
        }
    }

    public var departure: Endpoint
    public var destination: Endpoint
    public var findings: [Finding]

    public init(departure: Endpoint, destination: Endpoint, findings: [Finding]) {
        self.departure = departure
        self.destination = destination
        self.findings = findings
    }

    /// Departure or arrival in EASA night.
    public var involvesNight: Bool { departure.isNight || destination.isNight }

    /// Builds the report.
    /// - Parameter marginMinutes: arrivals closer than this to sunset produce an info finding.
    public static func make(departure: Coordinate, departureLabel: String = "DEP", departureTime: Date,
                            destination: Coordinate, destinationLabel: String = "DEST", arrivalTime: Date,
                            marginMinutes: Double = 30) -> RouteDaylightReport {
        let dep = Endpoint(label: departureLabel, coordinate: departure, time: departureTime)
        let arr = Endpoint(label: destinationLabel, coordinate: destination, time: arrivalTime)
        var findings: [Finding] = []
        func m(_ v: Double) -> String { "\(PlanningFormat.int(abs(v))) min" }

        // Departure.
        let depSun = SunCalculator.sunTimes(on: departureTime, at: departure)
        let depMorning = departureTime < depSun.solarNoon
        if dep.isNight {
            if depMorning {
                let mins = -(dep.minutesAfterCivilDawn ?? 0)
                findings.append(Finding(kind: .departureBeforeCivilDawn, severity: .warning, minutes: max(0, mins),
                                        message: "Departure \(PlanningFormat.utcTime(departureTime))Z at \(departureLabel) is in EASA night, \(m(mins)) before civil dawn."))
            } else {
                let mins = -(dep.minutesBeforeCivilDusk ?? 0)
                findings.append(Finding(kind: .departureAfterCivilDusk, severity: .warning, minutes: max(0, mins),
                                        message: "Departure \(PlanningFormat.utcTime(departureTime))Z at \(departureLabel) is in EASA night, \(m(mins)) after civil dusk."))
            }
        } else if depMorning, let after = dep.minutesAfterSunrise, after < 0 {
            findings.append(Finding(kind: .departureBeforeSunrise, severity: .caution, minutes: -after,
                                    message: "Departure \(PlanningFormat.utcTime(departureTime))Z at \(departureLabel) is \(m(after)) before sunrise (civil twilight)."))
        } else if !depMorning, let before = dep.minutesBeforeSunset, before < 0 {
            findings.append(Finding(kind: .departureAfterSunset, severity: .caution, minutes: -before,
                                    message: "Departure \(PlanningFormat.utcTime(departureTime))Z at \(departureLabel) is \(m(before)) after sunset (civil twilight)."))
        }

        // Arrival.
        let arrSun = SunCalculator.sunTimes(on: arrivalTime, at: destination)
        let arrMorning = arrivalTime < arrSun.solarNoon
        if arr.isNight {
            if arrMorning {
                let mins = -(arr.minutesAfterCivilDawn ?? 0)
                findings.append(Finding(kind: .arrivalBeforeCivilDawn, severity: .warning, minutes: max(0, mins),
                                        message: "Arrival \(PlanningFormat.utcTime(arrivalTime))Z at \(destinationLabel) is in EASA night, \(m(mins)) before civil dawn."))
            } else {
                let mins = -(arr.minutesBeforeCivilDusk ?? 0)
                findings.append(Finding(kind: .arrivalAfterCivilDusk, severity: .warning, minutes: max(0, mins),
                                        message: "Arrival \(PlanningFormat.utcTime(arrivalTime))Z at \(destinationLabel) is in EASA night, \(m(mins)) after civil dusk (end of civil twilight)."))
            }
        } else if !arrMorning, let before = arr.minutesBeforeSunset {
            if before < 0 {
                findings.append(Finding(kind: .arrivalAfterSunset, severity: .caution, minutes: -before,
                                        message: "Arrival \(PlanningFormat.utcTime(arrivalTime))Z at \(destinationLabel) is \(m(before)) after sunset; civil dusk in \(m(arr.minutesBeforeCivilDusk ?? 0))."))
            } else if before < max(0, marginMinutes) {
                findings.append(Finding(kind: .smallDaylightMargin, severity: .info, minutes: before,
                                        message: "Arrival \(PlanningFormat.utcTime(arrivalTime))Z at \(destinationLabel) is only \(m(before)) before sunset."))
            }
        }
        return RouteDaylightReport(departure: dep, destination: arr, findings: findings)
    }

    /// Builds the report from a route and its nav log (ETD = take-off, ETA = landing).
    public static func make(route: Route, navLog: NavLog, marginMinutes: Double = 30) -> RouteDaylightReport? {
        guard let dep = route.departure else { return nil }
        let dest = route.destination ?? dep
        return make(departure: dep.coordinate, departureLabel: dep.label, departureTime: navLog.departureTime,
                    destination: dest.coordinate, destinationLabel: dest.label, arrivalTime: navLog.arrivalTime,
                    marginMinutes: marginMinutes)
    }
}
