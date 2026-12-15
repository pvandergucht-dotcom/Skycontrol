import Foundation
import Testing
@testable import SkyNotam
import SkyCore

@Suite struct ZZProbe {
    @Test func probe() {
        func d(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { NotamSamples.date(2026, 12, day, h, m) }
        print("P1 2,500FT:", String(describing: NotamVerticalLimitParser.parse("2,500FT AMSL")))
        print("P1b 1.500FT:", String(describing: NotamVerticalLimitParser.parse("1.500 FT AMSL")))
        let and = NotamSchedule(text: "MON-FRI 0700-1100 AND 1300-1700")
        print("P2 AND sat14:", String(describing: and.isActive(at: d(19, 14))), and.displayText)
        let trailing = NotamSchedule(text: "0800-1600 MON-FRI")
        print("P3 trailing tue03:", String(describing: trailing.isActive(at: d(15, 3))), trailing.displayText)
        let srss = NotamSchedule(text: "SR-SS DAILY")
        print("P3b SR-SS DAILY 03:", String(describing: srss.isActive(at: d(15, 3))), srss.displayText)
        let cranes = NotamSamples.parse("(A0300/26 NOTAMN Q) EBBU/QOBCE/IV/M/E/000/005/5030N00500E001 A) EBBU B) 2612150000 C) 2612312359 E) CRANE 1 PSN 503012N0050015E HGT 100FT AGL. CRANE 2 PSN 503020N0050030E HGT 250FT AGL.)")
        print("P4 cranes:", cranes.obstacles.map { ($0.heightAGLFt, $0.elevationFt) })
        let deact = NotamSamples.parse("(A0301/26 NOTAMN Q) EBBU/QRDCD/IV/BO/W/000/045/5030N00500E005 A) EBBU B) 2612150000 C) 2612312359 E) EBD26 DEACTIVATED.)")
        print("P6 deactivated airspace:", deact.airspace() != nil)
        let route = NotamSamples.parse("(A0302/26 NOTAMN Q) EBBU/QARLC/I/NBO/E/085/245/5030N00500E050 A) EBBU B) 2612150000 C) 2612312359 E) ATS RTE L607 CLSD.)")
        print("P7 ATS route airspace:", route.airspace() != nil)
        let glued = NotamSamples.parse("(A0303/26 NOTAMN Q) EBBU/QMRLC/IV/NBO/A/000/999/5111N00428E005 A) EBAW B) 2612160600 C) 2612161400E) RWY 11/29 CLSD)")
        print("P8 glued text:", glued.text, glued.parseIssues.map(\.kind))
        print("P9 radius from height:", NotamGeometryParser.areas(in: "UAS ACT UP TO 500M AMSL CENTRED ON 505432N0043012E"))
        print("P10 decode QRTC:", String(describing: NotamQCode.decode("QRTC")))
        let noQ = NotamSamples.parse("(A2400/26 NOTAMC A2345/26 A) EBAW B) 2612161000 E) RWY 11/29 AVBL.)")
        print("P11 cancel w/o Q-line references:", noQ.references(NotamSamples.parse(NotamSamples.antwerpRunway)))
        let est = NotamSamples.parse(NotamSamples.brusselsCrane)
        print("P12 est status:", est.statusText(at: d(15, 12)))
        print("P13 ICAO id 5 digits:", String(describing: NotamIdentifier("A12345/26")))
        print("P14 schedule 'MON-FRI 0800-1600 EXC SAT':", NotamSchedule(text: "MON-FRI 0800-1600 EXC SAT").displayText)
        print("P15 'DAILY 0800-1200 EXC SUN, SAT 1300-1500':", NotamSchedule(text: "DAILY 0800-1200 EXC SUN, SAT 1300-1500").displayText)
        print("P16 F 'GND' G '1500FT AGL':", String(describing: NotamVerticalLimitParser.parse("1500FT AGL")))
        print("P17 'UNLESS':", String(describing: NotamVerticalLimitParser.parse("UNLESS")))
        print("P18 2 cranes comma list areas:", NotamGeometryParser.areas(in: "CRANES PSN 505405N0042904E, 505410N0042910E, 505420N0042920E HGT 150FT AGL").count)
        print("P19 locations PART:", NotamParser.parseLocations("EBBU PART 2"))
        print("P20 'DEC 31 2200-0200' jan1 01:", String(describing: NotamSchedule(text: "DEC 31 2200-0200").isActive(at: NotamSamples.date(2027, 1, 1, 1))))
        print("P21 decode Q-line w/o Q code '/RTCA/':", String(describing: NotamParser.parseQLine("EBBU/RTCA/IV/BO/W/000/045/5054N00429E005")?.code))
        let fl = NotamSamples.parse("(A0304/26 NOTAMN Q) EBBU/QWELW/IV/BO/W/000/100/5030N00500E010 A) EBBU B) 2612150000 C) 2612312359 E) MIL EXER. F) SFC G) 10000FT AMSL)")
        print("P22 band:", fl.verticalLimitsText)
        print("P23 readable 'RWY 25L/07R':", NotamTextDecoder.readable("RWY 25L/07R CLSD. ACFT MUST CTC TWR ON 118.600MHZ"))
        print("P24 readable 'AD AVBL FOR ACFT WITH PPR'", NotamTextDecoder.readable("AD AVBL FOR ACFT WITH PPR ONLY. OPS WIP."))
        print("P25 split HDR in text:", NotamParser.parseAll("(A0001/26 NOTAMN A) EBAW B) 2612150000 C) 2612160000 E) THIS REPLACES A0000/26 NOTAMN ISSUED EARLIER)").count)
    }
}
