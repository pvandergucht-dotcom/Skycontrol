import Foundation
import SkyCore

/// Encodes ownship positions as NMEA sentences (simulator / tests).
public enum NMEAPositionEncoder {
    /// `$GPRMC` for a fix (status A, mode A).
    public static func rmc(_ fix: PositionFix, talker: String = "GP") -> String {
        let (time, date) = timeAndDate(fix.timestamp)
        return NMEASentence.line(address: "\(talker)RMC", fields: [
            time, "A",
            latitude(fix.coordinate.latitude), fix.coordinate.latitude >= 0 ? "N" : "S",
            longitude(fix.coordinate.longitude), fix.coordinate.longitude >= 0 ? "E" : "W",
            fix.groundSpeedKt.map { String(format: "%.1f", max(0, min(9999, $0))) } ?? "",
            fix.trackTrue.map { String(format: "%.1f", Geodesy.normalize($0)) } ?? "",
            date, "", "", "A",
        ])
    }

    /// `$GPGGA` for a fix (quality 1). Satellites and HDOP are nominal placeholders.
    public static func gga(_ fix: PositionFix, talker: String = "GP", satellites: Int = 8, hdop: Double = 1.0) -> String {
        let (time, _) = timeAndDate(fix.timestamp)
        return NMEASentence.line(address: "\(talker)GGA", fields: [
            time,
            latitude(fix.coordinate.latitude), fix.coordinate.latitude >= 0 ? "N" : "S",
            longitude(fix.coordinate.longitude), fix.coordinate.longitude >= 0 ? "E" : "W",
            "1", String(format: "%02d", max(0, min(99, satellites))), String(format: "%.1f", max(0, min(99, hdop))),
            fix.altitudeFt.map { String(format: "%.1f", UnitConversion.feetToMeters(max(-9999, min(99_999, $0)))) } ?? "",
            "M", "", "M", "", "",
        ])
    }

    static func latitude(_ v: Double) -> String { degreesMinutes(v, degreeDigits: 2) }
    static func longitude(_ v: Double) -> String { degreesMinutes(v, degreeDigits: 3) }

    private static func degreesMinutes(_ value: Double, degreeDigits: Int) -> String {
        guard value.isFinite else { return "" }
        let a = min(abs(value), degreeDigits == 2 ? 90 : 180)
        var degrees = Int(a)
        var minutes = ((a - Double(degrees)) * 60 * 10_000).rounded() / 10_000
        if minutes >= 60 { minutes -= 60; degrees += 1 }
        return String(format: degreeDigits == 2 ? "%02d%07.4f" : "%03d%07.4f", degrees, minutes)
    }

    private static func timeAndDate(_ date: Date) -> (String, String) {
        let t = date.timeIntervalSince1970
        guard t.isFinite else { return ("", "") }
        let dayStart = (t / 86_400).rounded(.down) * 86_400
        let tod = t - dayStart
        let h = Int(tod / 3600), m = Int(tod.truncatingRemainder(dividingBy: 3600) / 60)
        let s = tod.truncatingRemainder(dividingBy: 60)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
        let c = calendar.dateComponents([.day, .month, .year], from: date)
        let dateText = String(format: "%02d%02d%02d", c.day ?? 1, c.month ?? 1, (c.year ?? 2000) % 100)
        return (String(format: "%02d%02d%05.2f", h, m, s), dateText)
    }
}

/// Synthetic traffic for the app's simulator mode, demos and tests. Intruders fly
/// straight (or constant-rate turns) from a start state; the simulation produces
/// `TrafficTarget`s directly or encoded GDL 90 datagrams / FLARM sentences that can be
/// injected into the normal decoding path.
public struct TrafficSimulation: Hashable, Sendable {
    /// One simulated aircraft.
    public struct Intruder: Identifiable, Hashable, Sendable {
        public var id: TrafficTargetID
        public var callsign: String
        public var category: TrafficAircraftCategory
        /// `.flarm` intruders are emitted as PFLAA sentences, all others as GDL 90 traffic reports.
        public var source: TrafficSource
        public var start: Coordinate
        /// Altitude at the start time, ft (used as both pressure and GPS altitude).
        public var altitudeFt: Double
        public var trackTrue: Double
        public var groundSpeedKt: Double
        public var verticalSpeedFpm: Double
        /// Degrees per second, positive = right turn.
        public var turnRateDegreesPerSecond: Double

        public init(id: TrafficTargetID, callsign: String = "", category: TrafficAircraftCategory = .light,
                    source: TrafficSource = .adsb, start: Coordinate, altitudeFt: Double, trackTrue: Double,
                    groundSpeedKt: Double, verticalSpeedFpm: Double = 0, turnRateDegreesPerSecond: Double = 0) {
            self.id = id
            self.callsign = callsign
            self.category = category
            self.source = source
            self.start = start
            self.altitudeFt = altitudeFt
            self.trackTrue = Geodesy.normalize(trackTrue)
            self.groundSpeedKt = max(0, groundSpeedKt)
            self.verticalSpeedFpm = verticalSpeedFpm
            self.turnRateDegreesPerSecond = turnRateDegreesPerSecond
        }

        /// Position, altitude and track after `elapsed` seconds (negative = before start).
        public func state(after elapsed: TimeInterval) -> (coordinate: Coordinate, altitudeFt: Double, trackTrue: Double) {
            let v = groundSpeedKt / 3600 // NM per second
            let omega = Geodesy.rad(turnRateDegreesPerSecond)
            let theta0 = Geodesy.rad(trackTrue)
            let projection = LocalProjection(origin: start)
            let p: PlanePoint
            if abs(omega) < 1e-9 {
                p = PlanePoint(x: v * elapsed * sin(theta0), y: v * elapsed * cos(theta0))
            } else {
                let theta = theta0 + omega * elapsed
                p = PlanePoint(x: v / omega * (cos(theta0) - cos(theta)), y: v / omega * (sin(theta) - sin(theta0)))
            }
            return (projection.unproject(p), altitudeFt + verticalSpeedFpm * elapsed / 60,
                    Geodesy.normalize(trackTrue + turnRateDegreesPerSecond * elapsed))
        }
    }

    /// Ready-made encounter geometries around an ownship.
    public enum Encounter: String, CaseIterable, Sendable {
        /// Opposite direction, same altitude, 0.1 NM lateral offset.
        case headOn
        /// From the right, perpendicular, 200 ft above.
        case crossingFromRight
        /// From the left, perpendicular, same altitude.
        case crossingFromLeft
        /// Same track, 40 kt faster, from behind, 100 ft below.
        case overtaking
        /// Crossing ahead, climbing through ownship's altitude from 1000 ft below.
        case climbingThrough
        /// A FLARM glider thermalling 1 NM ahead at ownship altitude.
        case thermallingGlider
        /// Diverging: opposite direction, already passed, 1 NM to the side.
        case diverging
    }

    public var startTime: Date
    public var intruders: [Intruder]

    public init(startTime: Date, intruders: [Intruder] = []) {
        self.startTime = startTime
        self.intruders = intruders
    }

    /// Intruders as `TrafficTarget`s at `date`.
    public func targets(at date: Date) -> [TrafficTarget] {
        let elapsed = date.timeIntervalSince(startTime)
        return intruders.map { i in
            let s = i.state(after: elapsed)
            return TrafficTarget(id: i.id, callsign: i.callsign, source: i.source, coordinate: s.coordinate,
                                 pressureAltitudeFt: i.source == .flarm ? nil : s.altitudeFt,
                                 geometricAltitudeFt: s.altitudeFt, trackTrue: s.trackTrue,
                                 groundSpeedKt: i.groundSpeedKt, verticalSpeedFpm: i.verticalSpeedFpm,
                                 turnRateDegreesPerSecond: i.turnRateDegreesPerSecond == 0 ? nil : i.turnRateDegreesPerSecond,
                                 category: i.category, isAirborne: true, lastUpdate: date)
        }
    }

    /// GDL 90 messages a receiver would send at `date`: heartbeat, ownship report and
    /// geometric altitude (when `ownship` is given) and a traffic report per non-FLARM intruder.
    public func gdl90Messages(at date: Date, ownship: TrafficOwnship?) -> [GDL90Message] {
        var messages: [GDL90Message] = [.heartbeat(GDL90Heartbeat(date: date, gpsPositionValid: ownship != nil))]
        if let own = ownship {
            let report = GDL90TargetReport(addressType: .adsbICAO, address: own.address ?? 0,
                                           latitude: own.coordinate.latitude, longitude: own.coordinate.longitude,
                                           pressureAltitudeFt: (own.pressureAltitudeFt ?? own.geometricAltitudeFt)
                                               .map { TrafficMath.clampedInt($0, -1000, 101_350) },
                                           horizontalVelocityKt: own.groundSpeedKt.map { TrafficMath.clampedInt($0, 0, 4094) },
                                           verticalVelocityFpm: own.verticalSpeedFpm.map { TrafficMath.clampedInt($0, -32_640, 32_640) },
                                           trackDegrees: own.trackTrue, callsign: "OWNSHIP")
            messages.append(.ownshipReport(report))
            if let alt = own.geometricAltitudeFt {
                messages.append(.ownshipGeometricAltitude(GDL90OwnshipGeometricAltitude(
                    altitudeFt: TrafficMath.clampedInt(alt, -163_840, 163_835))))
            }
        }
        for target in targets(at: date) where target.source != .flarm {
            messages.append(.trafficReport(GDL90TargetReport(target: target)))
        }
        return messages
    }

    /// The GDL 90 messages at `date` framed into one datagram.
    public func gdl90Datagram(at date: Date, ownship: TrafficOwnship?) -> Data {
        GDL90Encoder.datagram(gdl90Messages(at: date, ownship: ownship))
    }

    /// FLARM sentences at `date`: optionally ownship RMC/GGA, one PFLAA per FLARM intruder and a
    /// PFLAU for the most threatening one (alarm level from SkyControl's CPA logic: alert →
    /// important, advisory → low).
    public func flarmSentences(at date: Date, ownship: TrafficOwnship, includeOwnshipPosition: Bool = true,
                               thresholds: TrafficAlertThresholds = .standard) -> [String] {
        var lines: [String] = []
        if includeOwnshipPosition {
            let fix = PositionFix(timestamp: date, coordinate: ownship.coordinate, altitudeFt: ownship.geometricAltitudeFt,
                                  groundSpeedKt: ownship.groundSpeedKt, trackTrue: ownship.trackTrue, source: .simulator)
            lines.append(NMEAPositionEncoder.rmc(fix))
            lines.append(NMEAPositionEncoder.gga(fix))
        }
        let projection = LocalProjection(origin: ownship.coordinate)
        var best: (level: TrafficAlertLevel, report: FLARMTrafficReport, distance: Double)?
        var count = 0
        for target in targets(at: date) where target.source == .flarm {
            count += 1
            let p = projection.project(target.coordinate)
            let relative = (target.geometricAltitudeFt ?? 0) - (ownship.geometricAltitudeFt ?? target.geometricAltitudeFt ?? 0)
            let cpa = TrafficCPACalculator.closestApproach(ownship: ownship, target: target, relativeAltitudeFt: relative, at: date)
            let level = thresholds.level(for: cpa, currentRelativeAltitudeFt: relative)
            let alarm: FLARMAlarmLevel = level == .alert ? .important : (level == .advisory ? .low : .none)
            let report = FLARMTrafficReport(
                alarmLevel: alarm, relativeNorthMeters: p.y * UnitConversion.metersPerNM,
                relativeEastMeters: p.x * UnitConversion.metersPerNM,
                relativeVerticalMeters: UnitConversion.feetToMeters(relative),
                idType: target.id.kind == .icao ? .icao : .flarm, id: target.id.address, trackTrue: target.trackTrue,
                groundSpeedMetersPerSecond: target.groundSpeedKt.map(UnitConversion.ktToMps),
                climbRateMetersPerSecond: target.verticalSpeedFpm.map(UnitConversion.fpmToMps),
                aircraftType: FLARMAircraftType(trafficCategory: target.category))
            lines.append(report.sentence)
            let distance = cpa.currentDistanceNM
            if best == nil || level > (best?.level ?? .none) || (level == best?.level && distance < (best?.distance ?? .infinity)) {
                best = (level, report, distance)
            }
        }
        var status = FLARMStatus(receivedDeviceCount: count)
        if let b = best {
            status.alarmLevel = b.report.alarmLevel
            status.alarmType = b.report.alarmLevel == .none ? .noAlarm : .aircraft
            if let bearing = b.report.bearingTrue {
                let track = ownship.trackTrue ?? 0
                status.relativeBearingDegrees = Geodesy.angleDifference(track, bearing)
            }
            status.relativeVerticalMeters = b.report.relativeVerticalMeters
            status.relativeDistanceMeters = b.distance * UnitConversion.metersPerNM
            status.targetID = b.report.id
        }
        lines.append(status.sentence)
        return lines
    }

    /// A single-intruder encounter that reaches its closest point `timeToCPASeconds` after
    /// `startTime`, relative to an ownship flying straight and level.
    public static func encounter(_ kind: Encounter, ownship: TrafficOwnship, startTime: Date,
                                 timeToCPASeconds: TimeInterval = 45, address: UInt32 = 0x44_A5B1) -> TrafficSimulation {
        let track = ownship.trackTrue ?? 0
        let ownSpeed = ownship.groundSpeedKt ?? 0
        let ownAltitude = ownship.geometricAltitudeFt ?? ownship.pressureAltitudeFt ?? 2000
        let meeting = Geodesy.destination(from: ownship.coordinate, bearing: track,
                                          distanceNM: ownSpeed * timeToCPASeconds / 3600)
        func start(from point: Coordinate, track t: Double, speed: Double) -> Coordinate {
            Geodesy.destination(from: point, bearing: Geodesy.normalize(t + 180), distanceNM: speed * timeToCPASeconds / 3600)
        }
        let id = TrafficTargetID(kind: kind == .thermallingGlider ? .flarm : .icao, address: address)
        let intruder: Intruder
        switch kind {
        case .headOn:
            let t = track + 180, cpaPoint = Geodesy.destination(from: meeting, bearing: track + 90, distanceNM: 0.1)
            intruder = Intruder(id: id, callsign: "OOHON", start: start(from: cpaPoint, track: t, speed: 100),
                                altitudeFt: ownAltitude, trackTrue: t, groundSpeedKt: 100)
        case .crossingFromRight:
            let t = track - 90
            intruder = Intruder(id: id, callsign: "OOCRR", start: start(from: meeting, track: t, speed: 110),
                                altitudeFt: ownAltitude + 200, trackTrue: t, groundSpeedKt: 110)
        case .crossingFromLeft:
            let t = track + 90
            intruder = Intruder(id: id, callsign: "OOCRL", start: start(from: meeting, track: t, speed: 90),
                                altitudeFt: ownAltitude, trackTrue: t, groundSpeedKt: 90)
        case .overtaking:
            let speed = ownSpeed + 40
            intruder = Intruder(id: id, callsign: "OOOVT", start: start(from: meeting, track: track, speed: speed),
                                altitudeFt: ownAltitude - 100, trackTrue: track, groundSpeedKt: speed)
        case .climbingThrough:
            let t = track - 90
            intruder = Intruder(id: id, callsign: "OOCLB", start: start(from: meeting, track: t, speed: 95),
                                altitudeFt: ownAltitude - 1000 * timeToCPASeconds / 60, trackTrue: t, groundSpeedKt: 95,
                                verticalSpeedFpm: 1000)
        case .thermallingGlider:
            let centre = Geodesy.destination(from: ownship.coordinate, bearing: track, distanceNM: 1)
            let radius = 45.0 / 3600 / Geodesy.rad(12) // 45 kt at 12°/s
            intruder = Intruder(id: id, callsign: "", category: .glider, source: .flarm,
                                start: Geodesy.destination(from: centre, bearing: Geodesy.normalize(track - 90), distanceNM: radius),
                                altitudeFt: ownAltitude, trackTrue: track, groundSpeedKt: 45, verticalSpeedFpm: 300,
                                turnRateDegreesPerSecond: 12)
        case .diverging:
            let t = track + 180
            let side = Geodesy.destination(from: ownship.coordinate, bearing: track + 90, distanceNM: 1)
            intruder = Intruder(id: id, callsign: "OODIV", start: Geodesy.destination(from: side, bearing: t, distanceNM: 0.5),
                                altitudeFt: ownAltitude, trackTrue: t, groundSpeedKt: 100)
        }
        return TrafficSimulation(startTime: startTime, intruders: [intruder])
    }
}
