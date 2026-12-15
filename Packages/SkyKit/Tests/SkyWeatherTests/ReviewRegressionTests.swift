import Foundation
import Testing
import SkyCore
@testable import SkyWeather

/// Regression tests for defects found in the adversarial review of SkyWeather.
@Suite struct WeatherReviewRegressionTests {
    private func metar(_ text: String, _ reference: Date = testNow) throws -> Metar {
        try #require(Metar.parse(text, referenceDate: reference))
    }

    // MARK: RVR vs runway state

    @Test func allMissingRunwayStateIsNotAnRVR() throws {
        // R25L/ + six slashes = runway-state group with every element missing.
        #expect(MetarRunwayVisualRange(code: "R25L///////") == nil)
        let m = try metar("EBBR 151020Z 24010KT 9999 FEW020 M01/M03 Q1008 R25L///////")
        #expect(m.runwayVisualRanges.isEmpty)
        #expect(m.runwayStateGroups == ["R25L///////"])
        #expect(m.unparsedGroups.isEmpty)
        // R25L/ + four slashes (+ one for the missing tendency) is still an RVR "not available".
        let five = try #require(MetarRunwayVisualRange(code: "R25L//////"))
        #expect(five.metres == nil && five.tendency == nil && five.runway == "25L")
        let withTendency = try #require(MetarRunwayVisualRange(code: "R25L/////N"))
        #expect(withTendency.metres == nil && withTendency.tendency == .noChange)
        // US feet form with a separator before the tendency.
        let us = try #require(MetarRunwayVisualRange(code: "R04/2000V3000FT/U"))
        #expect(us.reportedInFeet && us.tendency == .upward)
        #expect(approx(us.metres, 609.6) && approx(us.variableMaximumMetres, 914.4))
        #expect(MetarRunwayVisualRange(code: "R04/0600/")?.metres == 600)
        #expect(MetarRunwayVisualRange(code: "R04/") == nil)
        #expect(MetarRunwayVisualRange(code: "R04///") == nil)
    }

    // MARK: Statute-mile flight category

    @Test func statuteMileReportsUseFAAThresholds() throws {
        // 5 SM = 8047 m: MVFR by the FAA definition (3–5 SM inclusive), not VFR.
        #expect(try metar("KJFK 151051Z 31015KT 5SM BR FEW030 M01/M03 A2992").flightCategory == .mvfr)
        #expect(try metar("KJFK 151051Z 31015KT 6SM HZ FEW030 M01/M03 A2992").flightCategory == .vfr)
        #expect(try metar("KJFK 151051Z 31015KT 3SM BR FEW030 M01/M03 A2992").flightCategory == .mvfr)
        #expect(try metar("KJFK 151051Z 31015KT 2 3/4SM BR FEW030 M01/M03 A2992").flightCategory == .ifr)
        #expect(try metar("KJFK 151051Z 31015KT 1SM BR FEW030 M01/M03 A2992").flightCategory == .ifr)
        #expect(try metar("KJFK 151051Z 31015KT 3/4SM BR FEW030 M01/M03 A2992").flightCategory == .lifr)
        #expect(try metar("KJFK 151051Z 31015KT P6SM OVC030 M01/M03 A2992").flightCategory == .mvfr) // ceiling 3000
        #expect(WeatherFlightCategory.from(ceilingFt: nil, visibilityStatuteMiles: 5) == .mvfr)
        #expect(WeatherFlightCategory.from(ceilingFt: nil, visibilityStatuteMiles: 5.01) == .vfr)
        #expect(WeatherFlightCategory.from(ceilingFt: 400, visibilityStatuteMiles: 10) == .lifr)
        // Metric reports keep the metre thresholds of the spec.
        #expect(try metar("EBBR 151020Z 24010KT 8000 FEW030 08/06 Q1008").flightCategory == .mvfr)
        #expect(try metar("EBBR 151020Z 24010KT 9000 FEW030 08/06 Q1008").flightCategory == .vfr)
        // The decode uses the same category.
        let decoded = try metar("KJFK 151051Z 31015KT 5SM BR FEW030 M01/M03 A2992").decodedLines
        #expect(decoded.first { $0.kind == .flightCategory }?.value == "MVFR — Marginal VFR")
    }

    // MARK: Cloud that cannot be assessed

    @Test func ceilingOfUnknownHeightIsNeverGood() throws {
        let minima = WeatherPersonalMinima()
        let bkn = try metar("EBAW 151020Z AUTO 24010KT 9999 BKN/// 07/03 Q1011")
        #expect(bkn.ceilingFt == nil)
        #expect(bkn.conditions.hasCeilingOfUnknownHeight)
        let a = minima.assess(metar: bkn)
        #expect(a.rating == .marginal)
        #expect(a.reasons.contains { $0.factor == .ceiling && $0.message == "broken/overcast cloud of unknown height" })
        #expect(bkn.decodedLines.first { $0.kind == .ceiling }?.value == "Broken/overcast cloud of unknown height")
        // A known ceiling plus an unknown-height layer: the known one is still assessed.
        let both = try metar("EBAW 151020Z AUTO 24010KT 9999 OVC/// BKN012 07/03 Q1011")
        #expect(both.ceilingFt == 1200)
        let b = minima.assess(metar: both)
        #expect(b.rating == .belowMinima)
        #expect(b.reasons.contains { $0.message == "broken/overcast cloud of unknown height" })
    }

    @Test func cloudOfUnknownAmountAtLowHeight() throws {
        let minima = WeatherPersonalMinima()
        let low = try metar("EBAW 151020Z AUTO 24010KT 9999 ///006 07/03 Q1011")
        #expect(low.conditions.lowestCloudOfUnknownAmountFt == 600)
        let a = minima.assess(metar: low)
        #expect(a.rating == .marginal)
        #expect(a.reasons.map(\.message) == ["cloud of unknown amount at 600 ft (possible ceiling)"])
        // High enough above the minimum + margin (1500 + 500 ft): nothing to report.
        #expect(minima.assess(metar: try metar("EBAW 151020Z AUTO 24010KT 9999 ///060 07/03 Q1011")).rating == .good)
        // Below an already known (lower) ceiling it adds nothing.
        let under = minima.assess(metar: try metar("EBAW 151020Z AUTO 24010KT 9999 BKN004 ///008 07/03 Q1011"))
        #expect(!under.reasons.contains { $0.message.contains("unknown amount") })
    }

    @Test func noCloudInformationIsFlagged() throws {
        let minima = WeatherPersonalMinima()
        let auto = try metar("EBAW 151020Z AUTO 24010KT 9999 ////// 07/03 Q1011")
        #expect(!auto.conditions.hasCloudInformation)
        let a = minima.assess(metar: auto)
        #expect(a.rating == .marginal)
        #expect(a.reasons.contains { $0.factor == .missingData && $0.message == "cloud not reported" })
        // NCD / NSC / CAVOK / VV are information.
        #expect(try metar("EBAW 151020Z AUTO 24010KT 9999 NCD 07/03 Q1011").conditions.hasCloudInformation)
        #expect(try metar("ELLX 151020Z VRB02KT CAVOK 12/03 Q1022").conditions.hasCloudInformation)
        #expect(try metar("EBLG 151020Z 00000KT 0400 FG VV/// 02/02 Q1025").conditions.hasCloudInformation)
    }

    // MARK: NOAA bulletin header

    @Test func bulletinHeaderIsSkipped() throws {
        let m = try metar("2026/12/15 10:20\nEBBR 151020Z 24010KT 9999 FEW020 08/06 Q1008")
        #expect(m.station == "EBBR")
        #expect(m.raw == "EBBR 151020Z 24010KT 9999 FEW020 08/06 Q1008")
        let t = try #require(Taf.parse("2026/12/15 11:00\nTAF EBBR 151100Z 1512/1618 24012KT 9999 SCT030",
                                       referenceDate: testNow))
        #expect(t.station == "EBBR" && t.validFrom == utc(2026, 12, 15, 12))
        #expect(WeatherReportText.isBulletinHeaderToken("2026/12/15"))
        #expect(WeatherReportText.isBulletinHeaderToken("10:20"))
        #expect(!WeatherReportText.isBulletinHeaderToken("08/06"))
        #expect(!WeatherReportText.isBulletinHeaderToken("1512/1618"))
        #expect(!WeatherReportText.isBulletinHeaderToken("1:20"))
        // A header alone is not a report.
        #expect(Metar.parse("2026/12/15 10:20", referenceDate: testNow) == nil)
    }

    // MARK: METAR trends in the minima

    @Test func trendsAreChainedAfterBecoming() throws {
        let m = try metar("EBBR 151020Z 24010KT 9999 FEW020 08/06 Q1008 BECMG 3000 BR TEMPO BKN008")
        let a = WeatherPersonalMinima().assess(metar: m)
        // The TEMPO applies to the conditions after the BECMG (3000 m), not to the 9999 observation.
        #expect(a.reasons.contains { $0.message == "Trend TEMPO: visibility 3000 m below minimum 5 km" })
        #expect(a.reasons.contains { $0.message == "Trend TEMPO: ceiling 800 ft below minimum 1500 ft" })
        #expect(a.flightCategory == .ifr)
        // A TEMPO does not become the basis of later trends.
        let t = try metar("EBBR 151020Z 24010KT 9999 FEW020 08/06 Q1008 TEMPO 3000 BR BECMG BKN008")
        let b = WeatherPersonalMinima().assess(metar: t)
        #expect(!b.reasons.contains { $0.message.hasPrefix("Trend BECMG: visibility") })
    }

    @Test func outdatedObservation() throws {
        let m = try metar("EBBR 151020Z 24010KT 9999 FEW030 08/06 Q1008")
        let minima = WeatherPersonalMinima()
        #expect(minima.assess(metar: m).rating == .good) // no reference time → no age check
        #expect(minima.assess(metar: m, at: testNow).rating == .good) // 10 min old
        let old = minima.assess(metar: m, at: utc(2026, 12, 15, 13, 30))
        #expect(old.rating == .marginal)
        #expect(old.reasons.map(\.message) == ["EBBR: observation 3 h 10 min old"])
        #expect(minima.assess(metar: m, at: utc(2026, 12, 15, 11, 50)).rating == .good) // exactly 90 min: not outdated
        #expect(minima.assess(metar: m, at: utc(2026, 12, 15, 11, 51)).reasons.map(\.message) == ["EBBR: observation 91 min old"])
        let noTime = try metar("EBBR 24010KT 9999 FEW030 08/06 Q1008")
        #expect(noTime.observationTime == nil)
        #expect(minima.assess(metar: noTime, at: testNow).reasons.first?.message == "EBBR: observation time unknown")
        #expect(WeatherPersonalMinima.durationText(45 * 60) == "45 min")
        #expect(WeatherPersonalMinima.durationText(125 * 60) == "2 h 05 min")
        #expect(WeatherPersonalMinima.durationText(-5) == "0 min")
    }

    // MARK: Time resolution

    @Test func staleReportIsNotPlacedInTheFuture() throws {
        // Day 16 read on 15 Dec: last month's report, not tomorrow's (which would look fresh).
        let stale = try metar("EBKT 161020Z 24010KT 9999 FEW030 08/06 Q1008")
        #expect(stale.observationTime == utc(2026, 11, 16, 10, 20))
        #expect(stale.isOutdated(at: testNow))
        // Small clock skew and a reference taken a few hours early still resolve to the same day.
        #expect(try metar("EBBR 151045Z 24010KT 9999 FEW030 08/06 Q1008").observationTime == utc(2026, 12, 15, 10, 45))
        #expect(try metar("EBBR 151020Z 24010KT 9999 FEW030 08/06 Q1008", utc(2026, 12, 15, 0, 0)).observationTime
            == utc(2026, 12, 15, 10, 20))
        // Day 31 read on 1 Dec (November has 30 days): 31 October.
        #expect(try metar("EBBR 311200Z 24010KT 9999 FEW030 08/06 Q1008", utc(2026, 12, 1, 6)).observationTime
            == utc(2026, 10, 31, 12))
        // Same rule for the TAF issue time; the validity follows the issue time.
        let taf = try #require(Taf.parse("TAF EBBR 161100Z 1612/1718 24012KT 9999 SCT030", referenceDate: testNow))
        #expect(taf.issueTime == utc(2026, 11, 16, 11))
        #expect(taf.validFrom == utc(2026, 11, 16, 12) && taf.validUntil == utc(2026, 11, 17, 18))
        #expect(taf.forecast(at: testNow) == nil)
        #expect(WeatherTime.resolvePast(day: 15, hour: 24, minute: 0, notAfter: testNow) == utc(2026, 12, 16, 0))
        #expect(WeatherTime.resolvePast(day: 0, hour: 10, minute: 0, notAfter: testNow) == nil)
    }

    @Test func observationFromTheFutureIsNotCurrent() {
        let soon = Metar(station: "EBBR", observationTime: testNow.addingTimeInterval(30 * 60))
        #expect(!soon.isOutdated(at: testNow)) // clock skew
        let later = Metar(station: "EBBR", observationTime: testNow.addingTimeInterval(2 * 3600))
        #expect(later.isOutdated(at: testNow))
        #expect(Metar(station: "EBBR").isOutdated(at: testNow)) // unknown time
    }

    @Test func openMeteoUnixTimesAreAlreadyUTC() throws {
        let json = """
        {"latitude":50.9,"longitude":4.5,"utc_offset_seconds":3600,
         "hourly":{"time":[\(Int(utc(2026, 12, 15, 12).timeIntervalSince1970))],
           "wind_speed_850hPa":[20],"wind_direction_850hPa":[250]}}
        """
        let f = try WindsAloftOpenMeteo.decode(Data(json.utf8))
        #expect(f.points.first?.hours.first?.time == utc(2026, 12, 15, 12))
    }

    @Test func rankingIsDeterministicForParallelRunways() {
        let ends = [RunwayEnd(ident: "25L", trueHeading: 245), RunwayEnd(ident: "25R", trueHeading: 245),
                    RunwayEnd(ident: "07R", trueHeading: 65), RunwayEnd(ident: "07L", trueHeading: 65)]
        let a = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 240, speedKt: 12), runwayEnds: ends)
        #expect(a.ranked.map(\.runwayIdent) == ["25L", "25R", "07R", "07L"])
        let b = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 240, speedKt: 12), runwayEnds: Array(ends.reversed()))
        #expect(b.best?.runwayIdent == "25R")
    }

    // MARK: Runway wind

    @Test func runwayComponentIdsAreUnique() {
        // e.g. a paved and a grass strip with the same designator.
        let ends = [RunwayEnd(ident: "H1"), RunwayEnd(ident: "24", trueHeading: 240), RunwayEnd(ident: "24", trueHeading: 240),
                    RunwayEnd(ident: "06", trueHeading: 60)]
        let a = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 240, speedKt: 10), runwayEnds: ends)
        #expect(a.components.map(\.id) == ["24#1", "24#2", "06#3"])
        #expect(a.components.map(\.inputIndex) == [1, 2, 3])
        #expect(Set(a.components.map(\.id)).count == a.components.count)
    }

    @Test func nonFiniteWindInputsDoNotTrap() {
        let ends = TestRunways.grimbergen + TestRunways.antwerp
        let nanDirection = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: .nan, speedKt: 10), runwayEnds: ends)
        #expect(nanDirection.windDirectionTrue == nil)
        #expect(nanDirection.best == nil)
        #expect(nanDirection.components.allSatisfy { $0.isDirectionVariable && $0.maximumCrosswindKt == 10 })
        _ = nanDirection.components.map(\.summary)

        let badSector = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 200, speedKt: 12), runwayEnds: ends,
                                                  variableFromTrue: .nan, variableToTrue: 240)
        #expect(badSector.variableFromTrue == nil && badSector.variableToTrue == nil)
        #expect(badSector.best?.runwayIdent == "19")

        let infinite = WeatherRunwayWindAnalysis(wind: Wind(directionTrue: 200, speedKt: .infinity, gustKt: .nan),
                                                 runwayEnds: ends, magneticVariation: .infinity)
        #expect(infinite.windSpeedKt == 0 && infinite.gustKt == nil)
        #expect(infinite.components.count == 4) // designator ends use variation 0 instead of ∞
        _ = infinite.components.map(\.summary)
        #expect(WeatherRunwayWindAnalysis.runwayHeadingTrue(for: RunwayEnd(ident: "29"), magneticVariation: .nan) == nil)
        #expect(WeatherRunwayWindAnalysis.runwayHeadingTrue(for: RunwayEnd(ident: "29", trueHeading: .nan),
                                                            magneticVariation: 2) == 292)
    }

    @Test func nonFiniteMinimaDoNotTrap() throws {
        var minima = WeatherPersonalMinima()
        minima.maximumWindKt = .infinity     // "no limit"
        minima.maximumCrosswindKt = .nan
        minima.minimumVisibilityMetres = .nan
        minima.minimumCeilingFt = -.infinity
        let a = minima.assess(metar: try metar("EBOS 151020Z 27045G60KT 3000 +SHRA BKN008CB 09/08 Q1002"),
                              runwayEnds: TestRunways.brussels)
        #expect(!a.reasons.contains { $0.factor == .wind || $0.factor == .crosswind })
        #expect(a.reasons.contains { $0.factor == .gust && $0.rating == .belowMinima })
        #expect(a.rating == .belowMinima)
        #expect(wxRoundedInt(.nan) == 0)
        #expect(wxRoundedInt(.infinity) == Int.max && wxRoundedInt(-.infinity) == Int.min)
        #expect(wxRoundedInt(2.5) == 3 && wxRoundedInt(-2.4) == -2)
    }

    // MARK: Present weather

    @Test func thunderstormIntensityQualifiesPrecipitation() throws {
        func plain(_ code: String) throws -> String { try #require(MetarPresentWeather(code: code)).plainLanguage }
        #expect(try plain("+TSRA") == "thunderstorm with heavy rain")
        #expect(try plain("-TSRA") == "thunderstorm with light rain")
        #expect(try plain("TSRA") == "thunderstorm with moderate rain")
        #expect(try plain("TSGRRA") == "thunderstorm with moderate hail and rain")
        #expect(try plain("+TSSNGS") == "thunderstorm with heavy snow and small hail / snow pellets")
        #expect(try plain("TS") == "thunderstorm")
        #expect(try plain("VCTS") == "thunderstorm in the vicinity")
        #expect(try plain("-FZRA") == "light freezing rain")
        #expect(try plain("+SHSN") == "heavy snow showers")
        let speci = try metar("SPECI EBCI 151035Z 26018G30KT 2500 +TSRA BKN015CB 10/08 Q1004")
        #expect(speci.decodedLines.first { $0.kind == .weather }?.value == "Thunderstorm with heavy rain")
    }

    // MARK: Winds aloft

    @Test(.timeLimit(.minutes(1)))
    func freezingLevelScanIsBoundedForAbsurdProfiles() throws {
        let p = WindsAloftGridPoint(coordinate: Coordinate(50.9, 4.5), hours: [
            WindsAloftHour(time: utc(2026, 12, 15, 12), levels: [
                WindLevel(altitudeFt: 1000, wind: Wind(directionTrue: 270, speedKt: 10), temperatureC: 5),
                WindLevel(altitudeFt: 1e12, wind: Wind(directionTrue: 270, speedKt: 10), temperatureC: -50),
            ]),
        ])
        let fl = try #require(WindsAloftForecast(points: [p]).freezingLevel(at: p.coordinate, time: utc(2026, 12, 15, 12)))
        #expect(fl.kind == .crossing)
        #expect(fl.crossingsFt.count == 1)
    }

    @Test func openMeteoUnitsAndImplausibleValues() throws {
        let json = """
        {"latitude":50.9,"longitude":4.5,
         "hourly_units":{"time":"iso8601","wind_speed_850hPa":"km/h","temperature_850hPa":"°F",
                         "wind_speed_700hPa":"m/s","wind_speed_500hPa":"furlongs/fortnight",
                         "geopotential_height_850hPa":"m"},
         "hourly":{"time":["2026-12-15T12:00"],
           "wind_speed_850hPa":[37.04],"wind_direction_850hPa":[250],"temperature_850hPa":[32.0],
           "geopotential_height_850hPa":[1.0e9],
           "wind_speed_700hPa":[10.0],"wind_direction_700hPa":[260],"temperature_700hPa":[500.0],
           "geopotential_height_700hPa":[3000.0],
           "wind_speed_500hPa":[20.0],"wind_direction_500hPa":[270]}}
        """
        let f = try WindsAloftOpenMeteo.decode(Data(json.utf8))
        let levels = try #require(f.points.first?.hours.first?.levels)
        #expect(levels.count == 2) // 500 hPa in an unknown unit is dropped, not guessed
        let l850 = levels[0], l700 = levels[1]
        #expect(approx(l850.wind.speedKt, 20, 0.01))                       // 37.04 km/h
        #expect(approx(l850.temperatureC, 0, 1e-9))                        // 32 °F
        #expect(approx(l850.altitudeFt, Atmosphere.isaAltitudeFt(pressureHPa: 850), 1e-9)) // absurd height → ISA
        #expect(approx(l700.wind.speedKt, 19.44, 0.01))                    // 10 m/s
        #expect(l700.temperatureC == nil)                                  // 500 °C rejected
        #expect(approx(l700.altitudeFt, 9842.5, 0.1))
        #expect(WindsAloftOpenMeteo.knots(10, unit: "mp/h").map { approx($0, 8.69, 0.01) } == true)
        #expect(WindsAloftOpenMeteo.knots(10, unit: nil) == 10)
        #expect(WindsAloftOpenMeteo.knots(10, unit: " KN ") == 10)
        #expect(WindsAloftOpenMeteo.celsius(-60, unit: "°C") == -60)
        #expect(WindsAloftOpenMeteo.feet(1000, unit: "parsecs") == nil)
    }

    @Test func displayStringsNeverTrapOnNonFiniteValues() {
        #expect(WindsAloftTable.Cell(id: 0, altitudeFt: 0, wind: nil, temperatureC: -.infinity).temperatureText == "--")
        #expect(WindsAloftTable.Cell(id: 0, altitudeFt: 0, wind: nil, temperatureC: -1e300).temperatureText.hasPrefix("-"))
        #expect(WindsAloftTable.Cell(id: 0, altitudeFt: 0, wind: nil, temperatureC: -0.4).temperatureText == "+00")
        #expect(WindsAloftTable.Cell(id: 0, altitudeFt: 0, wind: nil, temperatureC: -12.6).temperatureText == "-13")
        #expect(WindsAloftTable.Row(altitudeFt: .nan, cells: []).altitudeText == "0 ft")
        _ = WindsAloftTable.Row(altitudeFt: 1e300, cells: []).id
        _ = WindsAloftFreezingLevel(kind: .crossing, altitudeFt: 1e300, crossingsFt: [], lowestLevelFt: -1e300,
                                    highestLevelFt: .nan).description
        let w = MetarWind(directionTrue: .nan, speedKt: .infinity, gustKt: .nan, variableFromTrue: .infinity,
                          variableToTrue: -1e300)
        _ = w.description
        _ = w.plainLanguage
        _ = WeatherConditions(wind: w, clouds: [MetarCloudLayer(cover: .broken, heightFt: .nan)]).plainLanguageSummary
        _ = MetarCloudLayer(cover: .verticalVisibility, heightFt: .infinity).plainLanguage
        _ = MetarRunwayVisualRange(runway: "25", metres: .infinity, variableMaximumMetres: .nan).plainLanguage
        _ = MetarVisibility(metres: .nan, reportedUnit: .statuteMiles, statuteMiles: .nan).plainLanguage
        _ = MetarVisibility(metres: -.infinity).plainLanguage
        _ = WeatherRunwayWindComponents(runwayIdent: "25", runwayHeadingTrue: 245, headwindKt: .nan, crosswindKt: .infinity,
                                        crosswindSide: .left, gustHeadwindKt: -.infinity, gustCrosswindKt: .nan,
                                        maximumCrosswindKt: .nan, maximumTailwindKt: 0).summary
    }

    @Test func weightingPowerIsSanitised() {
        #expect(WindsAloftForecast(points: [], weightingPower: .nan).weightingPower == 2)
        #expect(WindsAloftForecast(points: [], weightingPower: -3).weightingPower == 0)
        #expect(WindsAloftForecast(points: [], weightingPower: 1).weightingPower == 1)
    }
}

// MARK: - Fuzzing

/// Deterministic pseudo-random generator (SplitMix64) so fuzz failures are reproducible.
private struct WeatherFuzzRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct WeatherFuzzTests {
    static let vocabulary = [
        "METAR", "SPECI", "TAF", "AMD", "COR", "CNL", "NIL", "AUTO", "CCA", "EBBR", "EBAW", "EBLG", "ELLX", "EBBL",
        "151020Z", "312350Z", "010005Z", "999999Z", "1512/1618", "3122/3124", "0100/0124", "1524/1606", "3299/9999",
        "151018", "1215", "FM151200", "FM1600", "FM", "BECMG", "TEMPO", "INTER", "PROB30", "PROB40", "PROB99", "NOSIG",
        "FM1100", "TL1200", "AT2400", "TX10/1514Z", "TNM02/1606Z", "TX/", "24015G25KT", "VRB02KT", "00000KT", "/////KT",
        "27008MPS", "09036KMH", "270P99KT", "210V270", "350V030", "9999", "0400", "0000", "////", "9999NDV", "1500SW",
        "10SM", "1", "1/2SM", "M1/4SM", "P6SM", "10KM", "CAVOK", "NSW", "NSC", "NCD", "SKC", "CLR", "R25L/0600U",
        "R07/P2000", "R07/0400V0800D", "R25L//////", "R25L///////", "R04/2000V3000FT/U", "R26/290045", "R/SNOCLO",
        "-RA", "+TSRA", "VCSH", "FZFG", "//", "BCFG", "+FC", "SHRA", "FEW012", "BKN008CB", "OVC///", "//////CB",
        "///006", "VV002", "VV///", "08/06", "M02/M05", "/////", "12/", "Q1008", "Q////", "A2992", "RERA", "RE//",
        "WS", "R25L", "ALL", "RWY", "W12/S4", "GRN", "BLACKBLU", "YLO1", "RMK", "=", "XYZZY", "R", "V", "G", "KT",
        "", "/", "M", "P", "1/0SM", "99999999", "R99/0600", "BKN", "FEW01", "TSGRRA", "2026/12/15", "10:20",
    ]

    @Test func randomReportsNeverCrash() {
        var rng = WeatherFuzzRNG(state: 0x5EED_CAFE)
        let minima = WeatherPersonalMinima()
        let ends = TestRunways.brussels + TestRunways.antwerp
        for _ in 0..<1500 {
            let count = Int.random(in: 0...24, using: &rng)
            let tokens = (0..<count).map { _ in Self.vocabulary.randomElement(using: &rng) ?? "" }
            let text = tokens.joined(separator: Bool.random(using: &rng) ? " " : "\n")
            if let m = Metar.parse(text, referenceDate: testNow) {
                _ = m.decodedLines
                _ = m.flightCategory
                _ = m.computedNATOColour
                _ = m.densityAltitudeFt(elevationFt: 184)
                _ = minima.assess(metar: m, runwayEnds: ends, magneticVariation: 2, at: testNow)
                if let w = m.wind { _ = WeatherRunwayWindAnalysis(metarWind: w, runwayEnds: ends).ranked.map(\.summary) }
            }
            if let t = Taf.parse(text, referenceDate: testNow) {
                _ = t.decodedLines
                _ = t.timeline.map(\.worstFlightCategory)
                _ = t.forecast(at: testNow)?.plainLanguage
                _ = t.worstFlightCategory(from: testNow, to: testNow.addingTimeInterval(86_400))
                _ = minima.assess(taf: t, from: testNow, to: testNow.addingTimeInterval(6 * 3600), runwayEnds: ends)
            }
            _ = Metar.parseAll(text, referenceDate: testNow)
            _ = Taf.parseAll(text, referenceDate: testNow)
        }
    }

    @Test func randomCharactersNeverCrashElementParsers() {
        var rng = WeatherFuzzRNG(state: 42)
        let alphabet = Array("0123456789/VRBGKTMPSNEWLCRFTXDZAUOHIQ+- ")
        for _ in 0..<5000 {
            let length = Int.random(in: 0...14, using: &rng)
            let s = String((0..<length).map { _ in alphabet.randomElement(using: &rng) ?? "0" })
            _ = MetarWind(code: s)?.plainLanguage
            _ = MetarVisibility(code: s)?.plainLanguage
            _ = MetarDirectionalVisibility(code: s)?.plainLanguage
            _ = MetarRunwayVisualRange(code: s)?.plainLanguage
            _ = MetarPresentWeather(code: s)?.plainLanguage
            _ = MetarCloudLayer(code: s)?.plainLanguage
            _ = NATOColourCode(code: s)?.plainLanguage
            _ = MetarWind.parseVariableSector(s)
            _ = Metar.parseTemperature(s)
            _ = Metar.parsePressure(s)
            _ = Metar.isRunwayStateGroup(s)
            _ = Metar.isSeaStateGroup(s)
            _ = WeatherTime.parsePeriod(s)
            _ = WeatherTime.parseDayHourMinute(s)
            _ = WindsAloftOpenMeteo.parseTime(s)
            _ = Metar.parse(s, referenceDate: testNow)
            _ = Taf.parse(s, referenceDate: testNow)
        }
    }
}
