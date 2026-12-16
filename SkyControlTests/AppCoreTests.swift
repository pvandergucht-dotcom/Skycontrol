import Foundation
import SkyCore
import Testing
@testable import SkyControl

// Tests in this file use only Foundation and SkyKit, so they also run on Linux via
// scripts/app-core-check.sh. Keep CoreLocation/MapKit/SwiftUI tests in SkyControlTests.swift.

// MARK: - Settings

@Suite("AppSettings decoding")
struct AppSettingsDecodingTests {
    @Test func emptyObjectDecodesToDefaults() {
        let settings = AppSettings.decodeOrDefault(Data("{}".utf8))
        #expect(settings == AppSettings.defaults)
    }

    @Test func unreadableDataFallsBackToDefaults() {
        #expect(AppSettings.decodeOrDefault(Data("not json".utf8)) == AppSettings.defaults)
        #expect(AppSettings.decodeOrDefault(Data()) == AppSettings.defaults)
    }

    @Test func invalidValuesFallBackPerField() {
        let json = """
        {
          "map": {
            "baseLayer": "someFutureLayer",
            "labelScale": 5,
            "trackVectorMinutes": 3,
            "showObstacles": false,
            "hiddenAirspaceTypes": ["R", "NOT-A-TYPE"]
          },
          "simulator": { "speedUpFactor": 100 },
          "alerts": { "spokenAlerts": "yes please" },
          "units": { "altitude": "furlongs" }
        }
        """
        let settings = AppSettings.decodeOrDefault(Data(json.utf8))
        let defaults = AppSettings.defaults
        #expect(settings.map.baseLayer == defaults.map.baseLayer)
        #expect(settings.map.labelScale == 1.6)
        #expect(settings.map.trackVectorMinutes == defaults.map.trackVectorMinutes)
        #expect(settings.map.showObstacles == false)
        #expect(settings.map.hiddenAirspaceTypes == [.restricted])
        #expect(settings.simulator.speedUpFactor == 16)
        #expect(settings.alerts.spokenAlerts == defaults.alerts.spokenAlerts)
        #expect(settings.units.altitude == defaults.units.altitude)
        #expect(settings.planning == defaults.planning)
    }

    @Test func roundTripKeepsEveryChange() throws {
        var settings = AppSettings()
        settings.map.baseLayer = .openTopoMap
        settings.map.orientation = .trackUp
        settings.map.hiddenAirspaceTypes = [.fir, .uir, .glidingSector]
        settings.alerts.lateralBufferNM = 1.0
        settings.planning.tasOverrideKt = 105
        settings.devices.gdl90Port = 4001
        settings.pilot.homeBaseICAO = "EBAW"
        settings.flags.disclaimerAccepted = true

        let data = try JSONEncoder().encode(settings)
        let decoded = AppSettings.decodeOrDefault(data)
        #expect(decoded == settings)
    }
}

// MARK: - Formatting

@Suite("DisplayFormatter")
struct DisplayFormatterTests {
    let formatter = DisplayFormatter()

    @Test func utcTimeUsesAviationNotation() {
        let date = Date(timeIntervalSince1970: 14 * 3600 + 5 * 60)
        #expect(formatter.utcTime(date) == "14:05Z")
        #expect(formatter.utcTime(Date(timeIntervalSince1970: 0)) == "00:00Z")
        #expect(formatter.utcTime(nil) == "—")
    }

    @Test func altitudesAboveTransitionBecomeFlightLevels() {
        #expect(formatter.altitudeOrFlightLevel(ft: 5500) == "FL055")
        #expect(formatter.altitudeOrFlightLevel(ft: 3500) == "3500 ft")
        #expect(formatter.altitudeOrFlightLevel(ft: 4500) == "4500 ft")
        #expect(formatter.altitudeOrFlightLevel(ft: nil) == "—")
        #expect(formatter.flightLevel(forAltitudeFt: 6500) == 65)
    }

    @Test func verticalLimits() {
        #expect(formatter.verticalLimit(.ground) == "GND")
        #expect(formatter.verticalLimit(.flightLevel(65)) == "FL065")
        #expect(formatter.verticalLimit(.feetMSL(2500)) == "2500 ft")
        #expect(formatter.verticalLimit(.feetAGL(2000)) == "2000 ft AGL")
        #expect(formatter.verticalLimit(.unlimited) == "UNL")
    }

    @Test func headingsUseThreeDigitsAndNorthIs360() {
        #expect(formatter.heading(45) == "045°")
        #expect(formatter.heading(0) == "360°")
        #expect(formatter.headingParts(0).value == "360")
        #expect(formatter.headingParts(nil) == ValueWithUnit.placeholder)
    }

    @Test func signedVerticalSpeed() {
        #expect(formatter.verticalSpeed(fpm: 500).hasPrefix("+"))
        #expect(formatter.verticalSpeed(fpm: -300).hasPrefix("-"))
        #expect(!formatter.verticalSpeed(fpm: 0).hasPrefix("+"))
    }

    @Test func durations() {
        #expect(formatter.durationParts(seconds: 3900) == ValueWithUnit(value: "1:05", unit: "h"))
        #expect(formatter.durationParts(seconds: 420) == ValueWithUnit(value: "7", unit: "min"))
        #expect(formatter.duration(seconds: -1) == "—")
    }

    @Test func relativeTimes() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(formatter.relative(now.addingTimeInterval(10), now: now) == "now")
        #expect(formatter.relative(now.addingTimeInterval(300), now: now) == "in 5 min")
        #expect(formatter.relative(now.addingTimeInterval(-300), now: now) == "5 min ago")
        #expect(formatter.relative(now.addingTimeInterval(3900), now: now) == "in 1 h 05 min")
    }
}

// MARK: - Router and sample data

@Suite("App shell models")
@MainActor
struct AppShellModelTests {
    @Test func routerSelectionAndCamera() {
        let router = AppRouter()
        router.select(.airport(id: "EBAW"))
        #expect(router.panel == .airport(id: "EBAW"))
        router.sheet = .search
        router.select(.navaid(id: "BUB"))
        #expect(router.sheet == nil)
        #expect(router.panel == .navaid(id: "BUB"))

        router.highlightedAirspaceIDs = ["x"]
        router.dismissPanel()
        #expect(router.panel == nil)
        #expect(router.highlightedAirspaceIDs.isEmpty)

        router.sendCamera(.ownship)
        #expect(router.followOwnship)
        router.userMovedMap()
        #expect(!router.followOwnship)

        router.openLibrary(.weather)
        #expect(router.sheet == .library)
        #expect(router.libraryPath == [.weather])
    }

    @Test func sampleDataIsMarkedAsApproximate() {
        let database = SampleAviationData.database
        #expect(!database.airports.isEmpty)
        #expect(database.airports.allSatisfy { $0.source == SampleAviationData.source })
        #expect(database.airspaces.allSatisfy { $0.source == SampleAviationData.source })
        #expect(database.airspaces.allSatisfy { airspace in airspace.polygons.allSatisfy { ring in ring.first == ring.last } })
        #expect(SampleAviationData.sampleRoute.waypoints.count == 3)
    }
}
