# Controllers — the app's logic layer

The SwiftUI layer never calls the SkyKit engine directly. It talks to a small set of
`@Observable` **controllers** owned by `AppModel`. Controllers turn engine results into
UI-ready state, run heavy work off the main thread, persist what the pilot creates, and
take their inputs from the platform through injected closures.

```
SwiftUI views ──read──▶ AppModel ──owns──▶ controllers ──use──▶ SkyKit engine
      ▲                    │                    ▲
      └── @Environment ────┘   wires services ──┘ (closures: location fixes, speech,
                                                   keychain secrets, device bytes…)
```

## Rules for every controller

1. **Location and portability.** Each controller lives in `SkyControl/Controllers/<Name>/`.
   Its files import only `Foundation`, `Observation` and SkyKit modules — never SwiftUI,
   UIKit, MapKit, CoreLocation, AVFoundation, ActivityKit, Network or Security. That keeps
   the whole logic layer compiling and testable on Linux with
   `APP_CORE_SCOPE="<Name>" scripts/app-core-check.sh` (Swift 5 mode, MainActor default
   isolation, approachable concurrency, member import visibility — exactly like the app
   target). Platform services stay in `Core/Services/` and are connected by `AppModel`.
2. **Shape.** `@Observable final class <Name>Controller` (MainActor by default). State the
   UI reads is `private(set) var`; inputs the UI edits are plain `var` with `didSet`
   hooks where recomputation is needed. Long operations are `async` methods; loading and
   error state are exposed as properties (`isLoading`, `lastError: String?` with a
   user-readable, localised message).
3. **Dependencies are injected**, never reached for: a controller declares a
   `nonisolated struct <Name>Dependencies` (or closures/protocols in its initialiser) for
   everything it needs from other controllers or platform services (lookups, secrets,
   "now", persistence, speech). `AppModel` wires them; tests pass fakes. Controllers do not
   hold references to each other unless this document says so.
4. **Settings.** Every controller that depends on preferences has
   `func apply(_ settings: AppSettings)`; `AppModel` calls it at start-up and whenever the
   settings change (`settingsChanged(from:to:)`).
5. **Concurrency.** Engine types are Sendable value types. Heavy work (nav log, vertical
   profile, auto-routing, repository queries over large areas, parsing large files) runs off
   the main actor: copy the inputs, compute in a `@concurrent` `nonisolated static func` or
   `Task.detached`, then assign the result back on the main actor. Recomputation triggered
   by edits is debounced (≈150–300 ms) and cancels the previous task; results that arrive
   for stale inputs are dropped (compare a generation counter). Value types declared in the
   app that cross isolation boundaries must be `nonisolated struct/enum` (nested types need
   their own `nonisolated`).
6. **Time.** Inject `now: () -> Date` so tests are deterministic. Never call `Date()` deep
   in logic.
7. **Strings.** User-visible text uses `String(localized:)` (the Linux harness provides a
   stand-in). Units go through `DisplayFormatter` (`Core/Extensions/Formatting.swift`).
8. **Tests.** `SkyControlTests/<Name>ControllerTests.swift` (file name must start with the
   controller folder name so the scoped harness picks it up), Swift Testing, `@MainActor`
   suites, fakes for every dependency, no network, temp directories for persistence.
9. **Naming.** No type may share a name with an engine type (the app imports every
   module). Prefix app-side helper types with the controller's domain (`Planning…`,
   `Flight…`, `Weather…`).

Shared app models that controllers may use (all portable): `AppSettings` and its
sections (`Core/Settings/AppSettings.swift`), `DisplayFormatter`, `AlertSeverity`,
`NearestAirport`, `SearchResult` (`Core/Models/SearchModels.swift`), and the map models
`MapContent`, `MapSelection`, `MapTrafficTarget`, `MapWeatherDot`, `MapFlightCategory`,
`MapMeasureLine` (`Features/Map/MapModels.swift`).

## The controllers

### DataController (`Controllers/Data/`)
Owns the aviation database built by SkyData: bundled Belgian seed, openAIP download
layers, user-imported airspace files (OpenAir/GeoJSON) and NOTAM-derived areas.
- Loads the seed and persisted layers at start; exposes the current repository, region
  info (FIR, transition altitude, FIS frequencies, links, rules) and per-layer freshness
  (download date, AIRAC cycle, "outdated").
- openAIP sync for the configured countries with progress; API key from an injected
  closure (Keychain lives in the app).
- Queries for the map and features: everything in a bounding box (filtered by
  `MapSettings`), lookups by id/ICAO/ident, airspaces at a point (optionally at an
  altitude), nearest aerodromes (→ `[NearestAirport]`), unified search (→ `[SearchResult]`,
  diacritic-insensitive, exact ident first), snapping a coordinate to the nearest
  aerodrome/navaid/VRP/user waypoint within a radius (→ `RouteWaypoint`).
- Elevation provider (Open-Meteo grid cache) and obstacle lists for planning and alerts.

### LibraryController (`Controllers/Library/`)
The pilot's own data, persisted through SkyData's `UserDataStore`: routes, aircraft
profiles (seeded from SkyAircraft templates on first launch), logbook, recorded tracks,
user waypoints, checklists, documents (files copied into the app container plus
`DocumentRecord` metadata, plate georeferencing).
- Import of any supported file (GPX, KML, Garmin FPL, GeoJSON, CSV, OpenAir, route
  strings, PDFs/images) → a reviewable `LibraryImportResult`, then commit.
- Export: route as GPX/KML/FPL/GeoJSON/CSV/ICAO route string, track as GPX/KML,
  logbook as CSV (EASA columns), full backup/restore as one JSON file.
- Logbook totals and per-type statistics.

### WeatherController (`Controllers/Weather/`)
- METAR/TAF for requested stations (airports in view, along the route, favourites) with
  automatic refresh and caching; decoded reports; flight category per station →
  `[MapWeatherDot]`; personal-minima assessment (`PersonalMinima` from settings).
- Winds and temperatures aloft along the active route (Open-Meteo) → a `WindProvider`
  for planning; a table of winds at levels for display.
- Rain radar frames (RainViewer): frame list, current frame, tile template for the map,
  animation index.
- SIGMETs as map areas with validity.

### NotamController (`Controllers/Notams/`)
- Source per settings (none / autorouter with credentials from injected closures /
  manual paste), fetch for the Brussels FIR and route aerodromes, decode with SkyNotam.
- Filter by route corridor (`notamCorridorHalfWidthNM`), altitude band and time window,
  group by aerodrome/en-route, mark read/hidden (persisted), NOTAM areas for the map
  (`[Airspace]`), briefing text fragment.

### PlanningController (`Controllers/Planning/`)
The active flight being planned (replaces `AppModel.draftRoute` and the placeholder route
editing helpers).
- Route editing: append, insert into leg, move, remove, reorder, reverse, clear, per-leg
  altitude, cruise altitude, alternates, departure time, selected aircraft, fuel on board,
  W&B load sheet, persons on board. Snapping through an injected closure. Undo/redo.
- Derived results recomputed (debounced, off-main) when any input changes: nav log,
  fuel plan, weight & balance report, take-off/landing performance at departure and
  destination (wind from the latest METAR when available), vertical profile (terrain,
  obstacles, airspace slabs), route airspace briefing and frequencies, daylight,
  route checks (aggregated findings with severity), cruising-level advice.
- Auto-route around airspace; diversion candidates.
- ICAO flight plan: build from the plan, edit fields, validate, message text, filing
  payload (share/e-mail).
- Briefing pack HTML (with weather/NOTAM fragments from injected closures).
- Exposes the active route, alternates and active-leg info for the map.

### FlightController (`Controllers/Flight/`)
In-flight brain, fed with `PositionFix` values by `AppModel`.
- Navigation engine (active route from planning, direct-to, rejoin, manual sequencing),
  instrument values for the Fly-mode strip and a portable state the app maps to the Live
  Activity.
- Airspace alerts (look-ahead, hysteresis, acknowledgement), obstacle/terrain alerts,
  glide range ring, nearest aerodromes, radio advisor (frequency suggestions).
- Flight phase detection → automatic logbook entry and track recording (saved through
  injected closures), breadcrumbs.
- Simulator / replay producing fixes (deterministic, time-driven).
- Speech and haptic requests through injected closures with priorities.

### TrafficController (`Controllers/Traffic/`)
- Ingests GDL90 datagrams and FLARM/NMEA byte streams (forwarded by `AppModel` from
  `DeviceLinkService`), decodes with SkyTraffic.
- Ownship position from the device → injected closure (the app feeds it to
  `LocationService.ingestExternal`); device status (name, GPS valid, AHRS).
- Traffic picture with expiry, threat sorting, CPA alerting with hysteresis, speech text,
  map targets (`[MapTrafficTarget]`), simulated traffic for the simulator.

## Wiring in AppModel

`AppModel` creates the controllers in `init`, passes dependencies as closures that read
other controllers or services, calls `apply(settings)` on change, forwards location fixes
to `flight.ingest(_:)`, device bytes to `traffic`, and composes `mapContent` from
controller state (through a portable `MapContentBuilder` in `Features/Map/` so the
composition is compiled and tested on Linux too).
