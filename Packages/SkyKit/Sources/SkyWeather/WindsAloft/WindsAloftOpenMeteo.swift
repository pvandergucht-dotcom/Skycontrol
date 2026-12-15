import Foundation
import SkyCore

/// Request builder and response decoder for the Open-Meteo forecast API
/// (`https://api.open-meteo.com/v1/forecast`) with pressure-level variables.
///
/// The request asks for `wind_speed_<P>hPa`, `wind_direction_<P>hPa`, `temperature_<P>hPa`
/// and `geopotential_height_<P>hPa` with `wind_speed_unit=kn` and `timezone=UTC`. A single
/// location returns a JSON object; comma-separated locations return an array of objects in
/// request order. Parameter and field names follow the public Open-Meteo documentation as
/// known at the time of writing — unverified against future API changes; check
/// open-meteo.com/en/docs if decoding starts failing. No networking is done here.
public enum WindsAloftOpenMeteo {
    /// Default endpoint.
    public static let defaultBaseURL = "https://api.open-meteo.com/v1/forecast"

    /// Pressure levels requested by default, hPa (≈ 300 ft … 18 000 ft).
    public static let defaultPressureLevelsHPa: [Int] = [1000, 975, 950, 925, 900, 850, 800, 700, 600, 500]

    /// Decoding failures.
    public enum DecodeError: Error, Hashable, Sendable, CustomStringConvertible {
        /// The data is not JSON of the expected shape.
        case invalidResponse
        /// The API answered with `{"error": true, "reason": …}`.
        case api(reason: String)

        public var description: String {
            switch self {
            case .invalidResponse: "Unexpected Open-Meteo response"
            case .api(let reason): "Open-Meteo error: \(reason)"
            }
        }
    }

    /// The `hourly=` variable names for the given pressure levels.
    public static func hourlyVariables(pressureLevelsHPa: [Int] = defaultPressureLevelsHPa) -> [String] {
        pressureLevelsHPa.flatMap { p in
            ["wind_speed_\(p)hPa", "wind_direction_\(p)hPa", "temperature_\(p)hPa", "geopotential_height_\(p)hPa"]
        }
    }

    /// Builds the request URL for one or more locations. Pure function — no networking.
    /// - Parameters:
    ///   - coordinates: one or more locations (invalid coordinates make the result nil).
    ///   - forecastDays: 1…16 (clamped).
    ///   - pastDays: 0…92 (clamped); include past hours, e.g. for debriefing.
    /// - Returns: nil for an empty location list, invalid coordinates or an invalid base URL.
    public static func requestURL(coordinates: [Coordinate], pressureLevelsHPa: [Int] = defaultPressureLevelsHPa,
                                  forecastDays: Int = 2, pastDays: Int = 0,
                                  baseURL: String = defaultBaseURL) -> URL? {
        guard !coordinates.isEmpty, coordinates.allSatisfy(\.isValid), !pressureLevelsHPa.isEmpty,
              var components = URLComponents(string: baseURL) else { return nil }
        func f(_ v: Double) -> String { String(format: "%.4f", v) }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "latitude", value: coordinates.map { f($0.latitude) }.joined(separator: ",")))
        items.append(URLQueryItem(name: "longitude", value: coordinates.map { f($0.longitude) }.joined(separator: ",")))
        items.append(URLQueryItem(name: "hourly", value: hourlyVariables(pressureLevelsHPa: pressureLevelsHPa).joined(separator: ",")))
        items.append(URLQueryItem(name: "wind_speed_unit", value: "kn"))
        items.append(URLQueryItem(name: "timezone", value: "UTC"))
        items.append(URLQueryItem(name: "forecast_days", value: String(min(16, max(1, forecastDays)))))
        if pastDays > 0 { items.append(URLQueryItem(name: "past_days", value: String(min(92, pastDays)))) }
        components.queryItems = items
        return components.url
    }

    /// Decodes an Open-Meteo response (object or array of objects) into a forecast.
    /// Null values are skipped; a level is kept when both wind speed and direction are present.
    /// Missing (or implausible) geopotential heights fall back to the ISA altitude of the
    /// pressure level. Speeds and temperatures are converted according to `hourly_units`
    /// (`kn`, `km/h`, `m/s`, `mph`/`mp/h`, `°C`, `°F`), so a response requested without
    /// `wind_speed_unit=kn` is still read correctly; values in an unrecognised unit are dropped
    /// rather than guessed. (Unit strings as documented by Open-Meteo — unverified against
    /// future API changes.)
    /// - Parameter names: optional labels for the locations, in request order.
    public static func decode(_ data: Data, names: [String]? = nil, retrievedAt: Date? = nil) throws -> WindsAloftForecast {
        let decoder = JSONDecoder()
        let locations: [OpenMeteoLocation]
        if let array = try? decoder.decode([OpenMeteoLocation].self, from: data) {
            locations = array
        } else if let single = try? decoder.decode(OpenMeteoLocation.self, from: data) {
            locations = [single]
        } else {
            throw DecodeError.invalidResponse
        }
        if let failed = locations.first(where: { $0.error == true }) {
            throw DecodeError.api(reason: failed.reason ?? "unknown error")
        }
        var points: [WindsAloftGridPoint] = []
        for (index, loc) in locations.enumerated() {
            guard let lat = loc.latitude, let lon = loc.longitude else { continue }
            let coordinate = Coordinate(latitude: lat, longitude: lon)
            guard coordinate.isValid else { continue }
            let name = names.flatMap { index < $0.count ? $0[index] : nil }
            points.append(WindsAloftGridPoint(id: name ?? "\(index)", coordinate: coordinate, name: name,
                                              elevationFt: loc.elevation.map(UnitConversion.metersToFeet),
                                              hours: hours(from: loc)))
        }
        if points.isEmpty && !locations.isEmpty && locations.allSatisfy({ $0.latitude == nil }) {
            throw DecodeError.invalidResponse
        }
        return WindsAloftForecast(points: points, source: "Open-Meteo", retrievedAt: retrievedAt)
    }

    // MARK: - Internals

    private static func hours(from loc: OpenMeteoLocation) -> [WindsAloftHour] {
        guard let hourly = loc.hourly else { return [] }
        // ISO 8601 times are local to the requested time zone; unix timestamps are always UTC.
        let offset = hourly.timesAreUnix ? 0 : TimeInterval(loc.utcOffsetSeconds ?? 0)
        let units = loc.hourlyUnits ?? [:]
        let levels = pressureLevels(in: hourly.series.keys)
        var result: [WindsAloftHour] = []
        for (i, timeValue) in hourly.times.enumerated() {
            guard let local = timeValue else { continue }
            let time = local.addingTimeInterval(-offset)
            var windLevels: [WindLevel] = []
            for p in levels where p > 0 {
                guard let rawSpeed = value(hourly, ["wind_speed_\(p)hPa", "windspeed_\(p)hPa"], i),
                      let speed = knots(rawSpeed.value, unit: units[rawSpeed.key]),
                      let direction = value(hourly, ["wind_direction_\(p)hPa", "winddirection_\(p)hPa"], i)?.value,
                      speed >= 0, speed < 500, direction >= 0, direction <= 360 else { continue }
                let height = value(hourly, ["geopotential_height_\(p)hPa"], i)
                    .flatMap { feet($0.value, unit: units[$0.key]) }
                let heightFt = height ?? Atmosphere.isaAltitudeFt(pressureHPa: Double(p))
                let temperature = value(hourly, ["temperature_\(p)hPa"], i)
                    .flatMap { celsius($0.value, unit: units[$0.key]) }
                windLevels.append(WindLevel(altitudeFt: heightFt, wind: Wind(directionTrue: direction, speedKt: speed),
                                            temperatureC: temperature))
            }
            if !windLevels.isEmpty { result.append(WindsAloftHour(time: time, levels: windLevels)) }
        }
        return result
    }

    /// The first finite value among `keys` at index `i`, with the key it came from.
    private static func value(_ hourly: OpenMeteoHourly, _ keys: [String], _ i: Int) -> (key: String, value: Double)? {
        for k in keys {
            if let series = hourly.series[k], i < series.count, let v = series[i], v.isFinite { return (k, v) }
        }
        return nil
    }

    /// Wind speed in knots from a value in an Open-Meteo unit; nil for an unknown unit.
    static func knots(_ value: Double, unit: String?) -> Double? {
        switch normalisedUnit(unit) {
        case "", "kn", "kt", "kts", "knots": value
        case "km/h", "kmh", "kph": UnitConversion.kmhToKt(value)
        case "m/s", "ms": UnitConversion.mpsToKt(value)
        case "mph", "mp/h": SpeedUnit.milesPerHour.toKnots(value)
        default: nil
        }
    }

    /// Temperature in °C; nil for an unknown unit or a physically implausible value.
    static func celsius(_ value: Double, unit: String?) -> Double? {
        let c: Double?
        switch normalisedUnit(unit) {
        case "", "°c", "c", "celsius": c = value
        case "°f", "f", "fahrenheit": c = UnitConversion.fahrenheitToCelsius(value)
        default: c = nil
        }
        guard let t = c, (-100...70).contains(t) else { return nil }
        return t
    }

    /// Geopotential height in ft; nil for an unknown unit or an implausible height
    /// (outside −1 000 … 40 000 m), in which case the ISA height is used instead.
    static func feet(_ value: Double, unit: String?) -> Double? {
        let metres: Double?
        switch normalisedUnit(unit) {
        case "", "m", "gpm", "metres", "meters": metres = value
        case "ft", "feet": metres = UnitConversion.feetToMeters(value)
        default: metres = nil
        }
        guard let m = metres, (-1_000...40_000).contains(m) else { return nil }
        return UnitConversion.metersToFeet(m)
    }

    private static func normalisedUnit(_ unit: String?) -> String {
        (unit ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Pressure levels present in the response keys, e.g. "wind_speed_850hPa" → 850.
    private static func pressureLevels(in keys: Dictionary<String, [Double?]>.Keys) -> [Int] {
        var levels = Set<Int>()
        for key in keys {
            for prefix in ["wind_speed_", "windspeed_"] where key.hasPrefix(prefix) && key.hasSuffix("hPa") {
                let number = key.dropFirst(prefix.count).dropLast(3)
                if number.wxIsDigits, let p = Int(number) { levels.insert(p) }
            }
        }
        return levels.sorted(by: >)
    }

    /// Parses "2026-12-15T10:00", "2026-12-15T10:00:00", optional trailing "Z" (as UTC).
    static func parseTime(_ s: String) -> Date? {
        var text = Substring(s)
        if text.hasSuffix("Z") { text = text.dropLast() }
        let parts = text.split(separator: "T", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let date = parts[0].split(separator: "-", omittingEmptySubsequences: false)
        let time = parts[1].split(separator: ":", omittingEmptySubsequences: false)
        guard date.count == 3, (2...3).contains(time.count),
              date.allSatisfy(\.wxIsDigits), time.allSatisfy(\.wxIsDigits),
              let y = Int(date[0]), let mo = Int(date[1]), let d = Int(date[2]),
              let h = Int(time[0]), let mi = Int(time[1]),
              (1...12).contains(mo), (1...31).contains(d), (0...23).contains(h), (0...59).contains(mi) else { return nil }
        let sec = time.count == 3 ? Int(time[2]) ?? 0 : 0
        guard let dim = WeatherTime.daysInMonth(year: y, month: mo), d <= dim else { return nil }
        return WeatherTime.calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: sec))
    }
}

/// One location object of an Open-Meteo response.
struct OpenMeteoLocation: Decodable {
    var latitude: Double?
    var longitude: Double?
    var elevation: Double?
    var utcOffsetSeconds: Int?
    var hourly: OpenMeteoHourly?
    /// Unit per hourly variable, e.g. `"wind_speed_850hPa": "kn"`.
    var hourlyUnits: [String: String]?
    var error: Bool?
    var reason: String?

    enum CodingKeys: String, CodingKey {
        case latitude, longitude, elevation, hourly, error, reason
        case utcOffsetSeconds = "utc_offset_seconds"
        case hourlyUnits = "hourly_units"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        latitude = try? c.decodeIfPresent(Double.self, forKey: .latitude)
        longitude = try? c.decodeIfPresent(Double.self, forKey: .longitude)
        elevation = try? c.decodeIfPresent(Double.self, forKey: .elevation)
        utcOffsetSeconds = try? c.decodeIfPresent(Int.self, forKey: .utcOffsetSeconds)
        hourly = try? c.decodeIfPresent(OpenMeteoHourly.self, forKey: .hourly)
        hourlyUnits = try? c.decodeIfPresent([String: String].self, forKey: .hourlyUnits)
        error = try? c.decodeIfPresent(Bool.self, forKey: .error)
        reason = try? c.decodeIfPresent(String.self, forKey: .reason)
        // An object with none of the expected keys is not an Open-Meteo location.
        if latitude == nil && longitude == nil && hourly == nil && error == nil {
            throw WindsAloftOpenMeteo.DecodeError.invalidResponse
        }
    }
}

/// The `hourly` block: a `time` array plus one array per variable (values may be null).
struct OpenMeteoHourly: Decodable {
    var times: [Date?] = []
    /// `timeformat=unixtime`: times are UTC epoch seconds (no time-zone offset to remove).
    var timesAreUnix = false
    var series: [String: [Double?]] = [:]

    struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        for key in c.allKeys {
            if key.stringValue == "time" {
                if let strings = try? c.decode([String?].self, forKey: key) {
                    times = strings.map { $0.flatMap(WindsAloftOpenMeteo.parseTime) }
                } else if let numbers = try? c.decode([Double?].self, forKey: key) {
                    // timeformat=unixtime
                    times = numbers.map { $0.flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil } }
                    timesAreUnix = true
                }
            } else if let values = try? c.decode([Double?].self, forKey: key) {
                series[key.stringValue] = values
            }
        }
    }
}
