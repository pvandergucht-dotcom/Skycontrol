import Testing
@testable import SkyNav

@Suite struct BuildSmokeTests {
    @Test func compiles() { #expect(NavAlertLevel.warning > .caution) }
}
