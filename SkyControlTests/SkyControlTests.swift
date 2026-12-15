import CoreLocation
import Foundation
import SkyCore
import Testing
@testable import SkyControl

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

// MARK: - Location conversion

@Suite("PositionFix from CLLocation")
struct PositionFixConversionTests {
    private let timestamp = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func convertsUnits() throws {
        let location = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 50.9, longitude: 4.48),
                                  altitude: 304.8, horizontalAccuracy: 5, verticalAccuracy: 8,
                                  course: 90, speed: 51.444, timestamp: timestamp)
        let fix = PositionFix(location: location)
        let altitude = try #require(fix.altitudeFt)
        let speed = try #require(fix.groundSpeedKt)
        #expect(abs(altitude - 1000) < 0.5)
        #expect(abs(speed - 100) < 0.1)
        #expect(fix.trackTrue == 90)
        #expect(fix.horizontalAccuracyM == 5)
        #expect(fix.source == .internalGPS)
        #expect(fix.timestamp == timestamp)
        #expect(abs(fix.coordinate.latitude - 50.9) < 1e-9)
        #expect(fix.hasValidPosition)
    }

    @Test func invalidValuesBecomeNil() {
        let location = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 50.9, longitude: 4.48),
                                  altitude: 120, horizontalAccuracy: 5, verticalAccuracy: -1,
                                  course: -1, speed: -1, timestamp: timestamp)
        let fix = PositionFix(location: location, source: .externalGPS)
        #expect(fix.altitudeFt == nil)
        #expect(fix.verticalAccuracyM == nil)
        #expect(fix.groundSpeedKt == nil)
        #expect(fix.trackTrue == nil)
        #expect(fix.source == .externalGPS)
    }

    @Test func verticalSpeedEstimator() {
        var estimator = VerticalSpeedEstimator()
        let start = Date(timeIntervalSince1970: 0)
        #expect(estimator.update(altitudeFt: 1000, at: start) == nil)
        #expect(estimator.update(altitudeFt: 1010, at: start.addingTimeInterval(1)) == 600)
        #expect(estimator.update(altitudeFt: 1020, at: start.addingTimeInterval(2)) == 600)
        // A gap longer than the maximum interval resets the estimate.
        #expect(estimator.update(altitudeFt: 1500, at: start.addingTimeInterval(60)) == nil)
    }
}

// MARK: - Palette

@Suite("Palette")
@MainActor
struct PaletteTests {
    @Test func everyTypeAndClassHasAStyle() {
        for type in AirspaceType.allCases {
            for airspaceClass in AirspaceClass.allCases {
                let style = Palette.airspaceStyle(type: type, airspaceClass: airspaceClass)
                #expect(style.lineWidth > 0, "\(type) \(airspaceClass)")
                let night = Palette.airspaceStyle(type: type, airspaceClass: airspaceClass, night: true)
                #expect(night.lineWidth == style.lineWidth)
                let highlighted = Palette.airspaceStyle(type: type, airspaceClass: airspaceClass, highlighted: true)
                #expect(highlighted.isVisible)
                #expect(highlighted.lineWidth > style.lineWidth)
            }
        }
    }

    @Test func classGControlledTypesAreHidden() {
        #expect(!Palette.airspaceStyle(type: .ctr, airspaceClass: .g).isVisible)
        #expect(!Palette.airspaceStyle(type: .tma, airspaceClass: .g).isVisible)
        #expect(Palette.airspaceStyle(type: .ctr, airspaceClass: .d).isVisible)
    }

    @Test func restrictedAreasAreHatched() {
        for type in [AirspaceType.restricted, .danger, .prohibited] {
            #expect(Palette.airspaceStyle(type: type, airspaceClass: .unclassified).hatched, "\(type)")
        }
        #expect(!Palette.airspaceStyle(type: .ctr, airspaceClass: .d).hatched)
    }
}

// MARK: - Map and shell models

@Suite("Map models")
@MainActor
struct MapModelTests {
    @Test func trafficRelativeAltitudeLabel() {
        let coordinate = Coordinate(latitude: 50.9, longitude: 4.4)
        #expect(MapTrafficTarget(id: "a", coordinate: coordinate, relativeAltitudeFt: 300).relativeAltitudeLabel == "+03")
        #expect(MapTrafficTarget(id: "b", coordinate: coordinate, relativeAltitudeFt: -1200).relativeAltitudeLabel == "-12")
        #expect(MapTrafficTarget(id: "c", coordinate: coordinate).relativeAltitudeLabel == nil)
    }

    @Test func airspaceStackLanes() {
        let ring = Geodesy.circle(center: Coordinate(latitude: 50.9, longitude: 4.4), radiusNM: 5)
        let ctr = Airspace(id: "ctr", name: "CTR", type: .ctr, airspaceClass: .d,
                           lower: .ground, upper: .feetMSL(2500), polygons: [ring])
        let tma = Airspace(id: "tma", name: "TMA", type: .tma, airspaceClass: .c,
                           lower: .feetMSL(2500), upper: .flightLevel(55), polygons: [ring])
        let danger = Airspace(id: "d", name: "D", type: .danger, airspaceClass: .unclassified,
                              lower: .ground, upper: .feetMSL(1500), polygons: [ring])

        let stacked = AirspaceStackLayout(airspaces: [tma, ctr])
        #expect(stacked.laneCount == 1)
        #expect(stacked.slabs.map(\.id) == ["ctr", "tma"])

        let overlapping = AirspaceStackLayout(airspaces: [ctr, tma, danger])
        #expect(overlapping.laneCount == 2)
        #expect(overlapping.fraction(forAltitudeFt: 0) == 0)
        #expect(overlapping.fraction(forAltitudeFt: overlapping.topFt) == 1)
        #expect(overlapping.topFt >= 5500)
    }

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

    @Test func liveActivityTexts() {
        var state = FlightActivityAttributes.ContentState.preview
        state.bearingMagnetic = 0
        #expect(state.bearingText == "360°")
        state.bearingMagnetic = 45.4
        #expect(state.bearingText == "045°")
        state.distanceNM = 9.94
        #expect(state.distanceText == "9.9")
        state.distanceNM = 12.4
        #expect(state.distanceText == "12")
        state.eteSeconds = 3900
        #expect(state.eteText == "1:05")
        state.eteSeconds = 420
        #expect(state.eteText == "7 min")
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
