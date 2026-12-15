import Foundation
import Testing
@testable import SkyNotam
import SkyCore

private func d(_ day: Int, _ h: Int, _ m: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
    NotamSamples.date(year, month, day, h, m)
}

@Suite struct NotamScheduleTests {
    @Test func calendarSanity() {
        // 15 Dec 2026 is a Tuesday.
        #expect(NotamUTC.isoWeekday(d(15, 12)) == 2)
        #expect(NotamUTC.isoWeekday(d(20, 12)) == 7)
    }

    @Test func weekdayRange() {
        let s = NotamSchedule(text: "MON-FRI 0800-1600")
        #expect(s.isInterpreted)
        #expect(s.rules.count == 1)
        #expect(s.rules[0].weekdays == [.monday, .tuesday, .wednesday, .thursday, .friday])
        #expect(s.isActive(at: d(15, 10)) == true)     // Tue 10:00
        #expect(s.isActive(at: d(15, 7, 59)) == false)
        #expect(s.isActive(at: d(15, 16)) == false)    // end is exclusive
        #expect(s.isActive(at: d(19, 10)) == false)    // Saturday
        #expect(s.displayText == "Mon–Fri 08:00–16:00 UTC")
    }

    @Test func dailyAndBareTimes() {
        for text in ["DAILY 0700-1500", "DLY 0700-1500", "0700-1500", "daily 0700 - 1500", "DAILY 0700Z-1500Z"] {
            let s = NotamSchedule(text: text)
            #expect(s.isInterpreted, "\(text)")
            #expect(s.isActive(at: d(20, 7)) == true, "\(text)")
            #expect(s.isActive(at: d(20, 15, 30)) == false, "\(text)")
        }
        #expect(NotamSchedule(text: "DAILY 0700-1500").displayText == "Daily 07:00–15:00 UTC")
    }

    @Test func h24() {
        let s = NotamSchedule(text: "H24")
        #expect(s.isInterpreted)
        #expect(s.isActive(at: d(16, 3)) == true)
        let window = DateInterval(start: d(16, 0), end: d(18, 0))
        #expect(s.activePeriods(in: window) == [window])
    }

    @Test func sunriseToSunsetUsesPosition() throws {
        let s = NotamSchedule(text: "SR-SS")
        #expect(s.isInterpreted)
        let ebbr = NotamSamples.ebbr
        #expect(s.isActive(at: d(16, 12), coordinate: ebbr) == true)
        #expect(s.isActive(at: d(16, 7), coordinate: ebbr) == false)    // before sunrise (~07:44 UTC)
        #expect(s.isActive(at: d(16, 16, 30), coordinate: ebbr) == false) // after sunset (~15:39 UTC)
        let periods = s.activePeriods(in: DateInterval(start: d(16, 0), end: d(17, 0)), at: ebbr)
        let p = try #require(periods.first)
        let sun = SunCalculator.sunTimes(on: d(16, 12), at: ebbr)
        #expect(p.start == sun.sunrise && p.end == sun.sunset)
        #expect(NotamSchedule(text: "HJ").isActive(at: d(16, 12), coordinate: ebbr) == true)
        #expect(NotamSchedule(text: "HN").isActive(at: d(16, 22), coordinate: ebbr) == true)
        #expect(NotamSchedule(text: "HN").isActive(at: d(16, 12), coordinate: ebbr) == false)
    }

    @Test func sunriseOffsets() throws {
        let s = NotamSchedule(text: "SR MINUS30-SS PLUS30")
        #expect(s.isInterpreted)
        let ebbr = NotamSamples.ebbr
        let p = try #require(s.activePeriods(in: DateInterval(start: d(16, 0), end: d(17, 0)), at: ebbr).first)
        let sun = SunCalculator.sunTimes(on: d(16, 12), at: ebbr)
        #expect(p.start == sun.sunrise?.addingTimeInterval(-1800))
        #expect(p.end == sun.sunset?.addingTimeInterval(1800))
        #expect(s.displayText == "Daily SR-30–SS+30 UTC")
    }

    @Test func specificDates() {
        let s = NotamSchedule(text: "DEC 15 16 0800-1200")
        #expect(s.isInterpreted)
        #expect(s.isActive(at: d(16, 10)) == true)
        #expect(s.isActive(at: d(17, 10)) == false)
        #expect(s.isActive(at: d(15, 13)) == false)
        #expect(s.displayText == "15 Dec, 16 Dec 08:00–12:00 UTC")

        let range = NotamSchedule(text: "DEC 15-17 0800-1200")
        #expect(range.rules.first?.dates.count == 3)
        #expect(range.isActive(at: d(17, 9)) == true)
        #expect(range.displayText == "15–17 Dec 08:00–12:00 UTC")

        let carried = NotamSchedule(text: "DEC 15 0800-1200 17 0900-1100")
        #expect(carried.rules.count == 2)
        #expect(carried.isActive(at: d(17, 10)) == true)
        #expect(carried.isActive(at: d(17, 11, 30)) == false)

        let yearEnd = NotamSchedule(text: "DEC 30-JAN 02 0900-1500")
        #expect(yearEnd.isActive(at: d(1, 12, month: 1, year: 2027)) == true)
        #expect(yearEnd.isActive(at: d(3, 12, month: 1, year: 2027)) == false)
        #expect(yearEnd.rules.first?.dates.count == 4)
    }

    @Test func severalRangesAndGroups() {
        let s = NotamSchedule(text: "MON-FRI 0700-1100 1300-1600, SAT 0900-1200")
        #expect(s.isInterpreted)
        #expect(s.rules.count == 2)
        #expect(s.isActive(at: d(15, 12)) == false)
        #expect(s.isActive(at: d(15, 14)) == true)
        #expect(s.isActive(at: d(19, 10)) == true)
        #expect(s.isActive(at: d(20, 10)) == false)
        let list = NotamSchedule(text: "MON WED FRI 0800-1200")
        #expect(list.rules.first?.weekdays == [.monday, .wednesday, .friday])
        #expect(list.displayText == "Mon, Wed, Fri 08:00–12:00 UTC")
    }

    @Test func exceptions() {
        let after = NotamSchedule(text: "DAILY 0800-1600 EXC SUN")
        #expect(after.isInterpreted)
        #expect(after.isActive(at: d(19, 10)) == true)
        #expect(after.isActive(at: d(20, 10)) == false)
        #expect(after.displayText == "Daily 08:00–16:00 except Sun UTC")
        let before = NotamSchedule(text: "DAILY EXC SAT SUN 0800-1600")
        #expect(before.isActive(at: d(19, 10)) == false)
        #expect(before.isActive(at: d(18, 10)) == true)
        let date = NotamSchedule(text: "MON-FRI 0800-1600 EXC DEC 25")
        #expect(date.isActive(at: d(25, 10)) == false)
        #expect(date.isActive(at: d(24, 10)) == true)
    }

    @Test func crossingMidnight() {
        let s = NotamSchedule(text: "MON 2200-0600")
        #expect(s.isActive(at: d(21, 23)) == true)    // Monday 23:00
        #expect(s.isActive(at: d(22, 5)) == true)     // Tuesday 05:00, still Monday's period
        #expect(s.isActive(at: d(22, 23)) == false)   // Tuesday night
    }

    @Test func continuousSpan() {
        let s = NotamSchedule(text: "DEC 15 0800-DEC 17 1600")
        #expect(s.isInterpreted)
        #expect(s.spans.count == 1)
        #expect(s.isActive(at: d(16, 3)) == true)
        #expect(s.isActive(at: d(17, 17)) == false)
        #expect(s.isActive(at: d(15, 7)) == false)
        #expect(s.displayText == "15 Dec 08:00 – 17 Dec 16:00 UTC")
    }

    @Test func daysWithoutTimesAreWholeDays() {
        let s = NotamSchedule(text: "SAT SUN")
        #expect(s.isInterpreted)
        #expect(s.isActive(at: d(19, 3)) == true)
        #expect(s.isActive(at: d(18, 3)) == false)
    }

    @Test func unparseableSchedules() {
        for text in ["", "EVERY SECOND TUESDAY OF THE MONTH", "0800", "15 0800-1200", "0800-", "SR-", "2500-2600", "MON-FRI 0800-1600 EXC HOL",
                     "DEC 32 0800-1200", "123 0800-1200"] {
            let s = NotamSchedule(text: text)
            #expect(!s.isInterpreted, "\(text)")
            #expect(s.isActive(at: d(15, 10)) == nil, "\(text)")
            #expect(s.activePeriods(in: DateInterval(start: d(15, 0), end: d(16, 0))).isEmpty)
            #expect(s.displayText.hasSuffix("(schedule not interpreted)"))
        }
    }
}

@Suite struct NotamValidityTests {
    @Test func activityThroughTheDay() {
        let n = NotamSamples.parse(NotamSamples.schaffenPJE)
        #expect(n.activity(at: d(14, 12)) == .notYetActive)
        #expect(n.activity(at: d(16, 7)) == .inactive)       // valid, before the daily 0800
        #expect(n.activity(at: d(15, 9)) == .active)
        #expect(n.activity(at: d(15, 17)) == .inactive)
        #expect(n.activity(at: d(20, 15, 59)) == .active)
        #expect(n.activity(at: d(20, 16)) == .expired)
        #expect(n.isActive(at: d(16, 12)))
        #expect(!n.isActive(at: d(16, 18)))
    }

    @Test func overlapsRespectsSchedule() {
        let n = NotamSamples.parse(NotamSamples.schaffenPJE)
        #expect(n.overlaps(start: d(16, 7), end: d(16, 9)))
        #expect(!n.overlaps(start: d(16, 17), end: d(16, 23)))
        #expect(!n.overlaps(start: d(21, 8), end: d(21, 12)))
        #expect(!n.overlaps(start: d(10, 8), end: d(14, 12)))
        // Reversed bounds are tolerated.
        #expect(n.overlaps(start: d(16, 9), end: d(16, 7)))
        let periods = n.activePeriods(from: d(15, 0), to: d(18, 0))
        #expect(periods.count == 3)
        #expect(periods.first == DateInterval(start: d(15, 8), end: d(15, 16)))
    }

    @Test func noScheduleAndInstantWindows() {
        let n = NotamSamples.parse(NotamSamples.antwerpRunway)
        #expect(n.activity(at: d(16, 6)) == .active)
        #expect(n.activity(at: d(16, 14)) == .expired)
        #expect(n.overlaps(start: d(16, 13, 59), end: d(16, 13, 59)))
        #expect(!n.overlaps(start: d(16, 14), end: d(16, 14)))
        #expect(n.activePeriods(from: d(16, 0), to: d(17, 0)) == [DateInterval(start: d(16, 6), end: d(16, 14))])
    }

    @Test func permanentAndEstimatedAreConservative() {
        let perm = NotamSamples.parse(NotamSamples.firWide)
        #expect(perm.activity(at: d(1, 0, year: 2030)) == .active)
        #expect(perm.overlaps(start: d(1, 0, year: 2030), end: d(2, 0, year: 2030)))
        let est = NotamSamples.parse(NotamSamples.brusselsCrane)
        #expect(est.activity(at: d(1, 0, month: 3, year: 2027)) == .possiblyActive)
        #expect(est.isActive(at: d(1, 0, month: 3, year: 2027)))
        #expect(est.overlaps(start: d(1, 0, month: 3, year: 2027), end: d(2, 0, month: 3, year: 2027)))
        #expect(est.statusText(at: d(1, 0, month: 3, year: 2027)) == "Possibly active · estimated end passed")
    }

    @Test func uninterpretedScheduleIsPossiblyActive() {
        var n = NotamSamples.parse(NotamSamples.schaffenPJE)
        n.schedule = "DURING DAYLIGHT HR WHEN WX PERMITS"
        #expect(n.hasUninterpretedSchedule)
        #expect(n.activity(at: d(16, 22)) == .possiblyActive)
        #expect(n.overlaps(start: d(16, 21), end: d(16, 23)))
        #expect(n.statusText(at: d(16, 22)) == "Possibly active · schedule not interpreted")
        #expect(n.activePeriods(from: d(16, 0), to: d(17, 0)) == [DateInterval(start: d(16, 0), end: d(17, 0))])
    }

    @Test func cancellationIsNeverActive() {
        let c = NotamSamples.parse(NotamSamples.antwerpCancel)
        #expect(c.activity(at: d(16, 12)) == .cancellation)
        #expect(!c.overlaps(start: d(16, 0), end: d(17, 0)))
        #expect(c.statusText(at: d(16, 12)) == "Cancels A2345/26")
    }

    @Test func validityTexts() {
        #expect(NotamSamples.parse(NotamSamples.antwerpRunway).validityText == "16 Dec 2026 06:00–14:00 UTC")
        #expect(NotamSamples.parse(NotamSamples.schaffenPJE).validityText == "15 Dec 2026 08:00 – 20 Dec 2026 16:00 UTC")
        #expect(NotamSamples.parse(NotamSamples.schaffenPJE).fullValidityText
            == "15 Dec 2026 08:00 – 20 Dec 2026 16:00 UTC · Daily 08:00–16:00 UTC")
        #expect(NotamSamples.parse(NotamSamples.firWide).validityText == "From 1 Dec 2026 00:00 UTC (permanent)")
        #expect(NotamSamples.parse(NotamSamples.brusselsCrane).validityText == "1 Dec 2026 00:00 – 31 Jan 2027 23:59 UTC (estimated end)")
        #expect(NotamSamples.parse(NotamSamples.antwerpCancel).validityText == "Effective 16 Dec 2026 10:00 UTC")
        #expect(Notam(text: "X").validityText == "Validity unknown")
    }

    @Test func statusTexts() {
        let n = NotamSamples.parse(NotamSamples.schaffenPJE)
        #expect(n.statusText(at: d(15, 5)) == "Starts in 3 h")
        #expect(n.statusText(at: d(15, 9)) == "Active · ends in 7 h")
        #expect(n.statusText(at: d(15, 17)) == "Inactive · next active in 15 h")
        #expect(n.statusText(at: d(21, 16)) == "Expired 1 d ago")
        let rwy = NotamSamples.parse(NotamSamples.antwerpRunway)
        #expect(rwy.statusText(at: d(16, 13, 15)) == "Active · ends in 45 min")
        #expect(NotamSamples.parse(NotamSamples.firWide).statusText(at: d(16, 0)) == "Active · permanent")
        #expect(NotamActivity.possiblyActive.mustBeConsidered && !NotamActivity.inactive.mustBeConsidered)
    }
}
