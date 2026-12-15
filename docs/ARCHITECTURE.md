# SkyControl architecture

```
Skycontrol/
├── Packages/SkyKit/            Platform-independent engine (Swift 6, Foundation only, tested on Linux + macOS)
│   ├── Sources/SkyCore         Shared models, geodesy, units, AIRAC, sun, atmosphere, magnetic variation
│   ├── Sources/SkyWeather      METAR/TAF, flight categories, runway winds, winds aloft
│   ├── Sources/SkyNotam        NOTAM parsing, decoding, route filtering, NOTAM areas
│   ├── Sources/SkyFormats      OpenAir, GPX, KML, Garmin FPL, GeoJSON, openAIP, CSV, ICAO route strings
│   ├── Sources/SkyAircraft     Weight & balance, runway performance, E6B, aircraft & checklist templates
│   ├── Sources/SkyPlanning     Nav log, fuel, cruising levels, vertical profile, airspace briefing, auto-routing, briefing pack
│   ├── Sources/SkyFlightPlan   ICAO FPL / ATS messages, validation, filing payloads
│   ├── Sources/SkyNav          In-flight navigation, airspace & obstacle alerts, glide range, nearest, logbook detection, simulator
│   ├── Sources/SkyTraffic      GDL90, FLARM/NMEA, traffic picture and CPA alerts
│   └── Sources/SkyData         Repository & spatial index, persistence, network services, bundled Belgian data
├── SkyControl/                 iOS 27 app (SwiftUI + MapKit + CoreLocation + Network + ActivityKit)
│   ├── App/                    @main app, AppModel (composition root), RootView
│   ├── Core/                   Controllers (observable state), platform services, design system, extensions
│   ├── Features/<Feature>/     One folder per feature (Map, Plan, NavLog, Profile, Briefing, Weather, …)
│   └── Resources/              Asset catalog, Localizable.xcstrings (en, nl, fr, de)
├── SkyControlWidgets/          Widget extension: flight Live Activity / Dynamic Island
├── Shared/                     Code compiled into both the app and the widget extension (ActivityAttributes)
├── SkyControlTests/            App-level unit tests
├── Config/                     Info.plists and entitlements
├── project.yml                 XcodeGen spec (the generated SkyControl.xcodeproj is committed)
└── scripts/                    swift-test.sh (engine tests in Docker), data generators, asset generators
```

## Principles

1. **Logic lives in SkyKit.** Anything that can be expressed without Apple UI frameworks —
   maths, parsing, rules, planning, alerting — is in the engine and has unit tests. The app
   is a thin, reactive shell around it.
2. **Value types in, value types out.** Engine APIs take and return `Sendable` structs. The app
   holds them in `@Observable` controllers and recomputes derived values when inputs change.
3. **One composition root.** `AppModel` creates every controller and service once and is
   injected with `.environment(appModel)`. Views read controllers from it; they never create
   services themselves.
4. **Main actor by default.** The app target is built with `SWIFT_DEFAULT_ACTOR_ISOLATION =
   MainActor` and approachable concurrency. Heavy work (nav log, profile, auto-routing,
   parsing large downloads) runs off the main actor via `Task.detached` / `@concurrent`
   helpers and comes back with the result.
5. **Offline first.** Everything works with cached data. Network services (aviationweather.gov,
   Open-Meteo, openAIP, RainViewer, autorouter) are optional and fail soft with a message.
6. **Honest data.** The bundled Belgian dataset is approximate and is labelled as such in the
   UI until real data (openAIP download or user import) is loaded.

## Controllers (`SkyControl/Core/Controllers`)

| Controller | Owns | Main inputs → outputs |
|---|---|---|
| `SettingsController` | `AppSettings` (units, map, alerts, minima, data sources, devices) | persisted JSON in Application Support |
| `DataController` | aviation repository (seed + openAIP + imports + NOTAM areas), region info, data freshness | downloads → `AviationRepository` snapshot |
| `LibraryController` | aircraft, routes, logbook, tracks, user waypoints, checklists, documents | `UserDataStore` (JSON files) |
| `PlanningController` | the active route and aircraft, departure time, wind source | → nav log, fuel plan, vertical profile, airspace briefing, route check, daylight |
| `WeatherController` | METAR/TAF cache, winds-aloft forecast, radar frames | aviationweather.gov, Open-Meteo, RainViewer |
| `NotamController` | NOTAM list, read state, route briefing | autorouter / pasted text → SkyNotam |
| `FlightController` | live position, navigation engine, alerts, recorder, phase detector, simulator, fuel state | CoreLocation / external GPS / simulator → SkyNav |
| `TrafficController` | GDL90/FLARM connections, traffic picture, traffic alerts, AHRS | Network.framework sockets → SkyTraffic |
| `AudioController` | spoken alerts | AVSpeechSynthesizer |
| `LiveActivityController` | the in-flight Live Activity | ActivityKit |

## Map

`AviationMapView` wraps `MKMapView` (`UIViewRepresentable`) because the EFB needs tile
overlays (OpenStreetMap / OpenTopoMap / openAIP / rain radar), thousands of styled polygons,
draggable route points and custom own-ship rendering. Overlays and annotations are diffed
by id so pans and live updates stay smooth. Airspace styling follows ICAO chart
conventions (class C/D solid blue, E dashed, CTR/MCTR blue/magenta, restricted/danger/
prohibited red hatching, TMZ/RMZ grey dashed, NOTAM areas orange).

## Platform services (`SkyControl/Core/Services`)

* **Location** — `CLLocationUpdate.liveUpdates(.airborne)` and `CLServiceSession` (no delegates),
  background location while a flight is active.
* **Traffic devices** — `NWListener` on UDP 4000 (GDL90: SkyEcho, Stratux, PilotAware-compatible)
  and an optional TCP NMEA/FLARM client (host/port in Settings). iOS asks for Local Network
  permission; receiving UDP broadcasts may require Apple's multicast networking entitlement
  (`com.apple.developer.networking.multicast`) for some devices.
* **Keychain** — API keys (openAIP, autorouter).
* **Speech** — `AVSpeechSynthesizer` with a ducking `.playback` audio session for alerts.
* **Live Activities** — `ActivityKit` (`Shared/FlightActivityAttributes.swift`).
* **Screen** — idle timer disabled while flying.

## Localisation

All user-facing strings go through String Catalogs (`Localizable.xcstrings`) with English as the
development language and Dutch, French and German translations. Aviation abbreviations (METAR,
QNH, CTR, VRP, …) are not translated.

## Testing

* `scripts/swift-test.sh` — builds and tests the engine in the official Swift Docker image (Linux).
* On a Mac: `swift test` in `Packages/SkyKit`, or the SkyControl scheme's Test action in Xcode,
  which runs the app tests plus every SkyKit test target.
