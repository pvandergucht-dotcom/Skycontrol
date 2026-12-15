import Foundation
import Testing
import SkyCore
@testable import SkyWeather

@Suite struct TafParserTests {
    static let brusselsText = """
    TAF EBBR 151100Z 1512/1618 24012KT 9999 SCT030 TX10/1514Z TN04/1606Z
      BECMG 1514/1516 25018G30KT
      TEMPO 1516/1522 4000 -SHRA BKN012
      PROB30 TEMPO 1600/1606 1500 BR BKN004
      FM161200 30010KT 9999 FEW025=
    """
    static let reference = utc(2026, 12, 15, 11, 30)

    static func brussels() throws -> Taf {
        try #require(Taf.parse(brusselsText, referenceDate: reference))
    }

    @Test func header() throws {
        let taf = try Self.brussels()
        #expect(taf.station == "EBBR")
        #expect(!taf.isAmended && !taf.isCorrected && !taf.isNil && !taf.isCancelled)
        #expect(taf.issueTime == utc(2026, 12, 15, 11, 0))
        #expect(taf.validFrom == utc(2026, 12, 15, 12, 0))
        #expect(taf.validUntil == utc(2026, 12, 16, 18, 0))
        #expect(taf.validityHours == 30)
        #expect(taf.unparsedGroups.isEmpty)
    }

    @Test func baseAndGroups() throws {
        let taf = try Self.brussels()
        #expect(taf.base.wind?.directionTrue == 240 && taf.base.wind?.speedKt == 12)
        #expect(taf.base.visibility?.metres == 10_000)
        #expect(taf.base.clouds.map(\.code) == ["SCT030"])
        #expect(taf.changeGroups.count == 4)
        let g = taf.changeGroups
        #expect(g[0].indicator == .becoming)
        #expect(g[0].start == utc(2026, 12, 15, 14) && g[0].end == utc(2026, 12, 15, 16))
        #expect(g[0].conditions.wind?.gustKt == 30)
        #expect(g[1].indicator == .temporary)
        #expect(g[1].conditions.visibility?.metres == 4000)
        #expect(g[1].conditions.weather.map(\.code) == ["-SHRA"])
        #expect(g[2].indicator == .probabilityTemporary && g[2].probabilityPercent == 30)
        #expect(g[2].start == utc(2026, 12, 16, 0) && g[2].end == utc(2026, 12, 16, 6))
        #expect(g[2].code == "PROB30 TEMPO 1600/1606 1500 BR BKN004")
        #expect(g[3].indicator == .from && g[3].start == utc(2026, 12, 16, 12) && g[3].end == nil)
        #expect(g.map(\.id) == [0, 1, 2, 3])
    }

    @Test func temperatureForecasts() throws {
        let taf = try Self.brussels()
        #expect(taf.temperatureForecasts.count == 2)
        let tx = try #require(taf.temperatureForecasts.first)
        #expect(tx.kind == .maximum && tx.temperatureC == 10 && tx.time == utc(2026, 12, 15, 14))
        let tn = try #require(taf.temperatureForecasts.last)
        #expect(tn.kind == .minimum && tn.temperatureC == 4 && tn.time == utc(2026, 12, 16, 6))
        let neg = try #require(Taf.parse("TAF EBLG 151100Z 1512/1618 05008KT 9999 FEW040 TXM01/1514Z TNM07/1606Z",
                                         referenceDate: Self.reference))
        #expect(neg.temperatureForecasts.map(\.temperatureC) == [-1, -7])
    }

    @Test func amendedCorrectedNilCancelled() throws {
        let amd = try #require(Taf.parse("TAF AMD EBOS 151300Z 1513/1612 27020G32KT 6000 -RA BKN012", referenceDate: Self.reference))
        #expect(amd.isAmended && amd.station == "EBOS")
        let cor = try #require(Taf.parse("TAF COR EBCI 151100Z 1512/1612 22010KT CAVOK", referenceDate: Self.reference))
        #expect(cor.isCorrected && cor.base.isCAVOK)
        let nilTaf = try #require(Taf.parse("TAF EBAW 151100Z NIL=", referenceDate: Self.reference))
        #expect(nilTaf.isNil)
        #expect(nilTaf.forecast(at: Self.reference) == nil)
        #expect(!nilTaf.isValid(at: Self.reference))
        let cnl = try #require(Taf.parse("TAF AMD EBKT 151300Z 1512/1612 CNL=", referenceDate: Self.reference))
        #expect(cnl.isCancelled && cnl.isAmended)
        #expect(cnl.forecast(at: utc(2026, 12, 15, 14)) == nil)
        #expect(cnl.decodedLines.contains { $0.kind == .status && $0.value.contains("cancelled") })
        let noPrefix = try #require(Taf.parse("ELLX 151100Z 1512/1618 VRB03KT CAVOK", referenceDate: Self.reference))
        #expect(noPrefix.station == "ELLX" && noPrefix.validFrom == utc(2026, 12, 15, 12))
    }

    @Test func hour24AndMonthRollover() throws {
        let t24 = try #require(Taf.parse("TAF EBBR 151700Z 1518/1524 24010KT 9999 FEW030", referenceDate: Self.reference))
        #expect(t24.validUntil == utc(2026, 12, 16, 0))
        let roll = try #require(Taf.parse(
            "TAF EBLG 302300Z 3100/0106 24010KT 9999 SCT025 BECMG 3122/3124 BKN012 FM010300 30008KT CAVOK",
            referenceDate: utc(2026, 12, 30, 23, 10)))
        #expect(roll.validFrom == utc(2026, 12, 31, 0))
        #expect(roll.validUntil == utc(2027, 1, 1, 6))
        #expect(roll.changeGroups[0].end == utc(2027, 1, 1, 0))
        #expect(roll.changeGroups[1].start == utc(2027, 1, 1, 3))
        #expect(roll.forecast(at: utc(2027, 1, 1, 2))?.prevailing.ceilingFt == 1200)
        #expect(roll.forecast(at: utc(2027, 1, 1, 4))?.prevailing.isCAVOK == true)
    }

    @Test func oldFormatValidity() throws {
        let taf = try #require(Taf.parse("TAF EBOS 150900Z 151018 25010KT 9999 SCT020 TEMPO 1215 4000 RA FM1600 28015KT 9999 BKN025",
                                         referenceDate: utc(2026, 12, 15, 9, 10)))
        #expect(taf.validFrom == utc(2026, 12, 15, 10))
        #expect(taf.validUntil == utc(2026, 12, 15, 18))
        #expect(taf.changeGroups[0].start == utc(2026, 12, 15, 12))
        #expect(taf.changeGroups[0].end == utc(2026, 12, 15, 15))
        #expect(taf.changeGroups[1].start == utc(2026, 12, 15, 16))
    }

    @Test func malformedInput() {
        for text in ["", "TAF", "TAF EBBR", "TAF 1512/1618", "BECMG TEMPO", "TAF EBBR 151100Z 1512/", "TAF EBBR XXXX YYYY",
                     "TAF EBBR 151100Z 1512/1618 BECMG", "TAF EBBR 151100Z 1512/1618 PROB30", "TAF EBBR 151100Z 1512/1618 FM",
                     "TAF EBBR 151100Z 3299/9999 24010KT", String(repeating: "TEMPO ", count: 500)] {
            _ = Taf.parse(text, referenceDate: Self.reference)
        }
        #expect(Taf.parse("", referenceDate: Self.reference) == nil)
        #expect(Taf.parse("TAF", referenceDate: Self.reference) == nil)
        #expect(Taf.parse("TAF EBBR", referenceDate: Self.reference) == nil)
        #expect(Taf.parse("TAF EBBR XXXX YYYY", referenceDate: Self.reference) == nil)
        let dangling = Taf.parse("TAF EBBR 151100Z 1512/1618 24010KT 9999 FEW030 BECMG", referenceDate: Self.reference)
        #expect(dangling?.changeGroups.count == 1)
        #expect(dangling?.changeGroups.first?.start == nil)
        // A group without a time never applies.
        #expect(dangling?.forecast(at: utc(2026, 12, 15, 13))?.prevailing.wind?.speedKt == 10)
        let badValidity = Taf.parse("TAF EBBR 151100Z 3299/9999 24010KT", referenceDate: Self.reference)
        #expect(badValidity?.validFrom == nil)
        #expect(badValidity?.unparsedGroups == ["3299/9999"])
    }

    @Test func parseAllWithContinuationLines() {
        let text = """
        TAF EBBR 151100Z 1512/1618 24012KT 9999 SCT030
              BECMG 1514/1516 25018G30KT
        TAF EBAW 151100Z 1512/1612 23010KT CAVOK=
        EBLG 151100Z 1512/1618 05008KT 9999 BKN040
          TEMPO 1600/1606 3000 BR
        """
        let all = Taf.parseAll(text, referenceDate: Self.reference)
        #expect(all.map(\.station) == ["EBBR", "EBAW", "EBLG"])
        #expect(all[0].changeGroups.count == 1)
        #expect(all[2].changeGroups.first?.indicator == .temporary)
    }

    @Test func codableRoundTrip() throws {
        let taf = try Self.brussels()
        let back = try JSONDecoder().decode(Taf.self, from: JSONEncoder().encode(taf))
        #expect(back == taf)
    }
}

@Suite struct TafForecastTests {
    @Test func conditionsAtTimes() throws {
        let taf = try TafParserTests.brussels()
        // Before validity.
        #expect(taf.forecast(at: utc(2026, 12, 15, 11, 59)) == nil)
        // Base only.
        let early = try #require(taf.forecast(at: utc(2026, 12, 15, 13)))
        #expect(early.prevailing.wind?.speedKt == 12)
        #expect(early.variations.isEmpty)
        #expect(early.worstFlightCategory == .vfr)
        // BECMG in progress: listed as variation, prevailing unchanged.
        let becoming = try #require(taf.forecast(at: utc(2026, 12, 15, 15)))
        #expect(becoming.prevailing.wind?.speedKt == 12)
        #expect(becoming.variations.count == 1)
        #expect(becoming.variations.first?.isBecomingTransition == true)
        #expect(becoming.variations.first?.conditions.wind?.speedKt == 18)
        #expect(becoming.strongestWindKt == 30)
        // After BECMG, with TEMPO.
        let tempo = try #require(taf.forecast(at: utc(2026, 12, 15, 17)))
        #expect(tempo.prevailing.wind?.speedKt == 18)
        #expect(tempo.prevailing.wind?.gustKt == 30)
        #expect(tempo.prevailingFlightCategory == .vfr)
        #expect(tempo.variations.map(\.indicator) == [.temporary])
        let tv = try #require(tempo.variations.first)
        #expect(tv.conditions.visibility?.metres == 4000)
        #expect(tv.conditions.wind?.speedKt == 18) // wind carried over from prevailing
        #expect(tv.conditions.ceilingFt == 1200)
        #expect(tv.flightCategory == .ifr)
        #expect(tempo.worstFlightCategory == .ifr)
        #expect(tempo.lowestVisibilityMetres == 4000)
        #expect(tempo.lowestCeilingFt == 1200)
        // PROB30 TEMPO at night.
        let night = try #require(taf.forecast(at: utc(2026, 12, 16, 3)))
        #expect(night.variations.first?.isProbabilistic == true)
        #expect(night.variations.first?.probabilityPercent == 30)
        #expect(night.worstFlightCategory == .lifr)
        #expect(night.prevailingFlightCategory == .vfr)
        // After FM: complete replacement.
        let later = try #require(taf.forecast(at: utc(2026, 12, 16, 13)))
        #expect(later.prevailing.wind?.directionTrue == 300)
        #expect(later.prevailing.wind?.gustKt == nil)
        #expect(later.prevailing.clouds.map(\.code) == ["FEW025"])
        #expect(later.variations.isEmpty)
        // End of validity is exclusive.
        #expect(taf.forecast(at: utc(2026, 12, 16, 18)) == nil)
        #expect(taf.forecast(at: utc(2026, 12, 16, 17, 59)) != nil)
    }

    @Test func worstCategoryInWindow() throws {
        let taf = try TafParserTests.brussels()
        #expect(taf.worstFlightCategory(from: utc(2026, 12, 15, 12), to: utc(2026, 12, 15, 15)) == .vfr)
        #expect(taf.worstFlightCategory(from: utc(2026, 12, 15, 12), to: utc(2026, 12, 16, 18)) == .lifr)
        #expect(taf.worstFlightCategory(from: utc(2026, 12, 15, 15), to: utc(2026, 12, 15, 18)) == .ifr)
        #expect(taf.worstFlightCategory(from: utc(2026, 12, 16, 7), to: utc(2026, 12, 16, 18)) == .vfr)
        #expect(taf.worstPrevailingFlightCategory(from: utc(2026, 12, 15, 12), to: utc(2026, 12, 16, 18)) == .vfr)
        // Instant window.
        #expect(taf.worstFlightCategory(from: utc(2026, 12, 15, 17), to: utc(2026, 12, 15, 17)) == .ifr)
        // Entirely outside validity.
        #expect(taf.worstFlightCategory(from: utc(2026, 12, 17), to: utc(2026, 12, 18)) == nil)
    }

    @Test func timelineSegments() throws {
        let taf = try TafParserTests.brussels()
        let segments = taf.timeline
        #expect(segments.count == 7)
        #expect(segments.first?.start == utc(2026, 12, 15, 12))
        #expect(segments.last?.end == utc(2026, 12, 16, 18))
        #expect(segments.map(\.worstFlightCategory) == [.vfr, .vfr, .ifr, .vfr, .lifr, .vfr, .vfr])
        for (a, b) in zip(segments, segments.dropFirst()) { #expect(a.end == b.start) }
        // Clipped window.
        let clipped = taf.timeline(from: utc(2026, 12, 15, 10), to: utc(2026, 12, 15, 15))
        #expect(clipped.first?.start == utc(2026, 12, 15, 12))
        #expect(clipped.last?.end == utc(2026, 12, 15, 15))
        #expect(taf.timeline(from: utc(2026, 12, 15, 15), to: utc(2026, 12, 15, 14)).isEmpty)
    }

    @Test func probabilityWithoutTempoAndNSW() throws {
        let taf = try #require(Taf.parse(
            "TAF EBCI 151100Z 1512/1612 22010KT 8000 -RA BKN020 BECMG 1514/1516 NSW SCT030 PROB40 1600/1604 0800 FG",
            referenceDate: TafParserTests.reference))
        let after = try #require(taf.forecast(at: utc(2026, 12, 15, 18)))
        #expect(after.prevailing.weather.isEmpty)
        #expect(after.prevailing.isNoSignificantWeather)
        #expect(after.prevailing.clouds.map(\.code) == ["SCT030"])
        #expect(after.prevailing.visibility?.metres == 8000) // unchanged
        let fog = try #require(taf.forecast(at: utc(2026, 12, 16, 2)))
        #expect(fog.variations.first?.indicator == .probability)
        #expect(fog.variations.first?.probabilityPercent == 40)
        #expect(fog.variations.first?.conditions.prevailingVisibilityMetres == 800)
        #expect(fog.worstFlightCategory == .lifr)
    }

    @Test func fromGroupCarriesOverMissingMandatoryElements() throws {
        // FM group without cloud: earlier cloud is kept (conservative) rather than assuming clear skies.
        let taf = try #require(Taf.parse("TAF EBAW 151100Z 1512/1612 24010KT 6000 BKN008 FM151800 27012KT 9999",
                                         referenceDate: TafParserTests.reference))
        let s = try #require(taf.forecast(at: utc(2026, 12, 15, 19)))
        #expect(s.prevailing.visibility?.metres == 10_000)
        #expect(s.prevailing.ceilingFt == 800)
    }

    @Test func snapshotPlainLanguage() throws {
        let taf = try TafParserTests.brussels()
        let snap = try #require(taf.forecast(at: utc(2026, 12, 15, 17)))
        #expect(snap.plainLanguage.count == 2)
        #expect(snap.plainLanguage[0].hasPrefix("Prevailing: wind 250° at 18 kt gusting 30 kt"))
        #expect(snap.plainLanguage[1] == "Temporarily 15 Dec 16:00 – 22:00 UTC: visibility 4000 m, light rain showers, broken at 1200 ft")
    }
}

@Suite struct TafDecodeTests {
    @Test func decodeLines() throws {
        let taf = try TafParserTests.brussels()
        let lines = taf.decodedLines
        func values(_ kind: WeatherDecodedLine.Kind) -> [String] { lines.filter { $0.kind == kind }.map(\.value) }
        #expect(values(.station) == ["EBBR"])
        #expect(values(.time) == ["15 Dec 11:00 UTC"])
        #expect(values(.validity) == ["15 Dec 12:00 – 16 Dec 18:00 UTC (30 h)"])
        #expect(values(.wind) == ["240° true at 12 kt"])
        #expect(values(.changeGroup).count == 4)
        #expect(values(.changeGroup)[0] == "15 Dec 14:00 – 16:00 UTC: wind 250° at 18 kt gusting 30 kt")
        #expect(lines.filter { $0.kind == .changeGroup }.map(\.label)
            == ["Becoming", "Temporarily", "30 % probability, temporarily", "From"])
        #expect(values(.changeGroup)[3] == "16 Dec 12:00 UTC: wind 300° at 10 kt, visibility 10 km or more, few at 2500 ft")
        #expect(values(.temperatureForecast) == ["Maximum 10 °C at 15 Dec 14:00 UTC", "Minimum 4 °C at 16 Dec 06:00 UTC"])
        #expect(values(.flightCategory) == ["VFR — VFR (initial conditions)"])
        #expect(Set(lines.map(\.id)).count == lines.count)
    }

    @Test func groupTitles() throws {
        let taf = try TafParserTests.brussels()
        #expect(taf.changeGroups[2].title == "30 % probability, temporarily 16 Dec 00:00 – 06:00 UTC")
        #expect(taf.changeGroups[3].title == "From 16 Dec 12:00 UTC")
        #expect(taf.changeGroups[1].covers(utc(2026, 12, 15, 16)))
        #expect(!taf.changeGroups[1].covers(utc(2026, 12, 15, 22)))
    }
}
