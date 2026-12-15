import Foundation
import Testing
import SkyCore
@testable import SkyWeather

@Suite struct WeatherEdgeCaseTests {
    @Test func airportConveniences() throws {
        let ebkt = Airport(id: "EBKT", icao: "EBKT", name: "Kortrijk-Wevelgem", type: .regional,
                           coordinate: Coordinate(50.8172, 3.2047), elevationFt: 64)
        let m = try #require(Metar.parse("EBKT 151020Z 24010KT 9999 FEW030 10/05 Q1003", referenceDate: testNow))
        #expect(m.pressureAltitudeFt(at: ebkt) == m.pressureAltitudeFt(elevationFt: 64))
        #expect(m.densityAltitudeFt(at: ebkt) == m.densityAltitudeFt(elevationFt: 64))
        #expect(try #require(m.pressureAltitudeFt(at: ebkt)) > 64 + 250) // low QNH → higher pressure altitude
    }

    @Test func minusZeroAndCorrectionCode() throws {
        let m = try #require(Metar.parse("EBLG 150650Z CCA 05006KT 9999 FEW030 M00/M01 Q1031", referenceDate: testNow))
        #expect(m.isCorrected)
        #expect(m.temperatureC == 0 && m.dewPointC == -1)
        #expect(m.temperatureC?.sign == .minus) // M00 keeps its sign: just below 0 °C
    }

    @Test func trendWithNSWAndNSC() throws {
        let m = try #require(Metar.parse("EBCI 151020Z 22012KT 6000 -RA BKN015 09/07 Q1012 BECMG NSW NSC",
                                         referenceDate: testNow))
        let trend = try #require(m.trends.first)
        #expect(trend.conditions.isNoSignificantWeather)
        #expect(trend.conditions.skyClear == .noSignificantCloud)
        let after = m.conditions.applying(trend.conditions)
        #expect(after.weather.isEmpty && after.ceilingFt == nil)
        #expect(after.flightCategory == .mvfr) // 6000 m ≤ 8000 m
    }

    @Test func interGroupIsTemporary() throws {
        let taf = try #require(Taf.parse("TAF EBOS 151100Z 1512/1612 25015KT 9999 SCT025 INTER 1514/1518 3000 SHRA BKN010",
                                         referenceDate: testNow))
        #expect(taf.changeGroups.first?.indicator == .temporary)
        #expect(taf.worstFlightCategory(from: utc(2026, 12, 15, 14), to: utc(2026, 12, 15, 15)) == .ifr)
    }

    @Test func liegeWinterTaf() throws {
        let text = """
        TAF EBLG 150500Z 1506/1612 VRB03KT 0300 FG VV001
          BECMG 1509/1511 4000 BR BKN004
          BECMG 1511/1513 9999 NSW SCT025
          PROB40 TEMPO 1600/1608 0500 FG VV002
          BECMG 1610/1612 18010KT
        """
        let taf = try #require(Taf.parse(text, referenceDate: utc(2026, 12, 15, 5, 10)))
        #expect(taf.unparsedGroups.isEmpty)
        #expect(taf.forecast(at: utc(2026, 12, 15, 7))?.prevailingFlightCategory == .lifr)
        #expect(taf.forecast(at: utc(2026, 12, 15, 10))?.worstFlightCategory == .lifr) // BECMG in transition
        #expect(taf.forecast(at: utc(2026, 12, 15, 12))?.prevailingFlightCategory == .lifr) // 4000 BKN004 now prevailing
        let afternoon = try #require(taf.forecast(at: utc(2026, 12, 15, 14)))
        #expect(afternoon.prevailingFlightCategory == .vfr)
        #expect(afternoon.prevailing.weather.isEmpty)
        #expect(afternoon.prevailing.clouds.map(\.code) == ["SCT025"])
        #expect(afternoon.prevailing.wind?.isVariable == true)
        // Fog risk overnight.
        #expect(taf.worstFlightCategory(from: utc(2026, 12, 15, 18), to: utc(2026, 12, 16, 9)) == .lifr)
        #expect(taf.worstPrevailingFlightCategory(from: utc(2026, 12, 15, 18), to: utc(2026, 12, 16, 9)) == .vfr)
        // Planning a VFR flight to EBLG at 15 Dec 14:00 ± 1 h.
        let minima = WeatherPersonalMinima()
        #expect(minima.assess(taf: taf, from: utc(2026, 12, 15, 13), to: utc(2026, 12, 15, 15)).rating == .good)
        #expect(minima.assess(taf: taf, from: utc(2026, 12, 15, 8), to: utc(2026, 12, 15, 10)).rating == .belowMinima)
    }

    @Test func militaryTafWithColourCodes() throws {
        let taf = try #require(Taf.parse(
            "TAF EBFS 151000Z 1512/1621 23012KT 9999 SCT030 BLU TEMPO 1514/1518 5000 -SHRA BKN012 GRN",
            referenceDate: testNow))
        #expect(taf.base.natoColour?.state == .blue)
        let s = try #require(taf.forecast(at: utc(2026, 12, 15, 15)))
        #expect(s.variations.first?.conditions.natoColour?.state == .green)
        #expect(s.variations.first?.conditions.computedNATOColour == .green)
        #expect(taf.unparsedGroups.isEmpty)
    }

    @Test func reportTextTokenisation() {
        #expect(WeatherReportText.tokens("ebbr 151020z\n24015kt=  extra") == ["EBBR", "151020Z", "24015KT"])
        #expect(WeatherReportText.isStationIdentifier("EBBR"))
        #expect(WeatherReportText.isStationIdentifier("K1G4"))
        #expect(!WeatherReportText.isStationIdentifier("1EBB"))
        #expect(!WeatherReportText.isStationIdentifier("AUTO"))
        #expect(!WeatherReportText.isStationIdentifier("EBB"))
        #expect(!WeatherReportText.isStationIdentifier("ÉBBR"))
    }

    @Test func timeResolution() {
        #expect(WeatherTime.resolve(day: 15, hour: 24, minute: 0, near: testNow) == utc(2026, 12, 16, 0))
        #expect(WeatherTime.resolve(day: 15, hour: 24, minute: 30, near: testNow) == nil)
        #expect(WeatherTime.resolve(day: 0, hour: 10, minute: 0, near: testNow) == nil)
        #expect(WeatherTime.resolve(day: 32, hour: 10, minute: 0, near: testNow) == nil)
        #expect(WeatherTime.resolve(day: 15, hour: 10, minute: 60, near: testNow) == nil)
        #expect(WeatherTime.parseDayHourMinute("151020Z")?.minute == 20)
        #expect(WeatherTime.parseDayHourMinute("151020") != nil)
        #expect(WeatherTime.parseDayHourMinute("15102Z") == nil)
        #expect(WeatherTime.parseDayHourMinute("321020Z") == nil)
        #expect(WeatherTime.parsePeriod("1512/1618")?.toHour == 18)
        #expect(WeatherTime.parsePeriod("1512/16") == nil)
        #expect(WeatherTime.parsePeriod("1512-1618") == nil)
        #expect(WeatherTime.displayPeriod(nil, nil) == "time unknown")
        #expect(WeatherTime.displayPeriod(utc(2026, 12, 15, 12), nil) == "from 15 Dec 12:00 UTC")
    }

    @Test func assessmentIdsAreUnique() throws {
        let taf = try TafParserTests.brussels()
        let a = WeatherPersonalMinima().assess(taf: taf, from: utc(2026, 12, 15, 12), to: utc(2026, 12, 16, 18),
                                               runwayEnds: TestRunways.brussels)
        #expect(Set(a.reasons.map(\.id)).count == a.reasons.count)
        #expect(a.rating == .belowMinima)
        #expect(a.flightCategory == .lifr)
    }
}
