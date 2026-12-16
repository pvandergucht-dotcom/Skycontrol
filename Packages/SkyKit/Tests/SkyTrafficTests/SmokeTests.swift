import Testing
@testable import SkyTraffic

@Suite struct SmokeTests {
    @Test func compiles() { #expect(TrafficAlertLevel.alert > .advisory) }
}
