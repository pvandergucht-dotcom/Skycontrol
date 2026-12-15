// swift-tools-version: 6.0
//
// SkyKit — the platform-independent engine of the SkyControl EFB.
//
// Every module here builds with Foundation only, so the whole engine compiles
// and is unit-tested on Linux as well as on Apple platforms. The iOS app target
// (../../SkyControl) adds SwiftUI, MapKit, CoreLocation and friends on top.

import PackageDescription

let package = Package(
    name: "SkyKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SkyKit", targets: [
            "SkyCore", "SkyWeather", "SkyNotam", "SkyFormats", "SkyAircraft",
            "SkyPlanning", "SkyFlightPlan", "SkyNav", "SkyTraffic", "SkyData",
        ]),
    ],
    targets: [
        // Shared models, geodesy, units, time (AIRAC, sun), magnetic variation.
        .target(name: "SkyCore"),
        // METAR / TAF decoding, flight categories, winds aloft.
        .target(name: "SkyWeather", dependencies: ["SkyCore"]),
        // ICAO NOTAM parsing, decoding and route filtering.
        .target(name: "SkyNotam", dependencies: ["SkyCore"]),
        // OpenAir, GPX, KML, GeoJSON, Garmin FPL, openAIP JSON.
        .target(name: "SkyFormats", dependencies: ["SkyCore"]),
        // Weight & balance, take-off / landing performance, E6B.
        .target(name: "SkyAircraft", dependencies: ["SkyCore"]),
        // Route legs, wind triangle, PLOG, fuel, vertical profile, route briefing.
        .target(name: "SkyPlanning", dependencies: ["SkyCore"]),
        // ICAO FPL message generation and validation.
        .target(name: "SkyFlightPlan", dependencies: ["SkyCore"]),
        // In-flight navigation, airspace alerts, glide range, logbook detection, simulator.
        .target(name: "SkyNav", dependencies: ["SkyCore"]),
        // GDL90 and FLARM traffic receivers, traffic alerting.
        .target(name: "SkyTraffic", dependencies: ["SkyCore"]),
        // Data repository, spatial index, persistence, network clients, Belgian dataset.
        .target(
            name: "SkyData",
            dependencies: ["SkyCore", "SkyWeather", "SkyNotam", "SkyFormats"],
            resources: [.process("Resources")]
        ),

        .testTarget(name: "SkyCoreTests", dependencies: ["SkyCore"]),
        .testTarget(name: "SkyWeatherTests", dependencies: ["SkyWeather"]),
        .testTarget(name: "SkyNotamTests", dependencies: ["SkyNotam"]),
        .testTarget(name: "SkyFormatsTests", dependencies: ["SkyFormats"]),
        .testTarget(name: "SkyAircraftTests", dependencies: ["SkyAircraft"]),
        .testTarget(name: "SkyPlanningTests", dependencies: ["SkyPlanning"]),
        .testTarget(name: "SkyFlightPlanTests", dependencies: ["SkyFlightPlan"]),
        .testTarget(name: "SkyNavTests", dependencies: ["SkyNav"]),
        .testTarget(name: "SkyTrafficTests", dependencies: ["SkyTraffic"]),
        .testTarget(name: "SkyDataTests", dependencies: ["SkyData"]),
    ],
    swiftLanguageModes: [.v6]
)
