import Foundation
import Testing
import SkyCore
@testable import SkyWeather

private func level(_ alt: Double, _ dir: Double, _ speed: Double, _ temp: Double? = nil) -> WindLevel {
    WindLevel(altitudeFt: alt, wind: Wind(directionTrue: dir, speedKt: speed), temperatureC: temp)
}

private func directionsEqual(_ a: Double?, _ b: Double, _ tol: Double = 1e-6) -> Bool {
    guard let a else { return false }
    return abs(Geodesy.angleDifference(a, b)) <= tol
}

private let t12 = utc(2026, 12, 15, 12)
private let t13 = utc(2026, 12, 15, 13)

@Suite struct WindsAloftInterpolationTests {
    @Test func verticalInterpolatesVectorsNotAngles() throws {
        let p = WindsAloftGridPoint(coordinate: Coordinate(50.9, 4.5), hours: [
            WindsAloftHour(time: t12, levels: [level(3000, 10, 20, 0), level(1000, 350, 20, 4)]),
        ])
        let f = WindsAloftForecast(points: [p])
        let mid = try #require(f.wind(at: p.coordinate, altitudeFt: 2000, time: t12))
        #expect(directionsEqual(mid.directionTrue, 0))         // north — not 180°
        #expect(approx(mid.speedKt, 20 * cos(10 * Double.pi / 180), 1e-6))
        #expect(approx(f.temperatureC(at: p.coordinate, altitudeFt: 2000, time: t12), 2, 1e-9))
        // Clamped at both ends.
        let low = try #require(f.wind(at: p.coordinate, altitudeFt: 0, time: t12))
        #expect(directionsEqual(low.directionTrue, 350) && approx(low.speedKt, 20, 1e-9))
        let high = try #require(f.wind(at: p.coordinate, altitudeFt: 20_000, time: t12))
        #expect(directionsEqual(high.directionTrue, 10))
        #expect(f.temperatureC(at: p.coordinate, altitudeFt: 20_000, time: t12) == 0)
        // Levels supplied out of order are sorted.
        #expect(p.hours[0].levels.map(\.altitudeFt) == [1000, 3000])
    }

    @Test func temporalInterpolation() throws {
        let p = WindsAloftGridPoint(coordinate: Coordinate(50.9, 4.5), hours: [
            WindsAloftHour(time: t13, levels: [level(1000, 270, 20, 12), level(5000, 270, 40, 2)]),
            WindsAloftHour(time: t12, levels: [level(1000, 270, 10, 10), level(5000, 270, 30, 0)]),
        ])
        let f = WindsAloftForecast(points: [p])
        let half = try #require(f.wind(at: p.coordinate, altitudeFt: 1000, time: t12.addingTimeInterval(1800)))
        #expect(directionsEqual(half.directionTrue, 270) && approx(half.speedKt, 15, 1e-9))
        #expect(approx(f.temperatureC(at: p.coordinate, altitudeFt: 1000, time: t12.addingTimeInterval(1800)), 11, 1e-9))
        // Altitude and time together: 3000 ft at 12:30 → (20 + 30) / 2 = 25 kt.
        #expect(approx(f.wind(at: p.coordinate, altitudeFt: 3000, time: t12.addingTimeInterval(1800))?.speedKt, 25, 1e-9))
        // Within the extrapolation margin the nearest hour is used; beyond it nil.
        #expect(approx(f.wind(at: p.coordinate, altitudeFt: 1000, time: t13.addingTimeInterval(2 * 3600))?.speedKt, 20, 1e-9))
        #expect(f.wind(at: p.coordinate, altitudeFt: 1000, time: t13.addingTimeInterval(4 * 3600)) == nil)
        #expect(f.wind(at: p.coordinate, altitudeFt: 1000, time: t12.addingTimeInterval(-4 * 3600)) == nil)
        #expect(f.timeRange == t12...t13)
    }

    @Test func spatialInverseDistanceWeighting() throws {
        let a = WindsAloftGridPoint(coordinate: Coordinate(50.0, 4.0), name: "A",
                                    hours: [WindsAloftHour(time: t12, levels: [level(2000, 270, 10, 5)])])
        let b = WindsAloftGridPoint(coordinate: Coordinate(51.0, 4.0), name: "B",
                                    hours: [WindsAloftHour(time: t12, levels: [level(2000, 270, 20, 1)])])
        let f = WindsAloftForecast(points: [a, b])
        let mid = try #require(f.wind(at: Coordinate(50.5, 4.0), altitudeFt: 2000, time: t12))
        #expect(directionsEqual(mid.directionTrue, 270) && approx(mid.speedKt, 15, 1e-6))
        #expect(approx(f.temperatureC(at: Coordinate(50.5, 4.0), altitudeFt: 2000, time: t12), 3, 1e-6))
        // At a grid point the value is exact.
        #expect(approx(f.wind(at: Coordinate(50.0, 4.0), altitudeFt: 2000, time: t12)?.speedKt, 10, 1e-9))
        // Closer to A → closer to A's value.
        let nearA = try #require(f.wind(at: Coordinate(50.25, 4.0), altitudeFt: 2000, time: t12))
        #expect(nearA.speedKt > 10 && nearA.speedKt < 15)
        // Opposite winds at equal distance cancel out to (almost) calm — vectors, not angles.
        let c = WindsAloftGridPoint(coordinate: Coordinate(51.0, 4.0),
                                    hours: [WindsAloftHour(time: t12, levels: [level(2000, 90, 10)])])
        let g = WindsAloftForecast(points: [a, c])
        #expect((g.wind(at: Coordinate(50.5, 4.0), altitudeFt: 2000, time: t12)?.speedKt ?? 99) < 1e-6)
    }

    @Test func neighbourCountLimitsPoints() throws {
        let near1 = WindsAloftGridPoint(coordinate: Coordinate(50.0, 4.0),
                                        hours: [WindsAloftHour(time: t12, levels: [level(2000, 270, 10)])])
        let near2 = WindsAloftGridPoint(coordinate: Coordinate(50.2, 4.0),
                                        hours: [WindsAloftHour(time: t12, levels: [level(2000, 270, 10)])])
        let far = WindsAloftGridPoint(coordinate: Coordinate(55.0, 4.0),
                                      hours: [WindsAloftHour(time: t12, levels: [level(2000, 90, 80)])])
        let two = WindsAloftForecast(points: [near1, near2, far], neighbourCount: 2)
        #expect(approx(two.wind(at: Coordinate(50.1, 4.0), altitudeFt: 2000, time: t12)?.speedKt, 10, 1e-9))
        let three = WindsAloftForecast(points: [near1, near2, far], neighbourCount: 3)
        #expect((three.wind(at: Coordinate(50.1, 4.0), altitudeFt: 2000, time: t12)?.speedKt ?? 0) < 10)
    }

    @Test func emptyAndInvalid() {
        let empty = WindsAloftForecast(points: [])
        #expect(empty.isEmpty)
        #expect(empty.wind(at: Coordinate(50.9, 4.5), altitudeFt: 2000, time: t12) == nil)
        #expect(empty.freezingLevel(at: Coordinate(50.9, 4.5), time: t12) == nil)
        #expect(empty.timeRange == nil && empty.boundingBox == nil)
        let noLevels = WindsAloftForecast(points: [WindsAloftGridPoint(coordinate: Coordinate(50.9, 4.5),
                                                                      hours: [WindsAloftHour(time: t12, levels: [])])])
        #expect(noLevels.isEmpty)
        #expect(noLevels.wind(at: Coordinate(50.9, 4.5), altitudeFt: 2000, time: t12) == nil)
        let p = WindsAloftForecast(points: [WindsAloftGridPoint(coordinate: Coordinate(50.9, 4.5),
                                                               hours: [WindsAloftHour(time: t12, levels: [level(2000, 270, 10)])])])
        #expect(p.wind(at: Coordinate(95, 4.5), altitudeFt: 2000, time: t12) == nil)
        #expect(p.wind(at: Coordinate(50.9, 4.5), altitudeFt: .nan, time: t12) == nil)
    }

    @Test func windProviderConformanceAndProfile() throws {
        let p = WindsAloftGridPoint(coordinate: Coordinate(50.9, 4.5), hours: [
            WindsAloftHour(time: t12, levels: [level(1000, 240, 10, 6), level(5000, 260, 30, -2)]),
        ])
        let provider: any WindProvider = WindsAloftForecast(points: [p])
        let w = try #require(provider.wind(at: Coordinate(50.9, 4.5), altitudeFt: 1000, time: t12))
        #expect(directionsEqual(w.directionTrue, 240) && approx(w.speedKt, 10, 1e-9))
        let f = WindsAloftForecast(points: [p])
        let profile = f.profile(at: Coordinate(50.9, 4.5), time: t12, altitudesFt: [1000, 3000, 5000])
        #expect(profile.map(\.altitudeFt) == [1000, 3000, 5000])
        #expect(approx(profile[1].temperatureC, 2, 1e-9))
        let wl = try #require(f.windLevel(at: Coordinate(50.9, 4.5), altitudeFt: 5000, time: t12))
        #expect(approx(wl.wind.speedKt, 30, 1e-9))
    }

    @Test func codableRoundTrip() throws {
        let p = WindsAloftGridPoint(coordinate: Coordinate(50.9, 4.5), name: "EBBR", elevationFt: 184,
                                    hours: [WindsAloftHour(time: t12, levels: [level(1000, 240, 10, 6)])])
        let f = WindsAloftForecast(points: [p], source: "test", retrievedAt: t12)
        let back = try JSONDecoder().decode(WindsAloftForecast.self, from: JSONEncoder().encode(f))
        #expect(back == f)
    }
}

@Suite struct FreezingLevelTests {
    private func forecast(_ temps: [(Double, Double)]) -> WindsAloftForecast {
        WindsAloftForecast(points: [WindsAloftGridPoint(coordinate: Coordinate(50.9, 4.5), hours: [
            WindsAloftHour(time: t12, levels: temps.map { level($0.0, 270, 10, $0.1) }),
        ])])
    }

    @Test func simpleCrossing() throws {
        let f = forecast([(1000, 5), (3000, 1), (5000, -3)])
        let fl = try #require(f.freezingLevel(at: Coordinate(50.9, 4.5), time: t12))
        #expect(fl.kind == .crossing)
        #expect(approx(fl.altitudeFt, 3500, 0.5))
        #expect(fl.crossingsFt.count == 1)
        #expect(!fl.hasMultipleCrossings)
        #expect(fl.description == "Freezing level 3500 ft")
    }

    @Test func inversionGivesSeveralCrossings() throws {
        let f = forecast([(1000, 2), (2000, -1), (3000, 1), (6000, -5)])
        let fl = try #require(f.freezingLevel(at: Coordinate(50.9, 4.5), time: t12))
        #expect(fl.kind == .crossing)
        #expect(approx(fl.altitudeFt, 1666.7, 0.5))
        #expect(fl.crossingsFt.count == 3)
        #expect(approx(fl.crossingsFt[1], 2500, 0.5))
        #expect(approx(fl.crossingsFt[2], 3500, 0.5))
        #expect(fl.hasMultipleCrossings)
    }

    @Test func belowAndAbove() throws {
        let cold = try #require(forecast([(400, -2), (5000, -12)]).freezingLevel(at: Coordinate(50.9, 4.5), time: t12))
        #expect(cold.kind == .belowLowestLevel && cold.altitudeFt == nil)
        #expect(cold.description == "Freezing at or below 400 ft")
        let warm = try #require(forecast([(400, 20), (18_000, 2)]).freezingLevel(at: Coordinate(50.9, 4.5), time: t12))
        #expect(warm.kind == .aboveHighestLevel)
        #expect(warm.description == "Freezing level above 18000 ft")
        #expect(forecast([(400, nil ?? .nan)]).freezingLevel(at: Coordinate(50.9, 4.5), time: t12) == nil)
    }
}

@Suite struct WindsAloftTableTests {
    @Test func gridPointTable() throws {
        let a = WindsAloftGridPoint(coordinate: Coordinate(50.90, 4.48), name: "EBBR",
                                    hours: [WindsAloftHour(time: t12, levels: [level(1000, 240, 12, 5.4), level(5000, 260, 28, -3.6)])])
        let b = WindsAloftGridPoint(coordinate: Coordinate(50.64, 5.44),
                                    hours: [WindsAloftHour(time: t12, levels: [level(1000, 230, 10, 4), level(5000, 250, 25, -4)])])
        let f = WindsAloftForecast(points: [a, b])
        let table = f.windsTable(at: t12, altitudesFt: [1000, 5000, 3000, 3000])
        #expect(table.columns.map(\.name) == ["EBBR", "5038N00526E"])
        #expect(table.rows.map(\.altitudeFt) == [5000, 3000, 1000])
        #expect(table.rows[0].altitudeText == "5000 ft")
        let top = try #require(table.cell(altitudeFt: 5000, column: 0))
        #expect(top.windText == "260/28")
        #expect(top.temperatureText == "-04")
        #expect(top.text == "260/28 -04")
        #expect(table.cell(altitudeFt: 1000, column: 0)?.temperatureText == "+05")
        #expect(table.cell(altitudeFt: 1000, column: 1)?.windText == "230/10")
        #expect(table.cell(altitudeFt: 1234, column: 0) == nil)
    }

    @Test func locationsAreInterpolatedAndMissingDataShown() throws {
        let a = WindsAloftGridPoint(coordinate: Coordinate(50.0, 4.0),
                                    hours: [WindsAloftHour(time: t12, levels: [level(2000, 270, 10, 5)])])
        let b = WindsAloftGridPoint(coordinate: Coordinate(51.0, 4.0),
                                    hours: [WindsAloftHour(time: t12, levels: [level(2000, 270, 20, 1)])])
        let f = WindsAloftForecast(points: [a, b])
        let table = f.windsTable(at: t12, locations: [(name: "MID", coordinate: Coordinate(50.5, 4.0))], altitudesFt: [2000])
        #expect(table.cell(altitudeFt: 2000, column: 0)?.windText == "270/15")
        #expect(table.cell(altitudeFt: 2000, column: 0)?.temperatureText == "+03")
        let late = f.windsTable(at: t12.addingTimeInterval(86_400), altitudesFt: [2000])
        #expect(late.cell(altitudeFt: 2000, column: 0)?.text == "--- --")
    }
}

@Suite struct OpenMeteoTests {
    static let single = """
    {"latitude":50.9,"longitude":4.5,"generationtime_ms":0.5,"utc_offset_seconds":0,"timezone":"GMT",
     "timezone_abbreviation":"GMT","elevation":56.0,
     "hourly_units":{"time":"iso8601","wind_speed_1000hPa":"kn"},
     "hourly":{"time":["2026-12-15T12:00","2026-12-15T13:00"],
       "wind_speed_1000hPa":[10.0,12.0],"wind_direction_1000hPa":[240,250],"temperature_1000hPa":[8.0,8.5],
       "geopotential_height_1000hPa":[110.0,108.0],
       "wind_speed_850hPa":[25.0,null],"wind_direction_850hPa":[260,270],"temperature_850hPa":[-2.0,-1.5],
       "geopotential_height_850hPa":[1450.0,null],
       "wind_speed_700hPa":[35.0,36.0],"wind_direction_700hPa":[270,275],"temperature_700hPa":[-10.0,null],
       "geopotential_height_700hPa":[null,3000.0]}}
    """

    @Test func decodeSingleLocation() throws {
        let f = try WindsAloftOpenMeteo.decode(Data(Self.single.utf8), names: ["EBBR"], retrievedAt: t12)
        #expect(f.source == "Open-Meteo" && f.retrievedAt == t12)
        let p = try #require(f.points.first)
        #expect(p.name == "EBBR" && p.id == "EBBR")
        #expect(p.coordinate == Coordinate(50.9, 4.5))
        #expect(approx(p.elevationFt, 183.7, 0.1))
        #expect(p.hours.map(\.time) == [t12, t13])
        let h0 = p.hours[0]
        #expect(h0.levels.count == 3)
        #expect(approx(h0.levels[0].altitudeFt, 360.9, 0.1))
        #expect(approx(h0.levels[1].altitudeFt, 4757.2, 0.1))
        #expect(approx(h0.levels[2].altitudeFt, Atmosphere.isaAltitudeFt(pressureHPa: 700), 1e-9)) // null height → ISA
        #expect(h0.levels.map(\.temperatureC) == [8, -2, -10])
        #expect(h0.levels[1].wind == Wind(directionTrue: 260, speedKt: 25))
        let h1 = p.hours[1]
        #expect(h1.levels.count == 2) // 850 hPa speed null → skipped
        #expect(h1.levels[1].temperatureC == nil)
        #expect(approx(h1.levels[1].altitudeFt, 9842.5, 0.1))
        // End-to-end query on the decoded data.
        let w = try #require(f.wind(at: Coordinate(50.9, 4.5), altitudeFt: h0.levels[1].altitudeFt, time: t12))
        #expect(directionsEqual(w.directionTrue, 260, 1e-6) && approx(w.speedKt, 25, 1e-6))
        #expect(f.freezingLevel(at: Coordinate(50.9, 4.5), time: t12)?.kind == .crossing)
    }

    @Test func decodeArrayOfLocations() throws {
        let second = Self.single.replacingOccurrences(of: "\"latitude\":50.9", with: "\"latitude\":50.6")
            .replacingOccurrences(of: "\"longitude\":4.5", with: "\"longitude\":5.4")
        let json = "[\(Self.single),\(second)]"
        let f = try WindsAloftOpenMeteo.decode(Data(json.utf8), names: ["EBBR", "EBLG"])
        #expect(f.points.map(\.name) == ["EBBR", "EBLG"])
        #expect(f.points[1].coordinate == Coordinate(50.6, 5.4))
        let unnamed = try WindsAloftOpenMeteo.decode(Data(json.utf8))
        #expect(unnamed.points.map(\.id) == ["0", "1"])
        #expect(unnamed.points.allSatisfy { $0.name == nil })
        let short = try WindsAloftOpenMeteo.decode(Data(json.utf8), names: ["EBBR"])
        #expect(short.points.map(\.name) == ["EBBR", nil])
    }

    @Test func utcOffsetUnixTimeAndLegacyNames() throws {
        let offset = """
        {"latitude":50.9,"longitude":4.5,"utc_offset_seconds":3600,
         "hourly":{"time":["2026-12-15T13:00"],"wind_speed_850hPa":[20],"wind_direction_850hPa":[250]}}
        """
        let f = try WindsAloftOpenMeteo.decode(Data(offset.utf8))
        #expect(f.points[0].hours[0].time == t12)
        let unix = """
        {"latitude":50.9,"longitude":4.5,
         "hourly":{"time":[\(Int(t12.timeIntervalSince1970))],"windspeed_850hPa":[20],"winddirection_850hPa":[250]}}
        """
        let u = try WindsAloftOpenMeteo.decode(Data(unix.utf8))
        #expect(u.points[0].hours[0].time == t12)
        #expect(u.points[0].hours[0].levels.first?.wind.speedKt == 20)
        #expect(approx(u.points[0].hours[0].levels.first?.altitudeFt, Atmosphere.isaAltitudeFt(pressureHPa: 850), 1e-9))
    }

    @Test func errorsAndOddResponses() throws {
        let error = #"{"error":true,"reason":"Cannot initialize WeatherVariable from invalid String value foo"}"#
        #expect(throws: WindsAloftOpenMeteo.DecodeError.api(reason: "Cannot initialize WeatherVariable from invalid String value foo")) {
            try WindsAloftOpenMeteo.decode(Data(error.utf8))
        }
        #expect(throws: WindsAloftOpenMeteo.DecodeError.invalidResponse) {
            try WindsAloftOpenMeteo.decode(Data("not json".utf8))
        }
        #expect(throws: WindsAloftOpenMeteo.DecodeError.invalidResponse) {
            try WindsAloftOpenMeteo.decode(Data("{}".utf8))
        }
        #expect(throws: WindsAloftOpenMeteo.DecodeError.invalidResponse) {
            try WindsAloftOpenMeteo.decode(Data())
        }
        #expect(try WindsAloftOpenMeteo.decode(Data("[]".utf8)).isEmpty)
        // Ragged arrays, bad values and missing hourly block never crash.
        let ragged = """
        {"latitude":50.9,"longitude":4.5,
         "hourly":{"time":["2026-12-15T12:00","bad","2026-12-15T14:00"],
           "wind_speed_850hPa":[20,-5],"wind_direction_850hPa":[250,250,400],"temperature_850hPa":"oops"}}
        """
        let r = try WindsAloftOpenMeteo.decode(Data(ragged.utf8))
        #expect(r.points[0].hours.count == 1)
        #expect(r.points[0].hours[0].levels.first?.temperatureC == nil)
        let noHourly = try WindsAloftOpenMeteo.decode(Data(#"{"latitude":50.9,"longitude":4.5}"#.utf8))
        #expect(noHourly.points.count == 1 && noHourly.isEmpty)
        let badCoordinate = try WindsAloftOpenMeteo.decode(Data(#"{"latitude":123,"longitude":4.5,"hourly":{}}"#.utf8))
        #expect(badCoordinate.points.isEmpty)
    }

    @Test func requestURL() throws {
        let url = try #require(WindsAloftOpenMeteo.requestURL(coordinates: [Coordinate(50.9014, 4.4844), Coordinate(51.1894, 4.4603)]))
        #expect(url.scheme == "https" && url.host == "api.open-meteo.com" && url.path == "/v1/forecast")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        #expect(value("latitude") == "50.9014,51.1894")
        #expect(value("longitude") == "4.4844,4.4603")
        #expect(value("wind_speed_unit") == "kn")
        #expect(value("timezone") == "UTC")
        #expect(value("forecast_days") == "2")
        #expect(value("past_days") == nil)
        let hourly = (value("hourly") ?? "").split(separator: ",").map(String.init)
        #expect(hourly.count == 40)
        #expect(hourly.contains("wind_speed_850hPa") && hourly.contains("geopotential_height_500hPa")
            && hourly.contains("wind_direction_975hPa") && hourly.contains("temperature_1000hPa"))

        let custom = try #require(WindsAloftOpenMeteo.requestURL(coordinates: [Coordinate(50.64, 5.44)], pressureLevelsHPa: [850],
                                                               forecastDays: 40, pastDays: 1))
        let citems = URLComponents(url: custom, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(citems.first { $0.name == "forecast_days" }?.value == "16")
        #expect(citems.first { $0.name == "past_days" }?.value == "1")
        #expect(citems.first { $0.name == "hourly" }?.value
            == "wind_speed_850hPa,wind_direction_850hPa,temperature_850hPa,geopotential_height_850hPa")
        #expect(WindsAloftOpenMeteo.requestURL(coordinates: []) == nil)
        #expect(WindsAloftOpenMeteo.requestURL(coordinates: [Coordinate(95, 4)]) == nil)
        #expect(WindsAloftOpenMeteo.requestURL(coordinates: [Coordinate(50, 4)], pressureLevelsHPa: []) == nil)
        #expect(WindsAloftOpenMeteo.hourlyVariables(pressureLevelsHPa: [700]).count == 4)
    }

    @Test func timeParsing() {
        #expect(WindsAloftOpenMeteo.parseTime("2026-12-15T12:00") == t12)
        #expect(WindsAloftOpenMeteo.parseTime("2026-12-15T12:00:00Z") == t12)
        #expect(WindsAloftOpenMeteo.parseTime("2026-02-30T12:00") == nil)
        #expect(WindsAloftOpenMeteo.parseTime("2026-12-15 12:00") == nil)
        #expect(WindsAloftOpenMeteo.parseTime("garbage") == nil)
        #expect(WindsAloftOpenMeteo.parseTime("") == nil)
        #expect(WindsAloftOpenMeteo.parseTime("2026-13-15T12:00") == nil)
    }
}
