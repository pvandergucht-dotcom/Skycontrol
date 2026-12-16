import Foundation
import Testing
import SkyCore
@testable import SkyNav

private typealias F = NavFixtures

/// A point `nm` south of the Antwerp CTR's southern boundary, on EBAW's meridian.
private func southOfCTR(_ nm: Double) -> Coordinate {
    Coordinate(F.antwerpCTRSouth - nm / nmPerDegreeLatitude, F.ebaw.coordinate.longitude)
}

/// Southern boundary of the Brussels TMA fixture.
private let tmaSouth = F.ebbr.coordinate.latitude - 15.0 / 60

private func area(_ id: String, _ name: String, _ type: AirspaceType, _ cls: AirspaceClass, center: Coordinate,
                  halfNM: Double = 5, lower: VerticalLimit = .ground, upper: VerticalLimit = .feetMSL(4500),
                  activation: AirspaceActivation = .permanent, frequencies: [Frequency] = []) -> Airspace {
    Airspace(id: id, name: name, type: type, airspaceClass: cls, lower: lower, upper: upper,
             polygons: [F.square(center: center, halfNM: halfNM)], frequencies: frequencies, activation: activation)
}

@Suite struct AirspaceAlertPredictionTests {
    let engine = AirspaceAlertEngine()

    @Test func enteringCTRAheadIsCautionAtThreeMinutes() throws {
        // 6 NM south of the CTR at 120 kt: entry after 6/120 h = 180 s.
        let alerts = engine.evaluate(F.state(southOfCTR(6), alt: 1500, gs: 120, trk: 0), airspaces: [F.antwerpCTR])
        #expect(alerts.count == 1)
        let a = try #require(alerts.first)
        #expect(a.id == "EBAW-CTR")
        #expect(a.kind == .entering)
        #expect(a.level == .caution)
        #expect(a.isRestrictive)
        #expect(near(a.timeToEntrySeconds, 180, 0.01))
        #expect(near(a.distanceToEntryNM, 6, 1e-3))
        #expect(nearCoordinate(a.entryPoint, Coordinate(F.antwerpCTRSouth, F.ebaw.coordinate.longitude), nm: 0.01))
        #expect(a.verticalRelation == .within)
        #expect(near(a.predictedAltitudeFt, 1500))
        #expect(!a.activationUncertain)
        #expect(a.text == "ANTWERPEN CTR (D) ahead in 3:00 (6.0 NM) · GND – 2500 ft")
        #expect(a.speechText == "Airspace ahead, Antwerpen CTR class Delta, in 3 minutes")
    }

    @Test func enteringWithinTwoMinutesIsWarning() throws {
        let a = try #require(engine.evaluate(F.state(southOfCTR(4), gs: 120, trk: 0), airspaces: [F.antwerpCTR]).first)
        #expect(a.kind == .entering)
        #expect(a.level == .warning)
        #expect(near(a.timeToEntrySeconds, 120, 0.01))
        #expect(a.text == "ANTWERPEN CTR (D) ahead in 2:00 (4.0 NM) · GND – 2500 ft")
        #expect(a.speechText == "Airspace ahead, Antwerpen CTR class Delta, in 2 minutes")

        let soon = try #require(engine.evaluate(F.state(southOfCTR(2.5), gs: 120, trk: 0), airspaces: [F.antwerpCTR]).first)
        #expect(near(soon.timeToEntrySeconds, 75, 0.01))
        #expect(soon.speechText == "Airspace ahead, Antwerpen CTR class Delta, in 1 minute")
        #expect(soon.text.contains("ahead in 1:15 (2.5 NM)"))

        let veryClose = try #require(engine.evaluate(F.state(southOfCTR(0.1), gs: 120, trk: 0), airspaces: [F.antwerpCTR]).first)
        #expect(veryClose.speechText.hasSuffix(", now"))
    }

    @Test func groundSpeedScalesTheTimeToEntry() throws {
        // Same 6 NM at 90 kt: 240 s.
        let a = try #require(engine.evaluate(F.state(southOfCTR(6), gs: 90, trk: 0), airspaces: [F.antwerpCTR]).first)
        #expect(near(a.timeToEntrySeconds, 240, 0.01))
        #expect(a.level == .caution)
    }

    @Test func nothingBeyondLookAheadOrWhenTrackingAway() {
        // 11 NM at 120 kt = 5.5 min > 5 min look-ahead.
        #expect(engine.evaluate(F.state(southOfCTR(11), gs: 120, trk: 0), airspaces: [F.antwerpCTR]).isEmpty)
        // Heading south, away from the CTR.
        #expect(engine.evaluate(F.state(southOfCTR(3), gs: 120, trk: 180), airspaces: [F.antwerpCTR]).isEmpty)
        // Passing below the CTR's ceiling? No: above it at 3000 ft.
        #expect(engine.evaluate(F.state(southOfCTR(3), alt: 3000, gs: 120, trk: 0), airspaces: [F.antwerpCTR]).isEmpty)
    }

    @Test func insideWithExitTime() throws {
        let a = try #require(engine.evaluate(F.state(F.ebaw.coordinate, alt: 1500, gs: 120, trk: 0), airspaces: [F.antwerpCTR]).first)
        #expect(a.kind == .inside)
        #expect(a.level == .warning)
        #expect(a.timeToEntrySeconds == 0)
        #expect(a.distanceToEntryNM == 0)
        // Northern boundary 5/60° = 5.0034 NM away at 120 kt → 150.1 s.
        #expect(near(a.timeToExitSeconds, 150.101, 0.01))
        #expect(a.text == "Inside ANTWERPEN CTR (D) · GND – 2500 ft · exit in 2:30")
        #expect(a.speechText == "Inside airspace, Antwerpen CTR class Delta")
        // Stationary: inside, no exit prediction.
        let parked = try #require(engine.evaluate(F.state(F.ebaw.coordinate, alt: 39, gs: 0, trk: nil), airspaces: [F.antwerpCTR]).first)
        #expect(parked.kind == .inside)
        #expect(parked.timeToExitSeconds == nil)
        #expect(parked.text == "Inside ANTWERPEN CTR (D) · GND – 2500 ft")
    }

    @Test func verticalProximityAboveTheCeiling() throws {
        let a = try #require(engine.evaluate(F.state(F.ebaw.coordinate, alt: 2600, gs: 120, trk: 0), airspaces: [F.antwerpCTR]).first)
        #expect(a.kind == .verticalProximity)
        #expect(a.verticalRelation == .aboveAirspace)
        #expect(near(a.verticalDistanceFt, 100))
        #expect(a.level == .caution)
        #expect(a.text == "ANTWERPEN CTR (D) 100 ft below · GND – 2500 ft")
        #expect(a.speechText == "Airspace 100 feet below, Antwerpen CTR class Delta")
        // 500 ft above: outside the 200 ft buffer → nothing.
        #expect(engine.evaluate(F.state(F.ebaw.coordinate, alt: 3000, gs: 120, trk: 0), airspaces: [F.antwerpCTR]).isEmpty)
    }

    @Test func descendingIntoTheCTRFromAbove() throws {
        // 500 ft above at −500 ft/min: entry after 60 s, 2 NM along the track.
        let a = try #require(engine.evaluate(F.state(F.ebaw.coordinate, alt: 3000, gs: 120, trk: 0, vs: -500),
                                             airspaces: [F.antwerpCTR]).first)
        #expect(a.kind == .entering)
        #expect(a.level == .warning)
        #expect(near(a.timeToEntrySeconds, 60, 1e-6))
        #expect(near(a.distanceToEntryNM, 2, 1e-6))
        #expect(near(a.predictedAltitudeFt, 2500, 1e-6))
        #expect(a.text == "ANTWERPEN CTR (D) ahead in 1:00 (2.0 NM) · GND – 2500 ft")
        // A tiny vertical speed (below 100 ft/min) is ignored.
        #expect(engine.evaluate(F.state(F.ebaw.coordinate, alt: 3000, gs: 120, trk: 0, vs: -50), airspaces: [F.antwerpCTR]).isEmpty)
    }

    @Test func climbingIntoTheTMAOverhead() throws {
        // Under the Brussels TMA (base 2500 ft) at 2000 ft climbing 500 ft/min: 60 s.
        let a = try #require(engine.evaluate(F.state(F.ebbr.coordinate, alt: 2000, gs: 100, trk: 270, vs: 500),
                                             airspaces: [F.brusselsTMA]).first)
        #expect(a.kind == .entering)
        #expect(a.level == .warning)
        #expect(near(a.timeToEntrySeconds, 60, 1e-6))
        #expect(near(a.distanceToEntryNM, 100.0 / 60, 1e-6))
        #expect(a.speechText == "Airspace ahead, Brussels TMA ONE class Charlie, in 1 minute")
    }

    @Test func lateralEntryReachedOnlyAfterClimbingThroughTheBase() throws {
        // 2 NM south of the TMA at 1800 ft, +500 ft/min, 120 kt: laterally inside after 60 s
        // (2300 ft, below the 2500 ft base), at the base after 84 s / 2.8 NM.
        let p = Coordinate(tmaSouth - 2 / nmPerDegreeLatitude, F.ebbr.coordinate.longitude)
        let a = try #require(engine.evaluate(F.state(p, alt: 1800, gs: 120, trk: 0, vs: 500), airspaces: [F.brusselsTMA]).first)
        #expect(a.kind == .entering)
        #expect(near(a.timeToEntrySeconds, 84, 0.01))
        #expect(near(a.distanceToEntryNM, 2.8, 1e-3))
        #expect(near(a.predictedAltitudeFt, 2500, 0.1))
        #expect(a.level == .warning)
        // Level at 1800 ft: passes underneath, more than 200 ft below the base → nothing.
        #expect(engine.evaluate(F.state(p, alt: 1800, gs: 120, trk: 0, vs: 0), airspaces: [F.brusselsTMA]).isEmpty)
        // Level at 2400 ft: within 200 ft below the base → vertical proximity ahead.
        let close = try #require(engine.evaluate(F.state(p, alt: 2400, gs: 120, trk: 0), airspaces: [F.brusselsTMA]).first)
        #expect(close.kind == .verticalProximity)
        #expect(close.verticalRelation == .belowAirspace)
        #expect(near(close.verticalDistanceFt, 100))
        #expect(near(close.timeToEntrySeconds, 60, 0.01))
        #expect(close.text == "BRUSSELS TMA ONE (C) 100 ft above in 1:00 (2.0 NM) · 2500 ft – FL065")
        #expect(close.speechText == "Airspace 100 feet above, Brussels TMA ONE class Charlie, in 1 minute")
    }

    @Test func flightLevelLimitsUseTheQNH() throws {
        // FL65 at QNH 1023: 6500 + (1023 − 1013.25) × 27 = 6763.25 ft.
        #expect(near(VerticalLimit.flightLevel(65).altitudeFt(qnh: 1023), 6763.25, 1e-9))
        let state = F.state(F.ebbr.coordinate, alt: 6600, gs: 100, trk: 90)
        let standard = try #require(engine.evaluate(state, airspaces: [F.brusselsTMA]).first)
        #expect(standard.kind == .verticalProximity)
        #expect(near(standard.verticalDistanceFt, 100, 1e-9))
        var config = AirspaceAlertConfiguration()
        config.qnhHPa = 1023
        let high = try #require(AirspaceAlertEngine(configuration: config).evaluate(state, airspaces: [F.brusselsTMA]).first)
        #expect(high.kind == .inside)
    }

    @Test func aglLowerLimitUsesTerrain() throws {
        // An area from 1500 ft AGL over 1000 ft terrain: base 2500 ft AMSL.
        let ardennes = area("EBD-TEST", "TEST DANGER", .danger, .unclassified, center: F.ebsp.coordinate,
                            lower: .feetAGL(1500), upper: .flightLevel(95))
        let state = F.state(F.ebsp.coordinate, alt: 2400, gs: 90, trk: 0)
        let withTerrain = AirspaceAlertEngine(elevationProvider: ConstantElevationProvider(1000))
        let a = try #require(withTerrain.evaluate(state, airspaces: [ardennes]).first)
        #expect(a.kind == .verticalProximity)
        #expect(near(a.verticalDistanceFt, 100))
        // Without terrain data the base is taken as 1500 ft AMSL (0 ft terrain) → inside.
        #expect(engine.evaluate(state, airspaces: [ardennes]).first?.kind == .inside)
    }

    @Test func lateralProximityWhenPassingClose() throws {
        let east = F.ebaw.coordinate.longitude + 5 / (60 * cos(F.ebaw.coordinate.latitude * .pi / 180))
        func passing(_ nm: Double) -> Coordinate {
            Coordinate(F.ebaw.coordinate.latitude, east + nm / (60 * cos(F.ebaw.coordinate.latitude * .pi / 180)))
        }
        let a = try #require(engine.evaluate(F.state(passing(0.3), alt: 1500, gs: 120, trk: 0), airspaces: [F.antwerpCTR]).first)
        #expect(a.kind == .lateralProximity)
        #expect(a.level == .caution)
        #expect(near(a.lateralDistanceNM, 0.3, 1e-6))
        #expect(a.timeToEntrySeconds == 0)
        #expect(a.text == "ANTWERPEN CTR (D) 0.3 NM away · GND – 2500 ft")
        #expect(a.speechText == "Airspace close, Antwerpen CTR class Delta, 0.3 miles")
        #expect(engine.evaluate(F.state(passing(0.6), alt: 1500, gs: 120, trk: 0), airspaces: [F.antwerpCTR]).isEmpty)
        // Well above the CTR: not relevant.
        #expect(engine.evaluate(F.state(passing(0.3), alt: 3000, gs: 120, trk: 0), airspaces: [F.antwerpCTR]).isEmpty)
        // Converging at 45° from 1 NM outside: lateral proximity is superseded by the entry.
        let converging = try #require(engine.evaluate(F.state(passing(1), alt: 1500, gs: 120, trk: 315),
                                                      airspaces: [F.antwerpCTR]).first)
        #expect(converging.kind == .entering)
        #expect(near(converging.distanceToEntryNM, 2.squareRoot(), 0.01))
    }

    @Test func unknownAltitudeAssumesTheAirspaceIsAtYourLevel() throws {
        let inside = try #require(engine.evaluate(F.state(F.ebaw.coordinate, alt: nil, gs: 120, trk: 0), airspaces: [F.antwerpCTR]).first)
        #expect(inside.kind == .inside)
        #expect(inside.verticalRelation == .unknown)
        #expect(inside.text.hasSuffix(" · altitude unknown"))
        let ahead = try #require(engine.evaluate(F.state(southOfCTR(3), alt: nil, gs: 120, trk: 0), airspaces: [F.antwerpCTR]).first)
        #expect(ahead.kind == .entering)
        #expect(ahead.verticalRelation == .unknown)
        #expect(near(ahead.timeToEntrySeconds, 90, 0.01))
    }

    @Test func invalidStateYieldsNothing() {
        #expect(engine.evaluate(F.state(Coordinate(.nan, 4), gs: 120, trk: 0), airspaces: [F.antwerpCTR]).isEmpty)
        #expect(engine.evaluate(F.state(F.ebaw.coordinate), airspaces: []).isEmpty)
        let broken = Airspace(id: "X", name: "BROKEN", type: .ctr, airspaceClass: .d, lower: .ground, upper: .feetMSL(2000),
                              polygons: [[F.ebaw.coordinate]])
        #expect(engine.evaluate(F.state(F.ebaw.coordinate), airspaces: [broken]).isEmpty)
    }

    @Test func multipleAirspacesAreSortedByImportance() {
        let rmz = area("EBKT-RMZ", "KORTRIJK RMZ", .rmz, .g, center: F.ebaw.coordinate, halfNM: 12)
        let state = F.state(F.ebaw.coordinate, alt: 1500, gs: 120, trk: 0)
        let alerts = engine.evaluate(state, airspaces: [rmz, F.antwerpCTR, F.brusselsTMA])
        #expect(alerts.map(\.id) == ["EBAW-CTR", "EBKT-RMZ"])
        #expect(alerts.map(\.level) == [.warning, .advisory])
    }
}

@Suite struct AirspaceAlertFilterTests {
    let state = F.state(F.ebaw.coordinate, alt: 1500, gs: 100, trk: 0)

    @Test func classOrTypeSelectsAirspace() throws {
        let engine = AirspaceAlertEngine()
        let classE = area("E1", "SOME CTA", .other, .e, center: F.ebaw.coordinate)
        #expect(engine.evaluate(state, airspaces: [classE]).isEmpty, "class E of type OTHER does not alert")
        let rmz = area("R1", "ANTWERP RMZ", .rmz, .e, center: F.ebaw.coordinate)
        let a = try #require(engine.evaluate(state, airspaces: [rmz]).first)
        #expect(a.kind == .inside)
        #expect(!a.isRestrictive)
        #expect(a.level == .advisory, "informational airspace is capped")
        let fir = area("EBBU", "BRUSSELS FIR", .fir, .g, center: F.ebaw.coordinate, halfNM: 60)
        #expect(engine.evaluate(state, airspaces: [fir]).isEmpty)
        // `assess` ignores the filters.
        #expect(engine.assess(fir, state: state)?.kind == .inside)
        #expect(engine.assess(fir, state: state)?.level == .advisory)
        var config = AirspaceAlertConfiguration()
        config.alertClasses = [.e]
        #expect(AirspaceAlertEngine(configuration: config).evaluate(state, airspaces: [classE]).count == 1)
        config.alertClasses = []
        config.alertTypes = []
        #expect(AirspaceAlertEngine(configuration: config).evaluate(state, airspaces: [F.antwerpCTR]).isEmpty)
    }

    @Test func informationalLevelCanBeRaised() throws {
        var config = AirspaceAlertConfiguration()
        config.informationalMaximumLevel = .caution
        let rmz = area("R1", "ANTWERP RMZ", .rmz, .e, center: F.ebaw.coordinate)
        #expect(AirspaceAlertEngine(configuration: config).evaluate(state, airspaces: [rmz]).first?.level == .caution)
    }

    @Test func ignoredAndInactiveAirspace() {
        var config = AirspaceAlertConfiguration()
        config.ignoredAirspaceIDs = ["EBAW-CTR"]
        #expect(AirspaceAlertEngine(configuration: config).evaluate(state, airspaces: [F.antwerpCTR]).isEmpty)
        config = AirspaceAlertConfiguration()
        config.inactiveAirspaceIDs = ["EBAW-CTR"]
        #expect(AirspaceAlertEngine(configuration: config).evaluate(state, airspaces: [F.antwerpCTR]).isEmpty)
    }

    @Test func activationCaveatsAndToggles() throws {
        let tra = area("EBTRA-S5", "TRA S5", .tra, .unclassified, center: F.ebaw.coordinate, activation: .init(kind: .aup))
        let a = try #require(AirspaceAlertEngine().evaluate(state, airspaces: [tra]).first)
        #expect(a.isRestrictive)
        #expect(a.level == .warning)
        #expect(a.activationUncertain)
        #expect(a.text == "Inside TRA S5 · GND – 4500 ft · exit in 3:00 · check activation (AUP/UUP)")
        #expect(a.speechText == "Inside airspace, TRA S5")

        var config = AirspaceAlertConfiguration()
        config.alertOnAUPActivation = false
        #expect(AirspaceAlertEngine(configuration: config).evaluate(state, airspaces: [tra]).isEmpty)
        config.activeAirspaceIDs = ["EBTRA-S5"]
        let active = try #require(AirspaceAlertEngine(configuration: config).evaluate(state, airspaces: [tra]).first)
        #expect(!active.activationUncertain)
        #expect(!active.text.contains("check activation"))

        let mil = area("EBBE-CTR", "BEAUVECHAIN CTR", .militaryCTR, .d, center: F.ebaw.coordinate,
                       activation: .init(kind: .militaryHours))
        #expect(AirspaceAlertEngine().evaluate(state, airspaces: [mil]).first?.text.hasSuffix("check activation (MIL ON/OFF)") == true)
        let scheduled = area("S", "GLIDING AREA", .glidingSector, .g, center: F.ebaw.coordinate,
                             activation: .init(kind: .scheduled, schedule: "SAT-SUN SR-SS"))
        #expect(AirspaceAlertEngine().evaluate(state, airspaces: [scheduled]).first?.text.hasSuffix("(SAT-SUN SR-SS)") == true)
        config = AirspaceAlertConfiguration()
        config.alertOnScheduledActivation = false
        config.alertOnUnknownActivation = false
        #expect(AirspaceAlertEngine(configuration: config).evaluate(state, airspaces: [scheduled]).isEmpty)
        let unknown = area("U", "UNKNOWN D", .danger, .unclassified, center: F.ebaw.coordinate, activation: .unknown)
        #expect(AirspaceAlertEngine(configuration: config).evaluate(state, airspaces: [unknown]).isEmpty)
    }

    @Test func configurationDecodesLeniently() throws {
        let json = #"{"alertClasses": ["C", "D"], "lateralBufferNM": "oops", "qnhHPa": 1020, "alertTypes": [1, 2]}"#
        let c = try JSONDecoder().decode(AirspaceAlertConfiguration.self, from: Data(json.utf8))
        #expect(c.alertClasses == [.c, .d])
        #expect(c.lateralBufferNM == 0.5)
        #expect(c.qnhHPa == 1020)
        #expect(c.alertTypes == AirspaceAlertConfiguration.defaultAlertTypes)
        let empty = try JSONDecoder().decode(AirspaceAlertConfiguration.self, from: Data("{}".utf8))
        #expect(empty == AirspaceAlertConfiguration())
        let round = try JSONDecoder().decode(AirspaceAlertConfiguration.self, from: JSONEncoder().encode(c))
        #expect(round == c)
    }
}

@Suite struct AirspaceAlertMonitorTests {
    let airspaces = [F.antwerpCTR]

    @Test func cautionNeedsToPersistAndIsAnnouncedOnce() throws {
        var monitor = AirspaceAlertMonitor()
        let caution = { (t: Double) in F.state(southOfCTR(6), gs: 120, trk: 0, t: t) }
        var u = monitor.update(caution(0), airspaces: airspaces)
        #expect(u.alerts.isEmpty && u.newAlerts.isEmpty)
        u = monitor.update(caution(1), airspaces: airspaces)
        #expect(u.alerts.isEmpty)
        u = monitor.update(caution(2), airspaces: airspaces)
        #expect(u.alerts.count == 1)
        #expect(u.newAlerts.map(\.level) == [.caution])
        #expect(u.highestLevel == .caution)
        u = monitor.update(caution(3), airspaces: airspaces)
        #expect(u.alerts.count == 1)
        #expect(u.newAlerts.isEmpty)

        // Escalation to warning is announced again.
        u = monitor.update(F.state(southOfCTR(3), gs: 120, trk: 0, t: 4), airspaces: airspaces)
        #expect(u.newAlerts.map(\.level) == [.warning])
        #expect(u.alerts.first?.isAcknowledged == false)

        monitor.acknowledge(alertID: "EBAW-CTR")
        #expect(monitor.alerts.first?.isAcknowledged == true)
        u = monitor.update(F.state(southOfCTR(2), gs: 120, trk: 0, t: 5), airspaces: airspaces)
        #expect(u.newAlerts.isEmpty)
        #expect(u.alerts.first?.isAcknowledged == true)
        // Now inside: same level, already acknowledged → silent.
        u = monitor.update(F.state(F.ebaw.coordinate, gs: 120, trk: 0, t: 6), airspaces: airspaces)
        #expect(u.newAlerts.isEmpty)
        #expect(u.alerts.first?.kind == .inside)

        // Left the area: kept for the 10 s clear delay, then cleared.
        let away = Coordinate(50.0, 3.0)
        u = monitor.update(F.state(away, gs: 120, trk: 180, t: 7), airspaces: airspaces)
        #expect(u.alerts.count == 1)
        #expect(u.clearedAlertIDs.isEmpty)
        u = monitor.update(F.state(away, gs: 120, trk: 180, t: 15.5), airspaces: airspaces)
        #expect(u.alerts.count == 1)
        u = monitor.update(F.state(away, gs: 120, trk: 180, t: 16), airspaces: airspaces)
        #expect(u.alerts.isEmpty)
        #expect(u.clearedAlertIDs == ["EBAW-CTR"])
        #expect(u.highestLevel == nil)
    }

    @Test func warningsShowImmediately() {
        var monitor = AirspaceAlertMonitor()
        let u = monitor.update(F.state(F.ebaw.coordinate, t: 0), airspaces: airspaces)
        #expect(u.alerts.count == 1)
        #expect(u.newAlerts.count == 1)
        #expect(u.highestLevel == .warning)
    }

    @Test func downgradeIsDelayedAndNotReannounced() {
        var monitor = AirspaceAlertMonitor()
        var u = monitor.update(F.state(southOfCTR(4), gs: 120, trk: 0, t: 0), airspaces: airspaces)
        #expect(u.alerts.first?.level == .warning)
        u = monitor.update(F.state(southOfCTR(6), gs: 120, trk: 0, t: 1), airspaces: airspaces)
        #expect(u.alerts.first?.level == .warning, "held during the downgrade delay")
        u = monitor.update(F.state(southOfCTR(6), gs: 120, trk: 0, t: 6), airspaces: airspaces)
        #expect(u.alerts.first?.level == .warning)
        u = monitor.update(F.state(southOfCTR(6), gs: 120, trk: 0, t: 11), airspaces: airspaces)
        #expect(u.alerts.first?.level == .caution)
        #expect(u.newAlerts.isEmpty)
        u = monitor.update(F.state(southOfCTR(4), gs: 120, trk: 0, t: 12), airspaces: airspaces)
        #expect(u.alerts.first?.level == .warning)
        #expect(u.newAlerts.isEmpty, "warning was already announced for this airspace")
    }

    @Test func briefDropoutDoesNotFlap() {
        var monitor = AirspaceAlertMonitor()
        _ = monitor.update(F.state(F.ebaw.coordinate, t: 0), airspaces: airspaces)
        var u = monitor.update(F.state(Coordinate(50.0, 3.0), t: 1), airspaces: airspaces)
        #expect(u.alerts.count == 1)
        u = monitor.update(F.state(F.ebaw.coordinate, t: 2), airspaces: airspaces)
        #expect(u.alerts.count == 1)
        #expect(u.newAlerts.isEmpty)
        #expect(u.clearedAlertIDs.isEmpty)
    }

    @Test func ignoreUnignoreAndReset() {
        var monitor = AirspaceAlertMonitor()
        _ = monitor.update(F.state(F.ebaw.coordinate, t: 0), airspaces: airspaces)
        monitor.ignore(airspaceID: "EBAW-CTR")
        #expect(monitor.alerts.isEmpty)
        var u = monitor.update(F.state(F.ebaw.coordinate, t: 1), airspaces: airspaces)
        #expect(u.alerts.isEmpty)
        monitor.unignore(airspaceID: "EBAW-CTR")
        u = monitor.update(F.state(F.ebaw.coordinate, t: 2), airspaces: airspaces)
        #expect(u.newAlerts.count == 1)
        monitor.acknowledgeAll()
        #expect(monitor.alerts.allSatisfy { $0.isAcknowledged })
        monitor.reset()
        #expect(monitor.alerts.isEmpty)
        u = monitor.update(F.state(F.ebaw.coordinate, t: 3), airspaces: airspaces)
        #expect(u.newAlerts.count == 1, "after a reset the alert is new again")
    }

    @Test func tunableDelays() {
        var monitor = AirspaceAlertMonitor(clearDelaySeconds: 0, downgradeDelaySeconds: 0, raiseDelaySeconds: 0)
        #expect(monitor.clearDelaySeconds == 0)
        var u = monitor.update(F.state(southOfCTR(6), gs: 120, trk: 0, t: 0), airspaces: airspaces)
        #expect(u.alerts.count == 1, "no raise delay")
        u = monitor.update(F.state(Coordinate(50.0, 3.0), t: 1), airspaces: airspaces)
        #expect(u.alerts.isEmpty)
        #expect(u.clearedAlertIDs == ["EBAW-CTR"])
        monitor.raiseDelaySeconds = 5
        #expect(monitor.raiseDelaySeconds == 5)
    }
}
