import Foundation

/// Sunrise, sunset and civil twilight (NOAA solar algorithm, ±1 min at mid latitudes).
///
/// Under EASA (SERA / Part-NCO) "night" is the period between the end of evening
/// civil twilight and the beginning of morning civil twilight — i.e. when the
/// sun's centre is more than 6° below the horizon.
public enum SunCalculator {
    public struct SunTimes: Hashable, Sendable {
        /// Beginning of morning civil twilight (sun 6° below horizon).
        public var civilDawn: Date?
        public var sunrise: Date?
        public var solarNoon: Date
        public var sunset: Date?
        /// End of evening civil twilight — the start of legal night for VFR.
        public var civilDusk: Date?
    }

    /// Zenith angles.
    public static let officialZenith = 90.833
    public static let civilZenith = 96.0

    /// Sun events for the UTC calendar day that contains `day`.
    public static func sunTimes(on day: Date, at coordinate: Coordinate) -> SunTimes {
        let cal = AIRACCycle.utc
        let midnight = cal.startOfDay(for: day)
        // Evaluate the solar position near local solar noon for that day.
        let noonGuess = midnight.addingTimeInterval((12 - coordinate.longitude / 15) * 3600)
        let s = solar(noonGuess)
        let noonMinutes = 720 - 4 * coordinate.longitude - s.eqTime
        let noon = midnight.addingTimeInterval(noonMinutes * 60)

        func event(_ zenith: Double, rising: Bool) -> Date? {
            // Refine with the declination at the approximate event time.
            var minutes = noonMinutes
            for _ in 0..<2 {
                let sp = solar(midnight.addingTimeInterval(minutes * 60))
                guard let ha = hourAngle(latitude: coordinate.latitude, declination: sp.declination, zenith: zenith) else { return nil }
                let n = 720 - 4 * coordinate.longitude - sp.eqTime
                minutes = rising ? n - 4 * ha : n + 4 * ha
            }
            return midnight.addingTimeInterval(minutes * 60)
        }

        return SunTimes(civilDawn: event(civilZenith, rising: true),
                        sunrise: event(officialZenith, rising: true),
                        solarNoon: noon,
                        sunset: event(officialZenith, rising: false),
                        civilDusk: event(civilZenith, rising: false))
    }

    /// Elevation of the sun's centre above the horizon, degrees (no refraction).
    public static func elevation(at date: Date, coordinate: Coordinate) -> Double {
        let s = solar(date)
        let cal = AIRACCycle.utc
        let minutes = date.timeIntervalSince(cal.startOfDay(for: date)) / 60
        var tst = (minutes + s.eqTime + 4 * coordinate.longitude).truncatingRemainder(dividingBy: 1440)
        if tst < 0 { tst += 1440 }
        let ha = tst / 4 < 0 ? tst / 4 + 180 : tst / 4 - 180
        let φ = Geodesy.rad(coordinate.latitude), δ = Geodesy.rad(s.declination)
        let cosZ = sin(φ) * sin(δ) + cos(φ) * cos(δ) * cos(Geodesy.rad(ha))
        return 90 - Geodesy.deg(acos(max(-1, min(1, cosZ))))
    }

    /// EASA night: sun more than 6° below the horizon.
    public static func isNight(at date: Date, coordinate: Coordinate) -> Bool {
        elevation(at: date, coordinate: coordinate) < -6
    }

    // MARK: - NOAA internals

    private struct Solar { var declination: Double; var eqTime: Double }

    private static func solar(_ date: Date) -> Solar {
        let jd = date.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let t = (jd - 2_451_545) / 36_525
        let l0 = Geodesy.normalize(280.46646 + t * (36_000.76983 + t * 0.0003032))
        let m = 357.52911 + t * (35_999.05029 - 0.0001537 * t)
        let e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let mr = Geodesy.rad(m)
        let c = sin(mr) * (1.914602 - t * (0.004817 + 0.000014 * t)) + sin(2 * mr) * (0.019993 - 0.000101 * t) + sin(3 * mr) * 0.000289
        let trueLong = l0 + c
        let omega = 125.04 - 1934.136 * t
        let appLong = trueLong - 0.00569 - 0.00478 * sin(Geodesy.rad(omega))
        let meanObliq = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliq = meanObliq + 0.00256 * cos(Geodesy.rad(omega))
        let decl = Geodesy.deg(asin(sin(Geodesy.rad(obliq)) * sin(Geodesy.rad(appLong))))
        let y = pow(tan(Geodesy.rad(obliq / 2)), 2)
        let l0r = Geodesy.rad(l0)
        let eq = y * sin(2 * l0r) - 2 * e * sin(mr) + 4 * e * y * sin(mr) * cos(2 * l0r)
            - 0.5 * y * y * sin(4 * l0r) - 1.25 * e * e * sin(2 * mr)
        return Solar(declination: decl, eqTime: 4 * Geodesy.deg(eq))
    }

    private static func hourAngle(latitude: Double, declination: Double, zenith: Double) -> Double? {
        let φ = Geodesy.rad(latitude), δ = Geodesy.rad(declination)
        let cosH = cos(Geodesy.rad(zenith)) / (cos(φ) * cos(δ)) - tan(φ) * tan(δ)
        guard cosH >= -1, cosH <= 1 else { return nil }
        return Geodesy.deg(acos(cosH))
    }
}
