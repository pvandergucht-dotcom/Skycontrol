import Foundation
import Testing
import SkyCore
@testable import SkyWeather

@Suite struct MetarWindTests {
    @Test func gustingKnots() throws {
        let w = try #require(MetarWind(code: "24015G25KT"))
        #expect(w.directionTrue == 240)
        #expect(w.speedKt == 15)
        #expect(w.gustKt == 25)
        #expect(!w.isVariable && !w.isCalm)
        #expect(w.maximumSpeedKt == 25)
        #expect(w.reportedUnit == .knots)
        #expect(w.description == "240/15G25")
        #expect(w.wind == Wind(directionTrue: 240, speedKt: 15, gustKt: 25))
        #expect(w.plainLanguage == "240° true at 15 kt, gusting 25 kt")
    }

    @Test func calmAndVariable() throws {
        let calm = try #require(MetarWind(code: "00000KT"))
        #expect(calm.isCalm)
        #expect(calm.wind == .calm)
        #expect(calm.plainLanguage == "Calm")
        #expect(calm.description == "CALM")

        let vrb = try #require(MetarWind(code: "VRB02KT"))
        #expect(vrb.isVariable)
        #expect(vrb.directionTrue == nil)
        #expect(vrb.speedKt == 2)
        #expect(vrb.wind == nil)
        #expect(vrb.plainLanguage == "Variable at 2 kt")
        #expect(vrb.description == "VRB/02")
    }

    @Test func metresPerSecondAndKmh() throws {
        let mps = try #require(MetarWind(code: "27008MPS"))
        #expect(approx(mps.speedKt, 15.55, 0.01))
        #expect(mps.reportedUnit == .metresPerSecond)
        #expect(mps.plainLanguage.contains("reported in m/s"))
        let kmh = try #require(MetarWind(code: "09036G54KMH"))
        #expect(approx(kmh.speedKt, 19.44, 0.01))
        #expect(approx(kmh.gustKt, 29.16, 0.01))
    }

    @Test func aboveReportedAndThreeDigitSpeed() throws {
        let p = try #require(MetarWind(code: "270P99KT"))
        #expect(p.speedIsAboveReported)
        #expect(p.speedKt == 99)
        #expect(p.plainLanguage.contains("more than 99 kt"))
        let fast = try #require(MetarWind(code: "250105G120KT"))
        #expect(fast.speedKt == 105 && fast.gustKt == 120)
    }

    @Test func northWindIs360() throws {
        let w = try #require(MetarWind(code: "36010KT"))
        #expect(w.directionTrue == 360)
        #expect(w.wind?.directionTrue == 0)
        #expect(w.description == "360/10")
    }

    @Test func rejectsMalformed() {
        for bad in ["", "KT", "2401KT", "37010KT", "24015GKT", "ABC15KT", "24015G25", "24015G25XT", "240/15KT", "/////KT"] {
            #expect(MetarWind(code: bad) == nil, "\(bad) should not parse")
        }
    }

    @Test func variableSector() {
        let s = MetarWind.parseVariableSector("210V270")
        #expect(s?.from == 210 && s?.to == 270)
        #expect(MetarWind.parseVariableSector("350V030")?.to == 30)
        #expect(MetarWind.parseVariableSector("210X270") == nil)
        #expect(MetarWind.parseVariableSector("210V27") == nil)
        #expect(MetarWind.parseVariableSector("400V010") == nil)
    }
}

@Suite struct MetarVisibilityTests {
    @Test func metric() throws {
        let v = try #require(MetarVisibility(code: "9999"))
        #expect(v.metres == 10_000 && v.isAtLeast)
        #expect(v.plainLanguage == "10 km or more")
        let fog = try #require(MetarVisibility(code: "0400"))
        #expect(fog.metres == 400 && !fog.isAtLeast)
        #expect(fog.plainLanguage == "400 m")
        let eight = try #require(MetarVisibility(code: "8000"))
        #expect(eight.plainLanguage == "8 km")
        let zero = try #require(MetarVisibility(code: "0000"))
        #expect(zero.isLessThan)
        #expect(zero.plainLanguage == "less than 50 m")
        let ndv = try #require(MetarVisibility(code: "9999NDV"))
        #expect(ndv.noDirectionalVariation)
        let missing = try #require(MetarVisibility(code: "////"))
        #expect(missing.metres == nil)
        #expect(missing.plainLanguage == "Not observed")
    }

    @Test func statuteMiles() throws {
        let ten = try #require(MetarVisibility(code: "10SM"))
        #expect(approx(ten.metres, 16_093.44, 0.01))
        #expect(ten.reportedUnit == .statuteMiles)
        let oneHalf = try #require(MetarVisibility(code: "1 1/2SM"))
        #expect(approx(oneHalf.metres, 2414.0, 0.1))
        #expect(oneHalf.statuteMiles == 1.5)
        let quarter = try #require(MetarVisibility(code: "M1/4SM"))
        #expect(quarter.isLessThan)
        #expect(approx(quarter.metres, 402.3, 0.1))
        let p6 = try #require(MetarVisibility(code: "P6SM"))
        #expect(p6.isAtLeast)
        #expect(MetarVisibility(code: "1/0SM") == nil)
        #expect(MetarVisibility(code: "1/2 1SM") == nil)
        #expect(MetarVisibility(code: "ASM") == nil)
    }

    @Test func kilometresAndRejects() {
        #expect(MetarVisibility(code: "10KM")?.metres == 10_000)
        #expect(MetarVisibility(code: "999") == nil)
        #expect(MetarVisibility(code: "99999") == nil)
        #expect(MetarVisibility(code: "ABCD") == nil)
        #expect(MetarVisibility(code: "") == nil)
    }

    @Test func directional() throws {
        let d = try #require(MetarDirectionalVisibility(code: "1500SW"))
        #expect(d.metres == 1500 && d.direction == .southWest)
        #expect(d.plainLanguage == "1500 m to the south-west")
        #expect(MetarCompassPoint.southWest.degreesTrue == 225)
        #expect(MetarDirectionalVisibility(code: "1500X") == nil)
        #expect(MetarDirectionalVisibility(code: "15SW") == nil)
    }
}

@Suite struct MetarRunwayVisualRangeTests {
    @Test func icaoForms() throws {
        let a = try #require(MetarRunwayVisualRange(code: "R25L/0600U"))
        #expect(a.runway == "25L" && a.metres == 600 && a.tendency == .upward)
        #expect(a.plainLanguage == "RWY 25L: 600 m, increasing")
        let b = try #require(MetarRunwayVisualRange(code: "R07/P2000"))
        #expect(b.qualifier == .above && b.metres == 2000 && b.tendency == nil)
        #expect(b.plainLanguage == "RWY 07: more than 2000 m")
        let c = try #require(MetarRunwayVisualRange(code: "R07/0400V0800D"))
        #expect(c.metres == 400 && c.variableMaximumMetres == 800 && c.tendency == .downward)
        #expect(c.plainLanguage == "RWY 07: varying from 400 m to 800 m, decreasing")
        let d = try #require(MetarRunwayVisualRange(code: "R04R/M0050N"))
        #expect(d.qualifier == .below && d.tendency == .noChange)
    }

    @Test func feetAndMissing() throws {
        let f = try #require(MetarRunwayVisualRange(code: "R04/2000V3000FT"))
        #expect(f.reportedInFeet)
        #expect(approx(f.metres, 609.6) && approx(f.variableMaximumMetres, 914.4))
        let missing = try #require(MetarRunwayVisualRange(code: "R25L/////"))
        #expect(missing.metres == nil)
        #expect(missing.plainLanguage == "RWY 25L: not available")
    }

    @Test func rejectsRunwayStateAndJunk() {
        #expect(MetarRunwayVisualRange(code: "R25L/290045") == nil)
        #expect(MetarRunwayVisualRange(code: "R/SNOCLO") == nil)
        #expect(MetarRunwayVisualRange(code: "RERA") == nil)
        #expect(MetarRunwayVisualRange(code: "R99/0600") == nil)
        #expect(MetarRunwayVisualRange(code: "R25X/0600") == nil)
    }
}

@Suite struct MetarPresentWeatherTests {
    @Test func intensityAndDescriptors() throws {
        let lightRain = try #require(MetarPresentWeather(code: "-RA"))
        #expect(lightRain.intensity == .light && lightRain.phenomena == [.rain])
        #expect(lightRain.plainLanguage == "light rain")
        let heavyTS = try #require(MetarPresentWeather(code: "+TSRA"))
        #expect(heavyTS.isThunderstorm && heavyTS.isHeavyPrecipitation)
        #expect(heavyTS.plainLanguage == "thunderstorm with heavy rain") // intensity qualifies the precipitation
        let showers = try #require(MetarPresentWeather(code: "+SHRA"))
        #expect(showers.plainLanguage == "heavy rain showers")
        #expect(try #require(MetarPresentWeather(code: "RA")).plainLanguage == "moderate rain")
        #expect(try #require(MetarPresentWeather(code: "FZFG")).plainLanguage == "freezing fog")
        #expect(try #require(MetarPresentWeather(code: "BCFG")).plainLanguage == "patches of fog")
        #expect(try #require(MetarPresentWeather(code: "MIFG")).plainLanguage == "shallow fog")
        #expect(try #require(MetarPresentWeather(code: "BLSN")).plainLanguage == "blowing snow")
        #expect(try #require(MetarPresentWeather(code: "-SHRASN")).plainLanguage == "light rain and snow showers")
        #expect(try #require(MetarPresentWeather(code: "BR")).plainLanguage == "mist")
        #expect(try #require(MetarPresentWeather(code: "TS")).plainLanguage == "thunderstorm")
    }

    @Test func vicinityAndSpecial() throws {
        let vcsh = try #require(MetarPresentWeather(code: "VCSH"))
        #expect(vcsh.inVicinity)
        #expect(vcsh.plainLanguage == "showers in the vicinity")
        let vcts = try #require(MetarPresentWeather(code: "VCTS"))
        #expect(vcts.isThunderstorm && vcts.inVicinity)
        let tornado = try #require(MetarPresentWeather(code: "+FC"))
        #expect(tornado.isTornado && tornado.isHazardous)
        #expect(tornado.plainLanguage == "tornado or waterspout")
        let fzra = try #require(MetarPresentWeather(code: "FZRA"))
        #expect(fzra.isFreezingPrecipitation && fzra.isHazardous)
        let notObs = try #require(MetarPresentWeather(code: "//"))
        #expect(notObs.isNotObservable)
        #expect(try #require(MetarPresentWeather(code: "TSGRRA")).phenomena == [.hail, .rain])
        #expect(try #require(MetarPresentWeather(code: "SQ")).isHazardous)
        #expect(try #require(MetarPresentWeather(code: "+DS")).plainLanguage == "heavy duststorm")
    }

    @Test func rejectsNonWeatherTokens() {
        for token in ["", "+", "VC", "AUTO", "NOSIG", "TEMPO", "BECMG", "SNOCLO", "RMK", "NIL", "BLU", "GRN", "RED",
                      "SH", "FZ", "MI", "XX", "RAX", "CAVOK", "NSC", "BKN020", "RERA", "EBBR"] {
            #expect(MetarPresentWeather(code: token) == nil, "\(token) should not parse as weather")
        }
    }

    @Test func reconstructedCode() throws {
        let w = try #require(MetarPresentWeather(code: "-TSRASN"))
        #expect(w.reconstructedCode == "-TSRASN")
        #expect(w.description == "-TSRASN")
    }
}

@Suite struct MetarCloudTests {
    @Test func layers() throws {
        let few = try #require(MetarCloudLayer(code: "FEW012"))
        #expect(few.cover == .few && few.heightFt == 1200 && few.type == nil)
        #expect(few.plainLanguage == "few at 1200 ft")
        let cb = try #require(MetarCloudLayer(code: "BKN008CB"))
        #expect(cb.cover == .broken && cb.heightFt == 800 && cb.type == .cumulonimbus)
        #expect(cb.isConvective)
        #expect(cb.plainLanguage == "broken at 800 ft (cumulonimbus)")
        let tcu = try #require(MetarCloudLayer(code: "SCT030TCU"))
        #expect(tcu.type == .toweringCumulus)
        let ovcMissing = try #require(MetarCloudLayer(code: "OVC///"))
        #expect(ovcMissing.heightFt == nil)
        let auto = try #require(MetarCloudLayer(code: "//////CB"))
        #expect(auto.cover == .notObserved && auto.heightFt == nil && auto.type == .cumulonimbus)
        let autoType = try #require(MetarCloudLayer(code: "BKN025///"))
        #expect(autoType.type == .notObserved)
        #expect(MetarCloudLayer.Cover.broken.formsCeiling && !MetarCloudLayer.Cover.scattered.formsCeiling)
        #expect(MetarCloudLayer.Cover.broken.oktas == 5...7)
    }

    @Test func verticalVisibility() throws {
        let vv = try #require(MetarCloudLayer(code: "VV002"))
        #expect(vv.cover == .verticalVisibility && vv.heightFt == 200)
        #expect(vv.plainLanguage == "sky obscured, vertical visibility 200 ft")
        let unknown = try #require(MetarCloudLayer(code: "VV///"))
        #expect(unknown.heightFt == nil)
    }

    @Test func rejects() {
        for bad in ["FEW", "FEW01", "BKNABC", "OVC020XX", "VV1", "VV0020", "ABC020", "CAVOK", "FEW020CBX"] {
            #expect(MetarCloudLayer(code: bad) == nil, "\(bad) should not parse")
        }
    }

    @Test func skyClearCodes() {
        #expect(MetarSkyClearCode(rawValue: "NSC") == .noSignificantCloud)
        #expect(MetarSkyClearCode(rawValue: "NCD")?.plainLanguage == "No cloud detected (automatic station)")
        #expect(MetarSkyClearCode(rawValue: "CLR") == .clear)
    }
}

@Suite struct WeatherCategoryTests {
    @Test func flightCategoryThresholds() {
        #expect(WeatherFlightCategory.from(ceilingFt: nil, visibilityMetres: 10_000) == .vfr)
        #expect(WeatherFlightCategory.from(ceilingFt: 3100, visibilityMetres: 9000) == .vfr)
        #expect(WeatherFlightCategory.from(ceilingFt: 3000, visibilityMetres: 10_000) == .mvfr)
        #expect(WeatherFlightCategory.from(ceilingFt: nil, visibilityMetres: 8000) == .mvfr)
        #expect(WeatherFlightCategory.from(ceilingFt: 1000, visibilityMetres: 4800) == .mvfr)
        #expect(WeatherFlightCategory.from(ceilingFt: 999, visibilityMetres: 10_000) == .ifr)
        #expect(WeatherFlightCategory.from(ceilingFt: nil, visibilityMetres: 4700) == .ifr)
        #expect(WeatherFlightCategory.from(ceilingFt: 500, visibilityMetres: 1600) == .ifr)
        #expect(WeatherFlightCategory.from(ceilingFt: 400, visibilityMetres: 9999) == .lifr)
        #expect(WeatherFlightCategory.from(ceilingFt: nil, visibilityMetres: 1500) == .lifr)
        #expect(WeatherFlightCategory.from(ceilingFt: 0, visibilityMetres: 0) == .lifr)
    }

    @Test func flightCategoryOrdering() {
        #expect(WeatherFlightCategory.vfr < .mvfr && WeatherFlightCategory.ifr < .lifr)
        #expect([WeatherFlightCategory.mvfr, .lifr, .vfr].max() == .lifr)
        #expect(WeatherFlightCategory.lifr.conventionalColourName == "magenta")
    }

    @Test func natoComputed() {
        #expect(NATOColourState.computed(cloudBaseFt: nil, visibilityMetres: 10_000) == .blue)
        #expect(NATOColourState.computed(cloudBaseFt: 2500, visibilityMetres: 8000) == .blue)
        #expect(NATOColourState.computed(cloudBaseFt: 2400, visibilityMetres: 9999) == .white)
        #expect(NATOColourState.computed(cloudBaseFt: 3000, visibilityMetres: 7999) == .white)
        #expect(NATOColourState.computed(cloudBaseFt: 1500, visibilityMetres: 5000) == .white)
        #expect(NATOColourState.computed(cloudBaseFt: 700, visibilityMetres: 3700) == .green)
        #expect(NATOColourState.computed(cloudBaseFt: 699, visibilityMetres: 9999) == .yellow)
        #expect(NATOColourState.computed(cloudBaseFt: 300, visibilityMetres: 1600) == .yellow)
        #expect(NATOColourState.computed(cloudBaseFt: 200, visibilityMetres: 800) == .amber)
        #expect(NATOColourState.computed(cloudBaseFt: 199, visibilityMetres: 9999) == .red)
        #expect(NATOColourState.computed(cloudBaseFt: nil, visibilityMetres: 799) == .red)
        #expect(NATOColourState.computed(cloudBaseFt: 600, visibilityMetres: 3000, distinguishYellowSubdivisions: true) == .yellow1)
        #expect(NATOColourState.computed(cloudBaseFt: 400, visibilityMetres: 3000, distinguishYellowSubdivisions: true) == .yellow2)
    }

    @Test func natoCodes() throws {
        for code in ["BLU", "WHT", "GRN", "YLO", "YLO1", "YLO2", "AMB", "RED"] {
            let c = try #require(NATOColourCode(code: code))
            #expect(c.code == code && !c.isBlack)
        }
        let black = try #require(NATOColourCode(code: "BLACKBLU"))
        #expect(black.isBlack && black.state == .blue && black.code == "BLACKBLU")
        #expect(black.plainLanguage.hasPrefix("BLACK"))
        #expect(NATOColourCode(code: "BLACK") == nil)
        #expect(NATOColourCode(code: "BLUE") == nil)
        #expect(NATOColourCode(code: "YLO3") == nil)
        #expect(NATOColourState.red > .amber && NATOColourState.yellow1 < .yellow2)
        #expect(NATOColourState.green.criteriaDescription == "cloud base ≥ 700 ft and visibility ≥ 3.7 km")
    }
}

@Suite struct WeatherConditionsMergeTests {
    private func conditions(_ text: String) -> WeatherConditions {
        let tokens = text.split(separator: " ").map(String.init)
        var c = WeatherConditions()
        var i = 0
        while i < tokens.count {
            if !WeatherConditions.consumeElement(tokens, at: &i, into: &c) { i += 1 }
        }
        return c
    }

    @Test func overlayReplacesOnlyGivenElements() {
        let base = conditions("24012KT 9999 -RA SCT030")
        let merged = base.applying(conditions("4000 BKN012"))
        #expect(merged.wind?.speedKt == 12)
        #expect(merged.visibility?.metres == 4000)
        #expect(merged.weather.map(\.code) == ["-RA"])
        #expect(merged.clouds.map(\.code) == ["BKN012"])
        #expect(merged.ceilingFt == 1200)
    }

    @Test func cavokAndNSW() {
        let base = conditions("24012KT 4000 RA BKN012")
        let cavok = base.applying(conditions("CAVOK"))
        #expect(cavok.isCAVOK && cavok.clouds.isEmpty && cavok.weather.isEmpty)
        #expect(cavok.flightCategory == .vfr)
        #expect(cavok.wind?.speedKt == 12)

        let fromCavok = conditions("24012KT CAVOK").applying(conditions("BKN008"))
        #expect(!fromCavok.isCAVOK)
        #expect(fromCavok.prevailingVisibilityMetres == 10_000)
        #expect(fromCavok.ceilingFt == 800)
        #expect(fromCavok.flightCategory == .ifr)

        let nsw = base.applying(conditions("NSW"))
        #expect(nsw.weather.isEmpty && nsw.isNoSignificantWeather)
        let nsc = base.applying(conditions("NSC"))
        #expect(nsc.clouds.isEmpty && nsc.skyClear == .noSignificantCloud && nsc.ceilingFt == nil)
    }

    @Test func ceilingRules() {
        #expect(conditions("FEW005 SCT008 BKN020").ceilingFt == 2000)
        #expect(conditions("FEW005 SCT008 BKN020").lowestCloudBaseFt == 500)
        #expect(conditions("FEW005 SCT008 BKN020").significantCloudBaseFt == 800)
        #expect(conditions("VV///").ceilingFt == 0)
        #expect(conditions("BKN/// OVC040").ceilingFt == 4000)
        #expect(conditions("SCT010 NSC").ceilingFt == nil)
    }

    @Test func secondFourDigitGroupIsMinimumVisibility() {
        let c = conditions("4000 1500")
        #expect(c.visibility?.metres == 4000)
        #expect(c.visibility?.minimum?.metres == 1500)
        #expect(c.visibility?.minimum?.direction == nil)
    }

    @Test func emptyAndSummary() {
        #expect(WeatherConditions().isEmpty)
        #expect(WeatherConditions().plainLanguageSummary == "no change")
        let c = conditions("25018G30KT 4000 -SHRA BKN012CB")
        #expect(c.plainLanguageSummary == "wind 250° at 18 kt gusting 30 kt, visibility 4000 m, light rain showers, broken at 1200 ft (cumulonimbus)")
    }
}
