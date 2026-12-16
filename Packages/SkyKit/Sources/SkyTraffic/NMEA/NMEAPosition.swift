import Foundation
import SkyCore

/// NMEA latitude/longitude/time field parsing (internal).
enum NMEAFieldParser {
    /// `ddmm.mmmm` (latitude, `degreeDigits` 2) or `dddmm.mmmm` (longitude, 3) plus hemisphere.
    static func angle(_ value: String?, hemisphere: String?, isLatitude: Bool) -> Double? {
        guard let value, let hemisphere, let raw = Double(value), raw.isFinite, raw >= 0 else { return nil }
        let degrees = (raw / 100).rounded(.down)
        let minutes = raw - degrees * 100
        guard minutes < 60 else { return nil }
        var result = degrees + minutes / 60
        switch hemisphere.uppercased() {
        case "N" where isLatitude, "E" where !isLatitude: break
        case "S" where isLatitude, "W" where !isLatitude: result = -result
        default: return nil
        }
        guard abs(result) <= (isLatitude ? 90 : 180) else { return nil }
        return result
    }

    static func coordinate(_ s: NMEASentence, latitudeField: Int) -> Coordinate? {
        guard let lat = angle(s.field(latitudeField), hemisphere: s.field(latitudeField + 1), isLatitude: true),
              let lon = angle(s.field(latitudeField + 2), hemisphere: s.field(latitudeField + 3), isLatitude: false)
        else { return nil }
        return Coordinate(latitude: lat, longitude: lon)
    }

    /// `hhmmss.sss` → seconds since 0000Z.
    static func timeOfDay(_ value: String?) -> Double? {
        guard let value, value.count >= 6, let raw = Double(value), raw.isFinite, raw >= 0 else { return nil }
        let hours = (raw / 10_000).rounded(.down)
        let minutes = ((raw - hours * 10_000) / 100).rounded(.down)
        let seconds = raw - hours * 10_000 - minutes * 100
        guard hours < 24, minutes < 60, seconds < 61 else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }
}

/// A calendar date from an NMEA `ddmmyy` field.
public struct NMEADate: Hashable, Sendable {
    public var day: Int
    public var month: Int
    /// Four-digit year (two-digit years 80–99 → 19xx, 00–79 → 20xx).
    public var year: Int

    public init(day: Int, month: Int, year: Int) {
        self.day = day
        self.month = month
        self.year = year
    }

    init?(field: String?) {
        guard let field, field.count == 6, field.allSatisfy(\.isNumber),
              let value = Int(field) else { return nil }
        let d = value / 10_000, m = (value / 100) % 100, yy = value % 100
        guard (1...31).contains(d), (1...12).contains(m) else { return nil }
        self.init(day: d, month: m, year: yy >= 80 ? 1900 + yy : 2000 + yy)
    }
}

/// `$xxRMC` — recommended minimum specific GNSS data.
public struct NMEARMC: Hashable, Sendable {
    public var talkerID: String?
    /// UTC time of the fix, seconds since 0000Z.
    public var timeOfDaySeconds: Double?
    /// Status "A" (valid). "V" means navigation receiver warning — do not use the position.
    public var isValid: Bool
    public var coordinate: Coordinate?
    public var groundSpeedKt: Double?
    /// Course over ground, degrees true.
    public var trackTrue: Double?
    public var date: NMEADate?
    /// Magnetic variation reported by the receiver, degrees east positive.
    public var magneticVariation: Double?
    /// NMEA 2.3+ mode indicator ("A" autonomous, "D" differential, "E" estimated,
    /// "N" not valid, "S" simulator, …).
    public var modeIndicator: String?

    public init?(_ s: NMEASentence) {
        guard s.sentenceType == "RMC" else { return nil }
        talkerID = s.talkerID
        timeOfDaySeconds = NMEAFieldParser.timeOfDay(s.field(0))
        let mode = s.field(11)?.uppercased()
        modeIndicator = mode
        isValid = s.field(1)?.uppercased() == "A" && mode != "N"
        coordinate = NMEAFieldParser.coordinate(s, latitudeField: 2)
        groundSpeedKt = s.double(6).map { max(0, $0) }
        trackTrue = s.double(7).map(Geodesy.normalize)
        date = NMEADate(field: s.field(8))
        if let v = s.double(9) {
            magneticVariation = s.field(10)?.uppercased() == "W" ? -v : v
        } else {
            magneticVariation = nil
        }
    }

    /// UTC date and time of the fix when both fields are present.
    public var timestamp: Date? {
        guard let date, let tod = timeOfDaySeconds else { return nil }
        return TrafficTime.utcDate(year: date.year, month: date.month, day: date.day, secondsOfDay: tod)
    }
}

/// `$xxGGA` — GNSS fix data (position, altitude, quality).
public struct NMEAGGA: Hashable, Sendable {
    public enum FixQuality: Int, Hashable, Sendable {
        case invalid = 0, gps = 1, differential = 2, pps = 3, rtk = 4, floatRTK = 5, estimated = 6, manual = 7, simulation = 8
    }

    public var talkerID: String?
    public var timeOfDaySeconds: Double?
    public var coordinate: Coordinate?
    public var fixQuality: FixQuality
    public var satellitesInUse: Int?
    public var hdop: Double?
    /// Antenna altitude above mean sea level (geoid), metres.
    public var altitudeMSLMeters: Double?
    /// Geoid height above the WGS-84 ellipsoid, metres (≈ 43–47 m over Belgium).
    public var geoidSeparationMeters: Double?

    public init?(_ s: NMEASentence) {
        guard s.sentenceType == "GGA" else { return nil }
        talkerID = s.talkerID
        timeOfDaySeconds = NMEAFieldParser.timeOfDay(s.field(0))
        coordinate = NMEAFieldParser.coordinate(s, latitudeField: 1)
        fixQuality = s.int(5).flatMap(FixQuality.init(rawValue:)) ?? .invalid
        satellitesInUse = s.int(6)
        hdop = s.double(7)
        altitudeMSLMeters = s.double(8)
        geoidSeparationMeters = s.double(10)
    }

    /// True when the receiver reports a usable (non-simulated, non-manual) fix with position.
    public var hasFix: Bool {
        coordinate != nil && fixQuality != .invalid && fixQuality != .manual && fixQuality != .simulation
    }

    /// Altitude above mean sea level, ft.
    public var altitudeFt: Double? { altitudeMSLMeters.map(UnitConversion.metersToFeet) }
}

/// `$PGRMZ` — barometric (pressure) altitude, as sent by FLARM devices with a pressure
/// sensor. FLARM documents it as referenced to 1013.25 hPa (i.e. pressure altitude).
public struct NMEABarometricAltitude: Hashable, Sendable {
    /// Pressure altitude, ft.
    public var pressureAltitudeFt: Double
    /// Position fix type field (2 = 2D, 3 = 3D), when present.
    public var fixDimension: Int?

    public init(pressureAltitudeFt: Double, fixDimension: Int? = nil) {
        self.pressureAltitudeFt = pressureAltitudeFt
        self.fixDimension = fixDimension
    }

    public init?(_ s: NMEASentence) {
        guard s.address == "PGRMZ", let value = s.double(0) else { return nil }
        let unit = s.field(1)?.lowercased()
        pressureAltitudeFt = unit == "m" ? UnitConversion.metersToFeet(value) : value
        fixDimension = s.int(2)
    }

    /// `$PGRMZ,<ft>,f,<fix>*hh`.
    public var sentence: String {
        NMEASentence.line(address: "PGRMZ", fields: ["\(TrafficMath.clampedInt(pressureAltitudeFt, -99_999, 999_999))", "f",
                                                     fixDimension.map(String.init) ?? ""])
    }
}

/// Builds SkyCore `PositionFix`es from a stream of RMC / GGA (and PGRMZ) sentences,
/// e.g. from a FLARM device's GPS or an external NMEA GPS.
///
/// * Each valid RMC or GGA yields a fix that combines the latest data of the other
///   sentence when it belongs to the same or a very recent epoch (default ≤ 2.5 s).
/// * Dates come from RMC; GGA-only fixes take the UTC day closest to the receive time.
///   Dates more than ~9.8 years in the past are corrected for the GPS week-number
///   roll-over (1024 weeks) that affects old receivers.
/// * Vertical speed is derived from GGA altitudes over the last few seconds.
/// * `horizontalAccuracyM` is a rough estimate (HDOP × `assumedUERE`), not a certified
///   accuracy; set `assumedUEREMeters` to nil to leave it empty.
public struct NMEAPositionTracker: Hashable, Sendable {
    public struct Configuration: Hashable, Sendable {
        /// Oldest data of the other sentence type merged into a fix, seconds.
        public var mergeWindowSeconds: TimeInterval = 2.5
        /// User-equivalent range error used to turn HDOP into an accuracy estimate, metres.
        public var assumedUEREMeters: Double? = 5
        /// Apply the 1024-week GPS roll-over correction.
        public var correctsGPSWeekRollover = true
        /// Use the GPS time for `PositionFix.timestamp` (true) or the receive time (false).
        public var usesGPSTime = true
        /// Window over which vertical speed is computed, seconds.
        public var verticalSpeedWindowSeconds: TimeInterval = 4
        /// Pressure altitude from PGRMZ older than this is not attached to fixes, seconds.
        public var pressureAltitudeMaximumAge: TimeInterval = 5
        public init() {}
    }

    public var configuration: Configuration
    /// The most recent fix produced.
    public private(set) var lastFix: PositionFix?
    /// Satellites in use from the last GGA.
    public private(set) var satellitesInUse: Int?
    /// Last GGA fix quality.
    public private(set) var fixQuality: NMEAGGA.FixQuality?

    private var lastRMC: NMEARMC?
    private var lastRMCAt: Date?
    private var lastGGA: NMEAGGA?
    private var lastGGAAt: Date?
    private var lastDate: NMEADate?
    private var altitudeHistory: [AltitudeSample] = []
    private var pressureAltitude: PressureSample?

    private struct AltitudeSample: Hashable, Sendable {
        var time: TimeInterval
        var altitudeFt: Double
    }

    private struct PressureSample: Hashable, Sendable {
        var value: Double
        var at: Date
    }

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Feeds any sentence; returns a fix for valid RMC/GGA sentences, nil otherwise.
    public mutating func update(with sentence: NMEASentence, receivedAt: Date) -> PositionFix? {
        switch sentence.sentenceType {
        case "RMC": return NMEARMC(sentence).flatMap { update(rmc: $0, receivedAt: receivedAt) }
        case "GGA": return NMEAGGA(sentence).flatMap { update(gga: $0, receivedAt: receivedAt) }
        case "PGRMZ":
            if let baro = NMEABarometricAltitude(sentence) { update(barometric: baro, receivedAt: receivedAt) }
            return nil
        default: return nil
        }
    }

    /// Records a pressure altitude (PGRMZ) to attach to the following fixes.
    public mutating func update(barometric: NMEABarometricAltitude, receivedAt: Date) {
        pressureAltitude = PressureSample(value: barometric.pressureAltitudeFt, at: receivedAt)
    }

    public mutating func update(rmc: NMEARMC, receivedAt: Date) -> PositionFix? {
        if let d = rmc.date { lastDate = d }
        lastRMC = rmc
        lastRMCAt = receivedAt
        guard rmc.isValid, let coordinate = rmc.coordinate else { return nil }
        let gga = recent(lastGGA, at: lastGGAAt, receivedAt: receivedAt)
        let timestamp = resolveTimestamp(timeOfDay: rmc.timeOfDaySeconds, receivedAt: receivedAt)
        return makeFix(coordinate: coordinate, timestamp: timestamp, rmc: rmc, gga: gga, receivedAt: receivedAt)
    }

    public mutating func update(gga: NMEAGGA, receivedAt: Date) -> PositionFix? {
        lastGGA = gga
        lastGGAAt = receivedAt
        satellitesInUse = gga.satellitesInUse
        fixQuality = gga.fixQuality
        guard gga.hasFix, let coordinate = gga.coordinate else { return nil }
        let timestamp = resolveTimestamp(timeOfDay: gga.timeOfDaySeconds, receivedAt: receivedAt)
        if let alt = gga.altitudeFt { recordAltitude(alt, at: timestamp.timeIntervalSince1970) }
        let rmc = recent(lastRMC, at: lastRMCAt, receivedAt: receivedAt)
        let usableRMC = (rmc?.isValid ?? false) ? rmc : nil
        return makeFix(coordinate: coordinate, timestamp: timestamp, rmc: usableRMC, gga: gga, receivedAt: receivedAt)
    }

    /// Forgets everything (after a reconnect).
    public mutating func reset() {
        self = NMEAPositionTracker(configuration: configuration)
    }

    // MARK: - Internals

    private func recent<T>(_ value: T?, at time: Date?, receivedAt: Date) -> T? {
        guard let value, let time, abs(receivedAt.timeIntervalSince(time)) <= configuration.mergeWindowSeconds else { return nil }
        return value
    }

    private func resolveTimestamp(timeOfDay: Double?, receivedAt: Date) -> Date {
        guard configuration.usesGPSTime, let tod = timeOfDay else { return receivedAt }
        var date: Date
        if let d = lastDate, let full = TrafficTime.utcDate(year: d.year, month: d.month, day: d.day, secondsOfDay: tod) {
            date = full
            if configuration.correctsGPSWeekRollover {
                date = TrafficTime.correctingWeekRollover(date, reference: receivedAt)
            }
            // A GGA just after 0000Z can arrive before the RMC carrying the new date.
            if lastRMC?.timeOfDaySeconds.map({ $0 - tod > TrafficTime.secondsPerDay / 2 }) ?? false {
                date = date.addingTimeInterval(TrafficTime.secondsPerDay)
            }
        } else {
            date = TrafficTime.resolve(timeOfDaySeconds: tod, near: receivedAt)
        }
        return date
    }

    private mutating func recordAltitude(_ altitudeFt: Double, at time: TimeInterval) {
        if let last = altitudeHistory.last, time <= last.time {
            if time < last.time - 60 { altitudeHistory.removeAll() } else { return }
        }
        altitudeHistory.append(AltitudeSample(time: time, altitudeFt: altitudeFt))
        let window = max(1, configuration.verticalSpeedWindowSeconds)
        altitudeHistory.removeAll { time - $0.time > window + 0.5 }
    }

    private var verticalSpeedFpm: Double? {
        guard let first = altitudeHistory.first, let last = altitudeHistory.last else { return nil }
        let dt = last.time - first.time
        guard dt >= 1 else { return nil }
        return (last.altitudeFt - first.altitudeFt) / dt * 60
    }

    private mutating func makeFix(coordinate: Coordinate, timestamp: Date, rmc: NMEARMC?, gga: NMEAGGA?,
                                  receivedAt: Date) -> PositionFix {
        var baro: Double?
        if let p = pressureAltitude, receivedAt.timeIntervalSince(p.at) <= configuration.pressureAltitudeMaximumAge {
            baro = p.value
        }
        let accuracy: Double? = {
            guard let uere = configuration.assumedUEREMeters, let hdop = gga?.hdop, hdop > 0 else { return nil }
            return hdop * uere
        }()
        let fix = PositionFix(timestamp: timestamp, coordinate: coordinate, altitudeFt: gga?.altitudeFt,
                              pressureAltitudeFt: baro, groundSpeedKt: rmc?.groundSpeedKt, trackTrue: rmc?.trackTrue,
                              verticalSpeedFpm: gga?.altitudeFt != nil ? verticalSpeedFpm : nil,
                              horizontalAccuracyM: accuracy, verticalAccuracyM: nil, source: .externalGPS)
        lastFix = fix
        return fix
    }
}
