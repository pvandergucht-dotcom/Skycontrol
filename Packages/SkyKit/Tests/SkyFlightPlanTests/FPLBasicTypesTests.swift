import Foundation
import Testing
import SkyCore
@testable import SkyFlightPlan

@Suite struct FPLTimeTests {
    @Test func timeOfDayFromDateAndText() throws {
        #expect(FPLTimeOfDay(date: FPLFixtures.eobt).hhmm == "1000")
        // Seconds are dropped, not rounded.
        #expect(FPLTimeOfDay(date: FPLFixtures.eobt.addingTimeInterval(59)).hhmm == "1000")
        #expect(FPLTimeOfDay(hhmm: "0945") == FPLTimeOfDay(hour: 9, minute: 45))
        #expect(FPLTimeOfDay(hhmm: "09:45") == FPLTimeOfDay(hour: 9, minute: 45))
        #expect(FPLTimeOfDay(hhmm: "0945Z") == FPLTimeOfDay(hour: 9, minute: 45))
        #expect(FPLTimeOfDay(hhmm: "0945 UTC") == FPLTimeOfDay(hour: 9, minute: 45))
        #expect(FPLTimeOfDay(hhmm: "945") == nil)
        #expect(FPLTimeOfDay(hhmm: "") == nil)
        #expect(FPLTimeOfDay(hhmm: "ab12") == nil)
        let bad = try #require(FPLTimeOfDay(hhmm: "2460"))
        #expect(!bad.isValid && bad.hhmm == "2460")
        #expect(FPLTimeOfDay(hour: 23, minute: 59).isValid)
        #expect(!FPLTimeOfDay(hour: -1, minute: 0).isValid)
        #expect(FPLTimeOfDay(hour: 9, minute: 5).displayText == "09:05 UTC")
    }

    @Test func timeOfDayArithmeticWrapsAtMidnight() {
        let t = FPLTimeOfDay(hour: 23, minute: 40)
        #expect(t.adding(minutes: 35) == FPLTimeOfDay(hour: 0, minute: 15))
        #expect(t.adding(minutes: -1440) == t)
        #expect(FPLTimeOfDay(hour: 0, minute: 10).adding(minutes: -20) == FPLTimeOfDay(hour: 23, minute: 50))
        #expect(FPLTimeOfDay(hour: 1, minute: 0) < FPLTimeOfDay(hour: 1, minute: 1))
        // Huge values never trap.
        _ = FPLTimeOfDay(hour: Int.max, minute: Int.min).adding(minutes: Int.min)
        let dof = FPLDateOfFlight(year: 2026, month: 12, day: 15)
        #expect(FPLTimeOfDay(hour: 10, minute: 0).date(on: dof) == FPLFixtures.eobt)
        #expect(FPLTimeOfDay(hour: 24, minute: 0).date(on: dof) == nil)
    }

    @Test func durationConversions() throws {
        #expect(FPLDuration(seconds: 2100).hhmm == "0035")
        #expect(FPLDuration(seconds: 2129).totalMinutes == 35)     // 35.48 min → 35
        #expect(FPLDuration(seconds: 2130).totalMinutes == 36)     // 35.5 min → 36
        #expect(FPLDuration(seconds: 2159, rounding: .down).totalMinutes == 35)
        #expect(FPLDuration(seconds: 2101, rounding: .up).totalMinutes == 36)
        #expect(FPLDuration(seconds: 2100, rounding: .up).totalMinutes == 35)
        // 3.2 h × 3600 suffers from floating error but must still give 3:12 when rounding down.
        #expect(FPLDuration(seconds: 96.0 / 30 * 3600, rounding: .down).hhmm == "0312")
        #expect(FPLDuration(seconds: -60) == .zero)
        #expect(FPLDuration(seconds: .nan) == .zero)
        #expect(FPLDuration(seconds: .infinity) == .zero)
        #expect(FPLDuration(hours: 4, minutes: 30).hhmm == "0430")
        #expect(FPLDuration(hours: 4, minutes: 30).displayText == "4:30")
        #expect(FPLDuration(totalMinutes: 6000).hhmm == "9959")
        #expect(!FPLDuration(totalMinutes: 6000).isRepresentable)
        #expect(FPLDuration(hhmm: "0130")?.totalMinutes == 90)
        #expect(FPLDuration(hhmm: "0075") == nil)
        #expect(FPLDuration(hhmm: "130") == nil)
        #expect(try #require(FPLDuration(hhmm: "0035")) + FPLDuration(totalMinutes: 30) == FPLDuration(totalMinutes: 65))
        #expect(FPLDuration(totalMinutes: 35).seconds == 2100)
    }

    @Test func dateOfFlight() throws {
        let d = FPLDateOfFlight(date: FPLFixtures.eobt)
        #expect(d.text == "261215" && d.isValid)
        #expect(d.displayText == "15 DEC 2026")
        #expect(FPLDateOfFlight(text: "261215") == d)
        #expect(FPLDateOfFlight(text: "26121") == nil)
        #expect(FPLDateOfFlight(text: "2612AB") == nil)
        let feb30 = try #require(FPLDateOfFlight(text: "260230"))
        #expect(!feb30.isValid && feb30.date == nil && feb30.displayText == "260230")
        #expect(try #require(FPLDateOfFlight(text: "281302")).isValid == false)
        #expect(FPLDateOfFlight(text: "280229")?.isValid == true)   // 2028 is a leap year
        #expect(d.adding(days: 17)?.text == "270101")
        #expect(FPLDateOfFlight(text: "261214")! < d)
        #expect(d.date == FPLFixtures.date(2026, 12, 15))
    }
}

@Suite struct FPLSpeedLevelTests {
    @Test func speeds() {
        #expect(FPLCruisingSpeed(knots: 104.6).text == "N0105")
        #expect(FPLCruisingSpeed(kilometresPerHour: 189.5).text == "K0190")
        #expect(FPLCruisingSpeed.mach(hundredths: 82).text == "M082")
        #expect(FPLCruisingSpeed(text: "N0105") == .knots(105))
        #expect(FPLCruisingSpeed(text: "n105") == .knots(105))
        #expect(FPLCruisingSpeed(text: "K0190") == .kilometresPerHour(190))
        #expect(FPLCruisingSpeed(text: "M082") == .mach(hundredths: 82))
        #expect(FPLCruisingSpeed(text: "M0820") == nil)
        #expect(FPLCruisingSpeed(text: "N10500") == nil)
        #expect(FPLCruisingSpeed(text: "X0100") == nil)
        #expect(FPLCruisingSpeed(text: "N") == nil)
        #expect(FPLCruisingSpeed.knots(105).displayText == "105 kt")
        #expect(FPLCruisingSpeed.mach(hundredths: 82).displayText == "M0.82")
        #expect(FPLCruisingSpeed.knots(0).isWithinFieldRange == false)
        #expect(FPLCruisingSpeed.knots(-5).text == "N0000")
        let kmh = FPLCruisingSpeed.kilometresPerHour(185).knotsEquivalent ?? 0
        #expect(abs(kmh - 99.892) < 0.001)                      // 185 km/h ÷ 1.852
        #expect(FPLCruisingSpeed.mach(hundredths: 82).knotsEquivalent == nil)
    }

    @Test func levels() {
        #expect(FPLCruisingLevel(altitudeFt: 2500) == .altitude(hundredsOfFeet: 25))
        #expect(FPLCruisingLevel(altitudeFt: 2500).text == "A025")
        #expect(FPLCruisingLevel(altitudeFt: 4500).text == "A045")       // at the Belgian TA: altitude
        #expect(FPLCruisingLevel(altitudeFt: 5500).text == "F055")       // above: flight level
        #expect(FPLCruisingLevel(altitudeFt: 2449).text == "A024")
        #expect(FPLCruisingLevel(altitudeFt: 3000, transitionAltitudeFt: 2000).text == "F030")
        #expect(FPLCruisingLevel(altitudeFt: -300).text == "A000")
        #expect(FPLCruisingLevel(altitudeFt: .nan).text == "A000")
        #expect(FPLCruisingLevel(text: "VFR") == .vfr)
        #expect(FPLCruisingLevel(text: "A025") == .altitude(hundredsOfFeet: 25))
        #expect(FPLCruisingLevel(text: "F065") == .flightLevel(65))
        #expect(FPLCruisingLevel(text: "S1130") == .standardMetricLevel(tensOfMetres: 1130))
        #expect(FPLCruisingLevel(text: "M0840") == .metricAltitude(tensOfMetres: 840))
        #expect(FPLCruisingLevel(text: "A0250") == nil)
        #expect(FPLCruisingLevel(text: "B025") == nil)
        #expect(FPLCruisingLevel(text: "VF") == nil)
        #expect(FPLCruisingLevel.flightLevel(65).displayText == "FL065")
        #expect(FPLCruisingLevel.altitude(hundredsOfFeet: 25).displayText == "2500 ft")
        #expect(FPLCruisingLevel.metricAltitude(tensOfMetres: 840).displayText == "8400 m")
        #expect(FPLCruisingLevel.flightLevel(65).approximateAltitudeFt == 6500)
        #expect(FPLCruisingLevel.vfr.approximateAltitudeFt == nil)
        #expect(abs((FPLCruisingLevel.metricAltitude(tensOfMetres: 840).approximateAltitudeFt ?? 0) - 27_559.06) < 0.01)
    }

    @Test func combinedSpeedAndLevel() throws {
        let a = try #require(FPLCruisingSpeed.parseSpeedAndLevel("N0105VFR"))
        #expect(a.speed == .knots(105) && a.level == .vfr)
        let b = try #require(FPLCruisingSpeed.parseSpeedAndLevel("N0105A035"))
        #expect(b.speed == .knots(105) && b.level == .altitude(hundredsOfFeet: 35))
        let c = try #require(FPLCruisingSpeed.parseSpeedAndLevel("M082F350"))
        #expect(c.speed == .mach(hundredths: 82) && c.level == .flightLevel(350))
        let d = try #require(FPLCruisingSpeed.parseSpeedAndLevel("K0190M0840"))
        #expect(d.speed == .kilometresPerHour(190) && d.level == .metricAltitude(tensOfMetres: 840))
        #expect(FPLCruisingSpeed.parseSpeedAndLevel("N0105") == nil)
        #expect(FPLCruisingSpeed.parseSpeedAndLevel("VFR") == nil)
        #expect(FPLCruisingSpeed.parseSpeedAndLevel("") == nil)
        #expect(FPLCruisingSpeed.parseSpeedAndLevel("N0105X035") == nil)
    }
}

@Suite struct FPLTextTests {
    @Test func freeTextSanitising() {
        #expect(FPLText.freeText("Liège-Bierset (EBLG)") == "LIEGE BIERSET EBLG")
        #expect(FPLText.freeText("  van  den Berg ") == "VAN DEN BERG")
        #expect(FPLText.freeText("Ørsted / Æro") == "ORSTED AERO")
        #expect(FPLText.freeText("Straße") == "STRASSE")
        #expect(FPLText.freeText("PPR: OK, TEL +32.") == "PPR: OK, TEL +32.")
        #expect(FPLText.freeText("---") == "")
        #expect(FPLText.code("OO-ABC") == "OOABC")
        #expect(FPLText.code(" ebaw ") == "EBAW")
        #expect(FPLText.isCleanFreeText("White blue"))
        #expect(!FPLText.isCleanFreeText("Dupont-Durand"))
    }
}
