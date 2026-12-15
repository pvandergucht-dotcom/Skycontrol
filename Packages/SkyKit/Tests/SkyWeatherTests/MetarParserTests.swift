import Foundation
import Testing
import SkyCore
@testable import SkyWeather

@Suite struct MetarParserTests {
    @Test func brusselsWithTempo() throws {
        let m = try #require(Metar.parse(
            "EBBR 151020Z 24015G25KT 210V270 9999 -RA FEW012 BKN025 08/06 Q1008 TEMPO 4000 RA BKN012",
            referenceDate: testNow))
        #expect(m.station == "EBBR")
        #expect(m.reportType == .metar)
        #expect(m.observationTime == utc(2026, 12, 15, 10, 20))
        #expect(m.wind?.directionTrue == 240 && m.wind?.speedKt == 15 && m.wind?.gustKt == 25)
        #expect(m.wind?.variableFromTrue == 210 && m.wind?.variableToTrue == 270)
        #expect(m.visibilityMetres == 10_000)
        #expect(m.weather.map(\.code) == ["-RA"])
        #expect(m.clouds.map(\.code) == ["FEW012", "BKN025"])
        #expect(m.temperatureC == 8 && m.dewPointC == 6)
        #expect(m.qnhHPa == 1008)
        #expect(m.ceilingFt == 2500)
        #expect(m.flightCategory == .mvfr)
        #expect(m.computedNATOColour == .blue)
        #expect(m.reportedNATOColour == nil)
        #expect(m.unparsedGroups.isEmpty)
        #expect(m.trends.count == 1)
        let trend = try #require(m.trends.first)
        #expect(trend.kind == .temporary)
        #expect(trend.conditions.visibility?.metres == 4000)
        #expect(trend.conditions.weather.map(\.code) == ["RA"])
        #expect(trend.conditions.clouds.map(\.code) == ["BKN012"])
        #expect(trend.code == "TEMPO 4000 RA BKN012")
        #expect(m.temperatureDewPointSpreadC == 2)
        #expect(approx(m.relativeHumidityPercent, 87, 1))
        #expect(m.estimatedConvectiveCloudBaseFtAGL == 800)
    }

    @Test func antwerpAuto() throws {
        let m = try #require(Metar.parse("EBAW 151020Z AUTO 25008KT 9999 NCD 07/03 Q1011", referenceDate: testNow))
        #expect(m.isAutomatic)
        #expect(m.conditions.skyClear == .noCloudDetected)
        #expect(m.ceilingFt == nil)
        #expect(m.flightCategory == .vfr)
        #expect(m.computedNATOColour == .blue)
        #expect(m.qnhHPa == 1011)
        #expect(m.unparsedGroups.isEmpty)
    }

    @Test func beauvechainColourCodes() throws {
        let m = try #require(Metar.parse("EBBL 151025Z 23010KT 8000 SCT015 BKN030 07/05 Q1010 GRN TEMPO YLO",
                                         referenceDate: testNow))
        #expect(m.reportedNATOColour == NATOColourCode(state: .green))
        #expect(m.computedNATOColour == .white)
        #expect(m.flightCategory == .mvfr)
        #expect(m.trends.first?.kind == .temporary)
        #expect(m.trends.first?.conditions.natoColour?.state == .yellow)
        #expect(m.unparsedGroups.isEmpty)
    }

    @Test func ostendShowersAndRecentWeather() throws {
        let m = try #require(Metar.parse("EBOS 151020Z 27022G35KT 3000 +SHRA BKN008CB 09/08 Q1002 RERA",
                                         referenceDate: testNow))
        #expect(m.wind?.gustKt == 35)
        #expect(m.weather.first?.isHeavyPrecipitation == true)
        #expect(m.weather.first?.descriptors == [.showers])
        #expect(m.clouds.first?.type == .cumulonimbus)
        #expect(m.recentWeather.map(\.phenomena) == [[.rain]])
        #expect(m.ceilingFt == 800)
        #expect(m.flightCategory == .ifr)
        #expect(m.computedNATOColour == .yellow)
        #expect(m.hasSignificantConvection)
    }

    @Test func liegeFog() throws {
        let m = try #require(Metar.parse("EBLG 151020Z 00000KT 0400 R04R/0600N FG VV002 02/02 Q1025 NOSIG",
                                         referenceDate: testNow))
        #expect(m.wind?.isCalm == true)
        #expect(m.visibilityMetres == 400)
        #expect(m.runwayVisualRanges.first?.runway == "04R")
        #expect(m.runwayVisualRanges.first?.metres == 600)
        #expect(m.runwayVisualRanges.first?.tendency == .noChange)
        #expect(m.weather.first?.phenomena == [.fog])
        #expect(m.ceilingFt == 200)
        #expect(m.flightCategory == .lifr)
        #expect(m.computedNATOColour == .red)
        #expect(m.trends.map(\.kind) == [.noSignificantChange])
    }

    @Test func luxembourgCavok() throws {
        let m = try #require(Metar.parse("ELLX 151020Z VRB02KT CAVOK 12/03 Q1022 NOSIG", referenceDate: testNow))
        #expect(m.wind?.isVariable == true)
        #expect(m.isCAVOK)
        #expect(m.visibilityMetres == 10_000)
        #expect(m.flightCategory == .vfr)
        #expect(m.computedNATOColour == .blue)
    }

    @Test func prefixesAndTerminator() throws {
        let m = try #require(Metar.parse("METAR EBCI 151020Z 22012KT 9999 SCT035 09/04 Q1015 NOSIG=", referenceDate: testNow))
        #expect(m.reportType == .metar && m.station == "EBCI")
        #expect(m.raw == "METAR EBCI 151020Z 22012KT 9999 SCT035 09/04 Q1015 NOSIG")
        let s = try #require(Metar.parse("SPECI EBKT 151035Z 26018G30KT 2500 TSRA BKN015CB 10/08 Q1004=",
                                         referenceDate: testNow))
        #expect(s.reportType == .speci)
        #expect(s.conditions.hasThunderstorm)
        let cor = try #require(Metar.parse("METAR COR EBGB 151020Z 24008KT 9999 FEW025 08/04 Q1013", referenceDate: testNow))
        #expect(cor.isCorrected && cor.station == "EBGB")
        let cor2 = try #require(Metar.parse("EBZH 151020Z COR 24008KT 9999 FEW025 08/04 Q1013", referenceDate: testNow))
        #expect(cor2.isCorrected)
    }

    @Test func multilineLowercaseAndExtraWhitespace() throws {
        let m = try #require(Metar.parse("  ebsp 151020z   24008kt\n9999  few025\t08/04 q1013 = ", referenceDate: testNow))
        #expect(m.station == "EBSP")
        #expect(m.wind?.speedKt == 8)
        #expect(m.qnhHPa == 1013)
        #expect(m.unparsedGroups.isEmpty)
    }

    @Test func nilReport() throws {
        let m = try #require(Metar.parse("EBKT 151020Z NIL=", referenceDate: testNow))
        #expect(m.isNil)
        #expect(m.flightCategory == nil)
        #expect(m.decodedLines.contains { $0.kind == .status })
    }

    @Test func negativeTemperaturesAndMissingValues() throws {
        let m = try #require(Metar.parse("EBLG 150650Z 05006KT 9999 FEW030 M02/M05 Q1031", referenceDate: testNow))
        #expect(m.temperatureC == -2 && m.dewPointC == -5)
        let auto = try #require(Metar.parse("EBAW 151020Z AUTO /////KT //// // ////// 07/ Q////", referenceDate: testNow))
        #expect(auto.wind == nil)
        #expect(auto.visibility?.metres == nil)
        #expect(auto.weather.first?.isNotObservable == true)
        #expect(auto.temperatureC == 7 && auto.dewPointC == nil)
        #expect(auto.qnhHPa == nil)
        #expect(auto.flightCategory == nil)
        #expect(auto.unparsedGroups.isEmpty)
    }

    @Test func usStyleReport() throws {
        let m = try #require(Metar.parse("KJFK 151051Z 31015G22KT 1 1/2SM BR OVC008 M01/M03 A2992 RMK AO2 SLP132",
                                         referenceDate: testNow))
        #expect(m.visibility?.statuteMiles == 1.5)
        #expect(approx(m.visibilityMetres, 2414, 1))
        #expect(m.altimeterInHg == 29.92)
        #expect(approx(m.qnhHPa, 1013.2, 0.05))
        #expect(m.remarks == "AO2 SLP132")
        #expect(m.flightCategory == .ifr)
        let quarter = try #require(Metar.parse("KBOS 151054Z 00000KT M1/4SM FG VV001 01/01 A3001", referenceDate: testNow))
        #expect(quarter.visibility?.isLessThan == true)
        #expect(quarter.flightCategory == .lifr)
        let clr = try #require(Metar.parse("KLAX 151053Z 25010KT 10SM CLR 18/09 A2995", referenceDate: testNow))
        #expect(clr.conditions.skyClear == .clear && clr.flightCategory == .vfr)
    }

    @Test func rvrMultipleWeatherAndMinimumVisibility() throws {
        let m = try #require(Metar.parse(
            "EBBR 150620Z 03004KT 0600 1500SW R25L/0600U R25R/P2000 R07L/0400V0800D FG BCFG VV003 03/03 Q1028 BECMG 2000",
            referenceDate: testNow))
        #expect(m.visibility?.minimum?.direction == .southWest)
        #expect(m.visibility?.minimum?.metres == 1500)
        #expect(m.runwayVisualRanges.count == 3)
        #expect(m.weather.count == 2)
        #expect(m.trends.first?.kind == .becoming)
        #expect(m.trends.first?.conditions.visibility?.metres == 2000)
        #expect(m.unparsedGroups.isEmpty)
    }

    @Test func windShearRunwayStateAndSeaState() throws {
        let m = try #require(Metar.parse(
            "EBOS 151020Z 27025G40KT 9999 SCT020 09/05 Q0998 WS R26 R26/290045 W12/S4",
            referenceDate: testNow))
        #expect(m.qnhHPa == 998)
        #expect(m.windShear.first?.runway == "26")
        #expect(m.runwayStateGroups == ["R26/290045"])
        #expect(m.seaStateGroups == ["W12/S4"])
        #expect(m.unparsedGroups.isEmpty)
        let all = try #require(Metar.parse("EBBR 151020Z 24015KT 9999 FEW020 08/06 Q1008 WS ALL RWY NOSIG",
                                           referenceDate: testNow))
        #expect(all.windShear.first?.allRunways == true)
        #expect(all.windShear.first?.code == "WS ALL RWY")
        #expect(all.trends.count == 1)
        let snoclo = try #require(Metar.parse("EBLG 151020Z 24015KT 9999 FEW020 M01/M03 Q1008 R/SNOCLO",
                                              referenceDate: testNow))
        #expect(snoclo.runwayStateGroups == ["R/SNOCLO"])
    }

    @Test func blackColourAndTrendTimes() throws {
        let m = try #require(Metar.parse(
            "EBFS 151020Z 24010KT 9999 FEW030 10/05 Q1015 BLACKBLU BECMG FM1100 TL1200 BKN015 WHT",
            referenceDate: testNow))
        #expect(m.reportedNATOColour?.isBlack == true)
        #expect(m.reportedNATOColour?.state == .blue)
        let trend = try #require(m.trends.first)
        #expect(trend.from == utc(2026, 12, 15, 11, 0))
        #expect(trend.until == utc(2026, 12, 15, 12, 0))
        #expect(trend.conditions.natoColour?.state == .white)
        #expect(trend.plainLanguage.hasPrefix("Becoming from 11:00 UTC until 12:00 UTC"))
    }

    @Test func trendTimeAfterMidnight() throws {
        let m = try #require(Metar.parse("EBBR 152320Z 24010KT 9999 FEW030 05/03 Q1015 TEMPO FM0030 3000 BR",
                                         referenceDate: utc(2026, 12, 15, 23, 25)))
        #expect(m.trends.first?.from == utc(2026, 12, 16, 0, 30))
    }

    @Test func remarksAreKeptRawAndNotParsed() throws {
        let m = try #require(Metar.parse("EBBR 151020Z 24015KT 9999 FEW020 08/06 Q1008 RMK BLU QFE1001", referenceDate: testNow))
        #expect(m.remarks == "BLU QFE1001")
        #expect(m.reportedNATOColour == nil)
    }

    @Test func unknownGroupsAreCollected() throws {
        let m = try #require(Metar.parse("EBBR 151020Z 24015KT 9999 XYZZY FEW020 08/06 Q1008 FOO", referenceDate: testNow))
        #expect(m.unparsedGroups == ["XYZZY", "FOO"])
        #expect(m.clouds.count == 1 && m.qnhHPa == 1008)
    }

    @Test func monthAndYearRollover() throws {
        let newYear = try #require(Metar.parse("EBBR 312350Z 24010KT 9999 FEW030 05/03 Q1015",
                                               referenceDate: utc(2027, 1, 1, 0, 10)))
        #expect(newYear.observationTime == utc(2026, 12, 31, 23, 50))
        let early = try #require(Metar.parse("EBBR 010005Z 24010KT 9999 FEW030 05/03 Q1015",
                                             referenceDate: utc(2026, 12, 31, 23, 58)))
        #expect(early.observationTime == utc(2027, 1, 1, 0, 5))
        // 31st does not exist in November: resolves to 31 October when "now" is early November.
        let oct = try #require(Metar.parse("EBBR 312350Z 24010KT 9999 FEW030 05/03 Q1015",
                                           referenceDate: utc(2026, 11, 1, 0, 20)))
        #expect(oct.observationTime == utc(2026, 10, 31, 23, 50))
        // Leap day.
        let leap = try #require(Metar.parse("EBBR 291200Z 24010KT 9999 FEW030 05/03 Q1015",
                                            referenceDate: utc(2028, 3, 1, 1, 0)))
        #expect(leap.observationTime == utc(2028, 2, 29, 12, 0))
    }

    @Test func malformedInputNeverCrashes() {
        let junk = ["", "   ", "=", "HELLO", "METAR", "EBBR", "12345 678", "%%%% ####", "TEMPO BECMG",
                    "EBBR XXXXXX", "METAR SPECI COR", "Q1013 24015KT", "EBBR 999999Z", "EBBR 15102", "R25L/ R/ / // ///",
                    String(repeating: "9", count: 5000), "EBBR 151020Z " + String(repeating: "R", count: 300)]
        for text in junk {
            _ = Metar.parse(text, referenceDate: testNow)
        }
        #expect(Metar.parse("", referenceDate: testNow) == nil)
        #expect(Metar.parse("HELLO", referenceDate: testNow) == nil)
        #expect(Metar.parse("EBBR", referenceDate: testNow) == nil)
        #expect(Metar.parse("12345 678", referenceDate: testNow) == nil)
        #expect(Metar.parse("EBBR XXXXXX", referenceDate: testNow) == nil)
        #expect(Metar.parse("EBBR 151020Z", referenceDate: testNow)?.observationTime != nil)
    }

    @Test func parseAllSplitsReports() {
        let text = """
        EBBR 151020Z 24015KT 9999 FEW020 08/06 Q1008 NOSIG=
        EBAW 151020Z AUTO 25008KT 9999 NCD 07/03 Q1011=
        METAR EBLG 151020Z 00000KT 0400 FG VV002
              02/02 Q1025 NOSIG
        EBOS 151020Z 27022G35KT 3000 +SHRA BKN008CB 09/08 Q1002
        garbage line
        """
        let all = Metar.parseAll(text, referenceDate: testNow)
        #expect(all.map(\.station) == ["EBBR", "EBAW", "EBLG", "EBOS"])
        #expect(all[2].qnhHPa == 1025)
        #expect(all[3].unparsedGroups == ["GARBAGE", "LINE"])
    }

    @Test func pressureAndDensityAltitude() throws {
        let m = try #require(Metar.parse("EBBR 151020Z 24015KT 9999 FEW020 08/06 Q1008", referenceDate: testNow))
        // EBBR elevation 184 ft (approx.). QNH 1008 → ≈ 144 ft above the 1013.25 datum.
        let pa = try #require(m.pressureAltitudeFt(elevationFt: 184))
        #expect(abs(pa - 328) < 3)
        let da = try #require(m.densityAltitudeFt(elevationFt: 184))
        #expect(abs(da - (pa + 118.8 * (8 - Atmosphere.isaTemperatureC(pressureAltitudeFt: pa)))) < 0.01)
        #expect(da < pa) // colder than ISA

        let hot = try #require(Metar.parse("EBCI 151320Z 24005KT CAVOK 32/14 Q1013", referenceDate: testNow))
        let hotDA = try #require(hot.densityAltitudeFt(elevationFt: 614))
        #expect(hotDA > 2600 && hotDA < 2800)
        let noQNH = try #require(Metar.parse("EBCI 151320Z 24005KT CAVOK 32/14", referenceDate: testNow))
        #expect(noQNH.pressureAltitudeFt(elevationFt: 614) == nil)
        #expect(noQNH.densityAltitudeFt(elevationFt: 614) == nil)
    }

    @Test func ageAndOutdated() throws {
        let m = try #require(Metar.parse("EBBR 151020Z 24015KT 9999 FEW020 08/06 Q1008", referenceDate: testNow))
        #expect(m.age(at: testNow) == 600)
        #expect(!m.isOutdated(at: testNow))
        #expect(m.isOutdated(at: testNow.addingTimeInterval(2 * 3600)))
    }

    @Test func codableRoundTrip() throws {
        let m = try #require(Metar.parse("EBBL 151025Z 23010KT 8000 SCT015 BKN030 07/05 Q1010 GRN TEMPO YLO",
                                         referenceDate: testNow))
        let data = try JSONEncoder().encode(m)
        let back = try JSONDecoder().decode(Metar.self, from: data)
        #expect(back == m)
    }
}

@Suite struct MetarDecodeTests {
    @Test func brusselsDecode() throws {
        let m = try #require(Metar.parse(
            "EBBR 151020Z 24015G25KT 210V270 9999 -RA FEW012 BKN025 08/06 Q1008 TEMPO 4000 RA BKN012",
            referenceDate: testNow))
        let lines = m.decodedLines
        func value(_ kind: WeatherDecodedLine.Kind) -> String? { lines.first { $0.kind == kind }?.value }
        #expect(value(.station) == "EBBR")
        #expect(value(.time) == "15 Dec 10:20 UTC")
        #expect(value(.wind) == "240° true at 15 kt, gusting 25 kt, varying between 210° and 270°")
        #expect(value(.visibility) == "10 km or more")
        #expect(value(.weather) == "Light rain")
        #expect(value(.clouds) == "Few at 1200 ft; broken at 2500 ft")
        #expect(value(.temperature) == "8 °C, dew point 6 °C (spread 2 °C)")
        #expect(value(.pressure) == "QNH 1008 hPa (29.77 inHg)")
        #expect(value(.trend) == "Temporarily: visibility 4000 m, moderate rain, broken at 1200 ft")
        #expect(value(.ceiling) == "2500 ft above aerodrome level")
        #expect(value(.flightCategory) == "MVFR — Marginal VFR")
        #expect(Set(lines.map(\.id)).count == lines.count)
    }

    @Test func cavokAndColourDecode() throws {
        let m = try #require(Metar.parse("ELLX 151020Z VRB02KT CAVOK 12/03 Q1022 NOSIG", referenceDate: testNow))
        let lines = m.decodedLines
        #expect(lines.first { $0.kind == .visibility }?.value.hasPrefix("CAVOK") == true)
        #expect(lines.first { $0.kind == .wind }?.value == "Variable at 2 kt")
        #expect(lines.first { $0.kind == .trend }?.value == "No significant change expected in the next 2 hours")
        #expect(lines.first { $0.kind == .ceiling }?.value == "No ceiling")

        let bl = try #require(Metar.parse("EBBL 151025Z 23010KT 8000 SCT015 BKN030 07/05 Q1010 GRN TEMPO YLO",
                                          referenceDate: testNow))
        let colour = bl.decodedLines.filter { $0.kind == .colourState }.map(\.value)
        #expect(colour.contains { $0.hasPrefix("GRN — Green") })
        #expect(colour.contains { $0.hasPrefix("WHT — White") })
    }

    @Test func unparsedAndRemarksDecode() throws {
        let m = try #require(Metar.parse("EBBR 151020Z 24015KT 9999 XYZZY FEW020 08/06 Q1008 RMK TEST", referenceDate: testNow))
        let lines = m.decodedLines
        #expect(lines.first { $0.kind == .unparsed }?.value == "XYZZY")
        #expect(lines.first { $0.kind == .remarks }?.value == "TEST")
    }
}
