import Foundation
import Testing
import SkyCore
@testable import SkyWeather

@Suite struct PersonalMinimaTests {
    let minima = WeatherPersonalMinima()

    private func metar(_ text: String) throws -> Metar {
        try #require(Metar.parse(text, referenceDate: testNow))
    }

    @Test func defaults() {
        let m = WeatherPersonalMinima.standard
        #expect(m.minimumCeilingFt == 1500)
        #expect(m.minimumVisibilityMetres == 5000)
        #expect(m.maximumCrosswindKt == 15)
        #expect(m.maximumWindKt == 25)
        #expect(m.temporaryPolicy == .asPrevailing && m.probabilityPolicy == .asMarginal)
    }

    @Test func goodDay() throws {
        let a = minima.assess(metar: try metar("ELLX 151020Z VRB02KT CAVOK 12/03 Q1022 NOSIG"))
        #expect(a.rating == .good)
        #expect(a.reasons.isEmpty)
        #expect(a.flightCategory == .vfr)
        #expect(a.summary == "Good")
    }

    @Test func brusselsBodyGoodButTempoBelow() throws {
        let m = try metar("EBBR 151020Z 24015G25KT 210V270 9999 -RA FEW012 BKN025 08/06 Q1008 TEMPO 4000 RA BKN012")
        // Without runway data the observation itself is comfortably within minima.
        #expect(minima.assess(metar: m, includeTrends: false).rating == .good)
        // With runways: 24015G25KT 210V270 on 25R (245°) can give ≈ 25 sin 35° ≈ 14 kt of crosswind.
        let bodyOnly = minima.assess(metar: m, runwayEnds: TestRunways.brussels, includeTrends: false)
        #expect(bodyOnly.rating == .marginal)
        #expect(bodyOnly.reasons.map(\.message) == ["crosswind on RWY 25R 14 kt close to maximum 15 kt"])
        let withTrend = minima.assess(metar: m, runwayEnds: TestRunways.brussels)
        #expect(withTrend.rating == .belowMinima)
        #expect(withTrend.flightCategory == .ifr)
        #expect(withTrend.reasons.contains { $0.factor == .visibility && $0.message.hasPrefix("Trend TEMPO: visibility 4000 m") })
        #expect(withTrend.reasons.contains { $0.factor == .ceiling && $0.rating == .belowMinima })
        var lenient = minima
        lenient.temporaryPolicy = .asMarginal
        #expect(lenient.assess(metar: m, runwayEnds: TestRunways.brussels).rating == .marginal)
        lenient.temporaryPolicy = .ignore
        #expect(lenient.assess(metar: m).rating == .good)
    }

    @Test func ostendBelowForManyReasons() throws {
        let a = minima.assess(metar: try metar("EBOS 151020Z 27022G35KT 3000 +SHRA BKN008CB 09/08 Q1002 RERA"))
        #expect(a.rating == .belowMinima)
        let factors = Set(a.reasons.map(\.factor))
        #expect(factors.isSuperset(of: [.ceiling, .visibility, .gust, .convectiveCloud, .heavyPrecipitation]))
        #expect(a.reasons.first?.rating == .belowMinima)
        #expect(a.reasons.contains { $0.factor == .wind && $0.rating == .marginal }) // 22 kt within 3 kt of 25
        #expect(a.reasons.contains { $0.message == "ceiling 800 ft below minimum 1500 ft" })
        #expect(a.reasons.contains { $0.message == "visibility 3000 m below minimum 5 km" })
        #expect(a.summary.hasPrefix("Below minima: "))
    }

    @Test func marginalCeilingAndVisibility() throws {
        let a = minima.assess(metar: try metar("EBKT 151020Z 20008KT 7000 BKN018 08/06 Q1012"))
        #expect(a.rating == .marginal)
        #expect(a.reasons.map(\.factor).sorted { $0.rawValue < $1.rawValue } == [.ceiling, .visibility])
        #expect(a.reasons.contains { $0.message == "ceiling 1800 ft close to minimum 1500 ft" })
    }

    @Test func crosswindOnBestRunway() throws {
        // EBAW 11/29, variation 2°E → 112°/292° true. Wind 200/20 is almost pure crosswind.
        let a = minima.assess(metar: try metar("EBAW 151020Z 20020KT 9999 FEW030 10/05 Q1015"),
                              runwayEnds: TestRunways.antwerp, magneticVariation: 2)
        #expect(a.rating == .belowMinima)
        let x = try #require(a.reasons.first { $0.factor == .crosswind })
        #expect(x.message == "crosswind on RWY 11 20 kt above maximum 15 kt")
        // Same wind with the aircraft's lower demonstrated crosswind.
        var aircraft = AircraftProfile(registration: "OO-ABC", icaoType: "C172", model: "Cessna 172")
        aircraft.performance.maxCrosswindKt = 12
        let limited = minima.limitedBy(aircraft: aircraft)
        #expect(limited.maximumCrosswindKt == 12)
        // Gust crosswind is used: 26010G22KT on 29 (292°): gust crosswind ≈ 22 sin 32° ≈ 11.7 kt.
        let gusty = limited.assess(metar: try metar("EBAW 151020Z 26010G22KT 9999 FEW030 10/05 Q1015"),
                                   runwayEnds: TestRunways.antwerp, magneticVariation: 2)
        #expect(gusty.reasons.contains { $0.factor == .crosswind && $0.rating == .marginal })
    }

    @Test func variableWindUsesWorstCase() throws {
        let a = minima.assess(metar: try metar("EBGB 151020Z VRB16KT 9999 FEW030 10/05 Q1015"),
                              runwayEnds: TestRunways.grimbergen)
        #expect(a.reasons.contains { $0.factor == .crosswind && $0.rating == .belowMinima })
        #expect(!a.reasons.contains { $0.factor == .tailwind })
    }

    @Test func tailwindCheck() throws {
        // Only runway 01 available (e.g. a one-way strip), wind from the south.
        let a = minima.assess(metar: try metar("EBZH 151020Z 19008KT 9999 FEW030 10/05 Q1015"),
                              runwayEnds: [RunwayEnd(ident: "01", trueHeading: 12)])
        let t = try #require(a.reasons.first { $0.factor == .tailwind })
        #expect(t.rating == .belowMinima)
    }

    @Test func significantWeather() throws {
        #expect(minima.assess(metar: try metar("EBCI 151020Z 22010KT 9999 TSRA SCT040CB 15/12 Q1010")).rating == .belowMinima)
        let vcts = minima.assess(metar: try metar("EBCI 151020Z 22010KT 9999 VCTS SCT040 15/12 Q1010"))
        #expect(vcts.rating == .marginal)
        #expect(vcts.reasons.first { $0.factor == .thunderstorm }?.message == "thunderstorm in the vicinity")
        let fz = minima.assess(metar: try metar("EBLG 150720Z 05005KT 9999 -FZRA OVC060 M01/M03 Q1020"))
        #expect(fz.reasons.contains { $0.factor == .freezingPrecipitation && $0.rating == .belowMinima })
        let tcu = minima.assess(metar: try metar("EBSP 151320Z 24010KT 9999 SCT045TCU 15/08 Q1015"))
        #expect(tcu.rating == .marginal)
        let black = minima.assess(metar: try metar("EBFS 151020Z 24010KT 9999 FEW030 10/05 Q1015 BLACKBLU"))
        #expect(black.reasons.contains { $0.factor == .aerodromeStatus })
    }

    @Test func missingDataAndNil() throws {
        let nilReport = minima.assess(metar: try metar("EBKT 151020Z NIL"))
        #expect(nilReport.rating == .belowMinima && nilReport.reasons.first?.factor == .missingData)
        let noVis = minima.assess(metar: try metar("EBAW 151020Z AUTO 24010KT //// NCD 07/03 Q1011"))
        #expect(noVis.rating == .marginal)
        #expect(noVis.reasons.first?.message == "visibility not reported")
    }

    @Test func tafAtTimeAndWindow() throws {
        let taf = try TafParserTests.brussels()
        // 17:00: prevailing gust 30 (marginal, limit 30) + TEMPO 4000 BKN012 (below).
        let at17 = minima.assess(taf: taf, at: utc(2026, 12, 15, 17))
        #expect(at17.rating == .belowMinima)
        #expect(at17.flightCategory == .ifr)
        #expect(at17.reasons.contains { $0.factor == .gust && $0.rating == .marginal })
        #expect(at17.reasons.contains { $0.message.hasPrefix("Temporarily 15 Dec 16:00 – 22:00 UTC: visibility 4000 m") })

        var asMarginal = minima
        asMarginal.temporaryPolicy = .asMarginal
        #expect(asMarginal.assess(taf: taf, at: utc(2026, 12, 15, 17)).rating == .marginal)
        var ignoring = minima
        ignoring.temporaryPolicy = .ignore
        let ignored = ignoring.assess(taf: taf, at: utc(2026, 12, 15, 17))
        #expect(ignored.rating == .marginal)
        #expect(ignored.flightCategory == .vfr)

        // Night: only PROB30 TEMPO fog → capped at marginal by default.
        let night = minima.assess(taf: taf, from: utc(2026, 12, 16, 0), to: utc(2026, 12, 16, 6))
        #expect(night.rating == .marginal)
        #expect(night.flightCategory == .lifr)
        var strict = minima
        strict.probabilityPolicy = .asPrevailing
        #expect(strict.assess(taf: taf, from: utc(2026, 12, 16, 0), to: utc(2026, 12, 16, 6)).rating == .belowMinima)

        // After FM: fine.
        let late = minima.assess(taf: taf, from: utc(2026, 12, 16, 12), to: utc(2026, 12, 16, 17))
        #expect(late.rating == .good)

        // Window partly outside validity.
        let partly = minima.assess(taf: taf, from: utc(2026, 12, 16, 16), to: utc(2026, 12, 16, 20))
        #expect(partly.rating == .belowMinima)
        #expect(partly.reasons.contains { $0.factor == .forecastUnavailable })
        // Instant outside validity.
        #expect(minima.assess(taf: taf, at: utc(2026, 12, 18)).reasons.first?.factor == .forecastUnavailable)
    }

    @Test func reasonsAreDeduplicatedAcrossSegments() throws {
        let taf = try TafParserTests.brussels()
        let whole = minima.assess(taf: taf, from: utc(2026, 12, 15, 16), to: utc(2026, 12, 16, 12))
        let messages = whole.reasons.map(\.message)
        #expect(Set(messages).count == messages.count)
    }
}
