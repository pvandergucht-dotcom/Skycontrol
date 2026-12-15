import Foundation
@testable import SkyWeather

/// Builds a UTC date for tests.
func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    var c = DateComponents()
    c.year = year; c.month = month; c.day = day; c.hour = hour; c.minute = minute
    return WeatherTime.calendar.date(from: c) ?? Date(timeIntervalSince1970: 0)
}

/// Reference "now" used by most tests: 15 Dec 2026 10:30 UTC.
let testNow = utc(2026, 12, 15, 10, 30)

func approx(_ a: Double?, _ b: Double, _ tolerance: Double = 0.01) -> Bool {
    guard let a else { return false }
    return abs(a - b) <= tolerance
}
