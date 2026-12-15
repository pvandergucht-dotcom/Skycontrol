# SkyControl — feature specification

SkyControl is a VFR electronic flight bag (EFB) for iPhone and iPad (iOS 27),
built for pilots flying in and from **Belgium** (Brussels FIR, EBBU) and the
neighbouring countries. It covers the full SkyDemon-style workflow — plan,
brief, fly, debrief — with Belgian airspace, aerodromes, weather sources and
regulations as first-class citizens.

Every feature below maps to an engine module in `Packages/SkyKit` (pure Swift,
unit-tested on Linux and macOS) and/or a feature folder in the iOS app
(`SkyControl/Features`).

> ⚠️ SkyControl is a planning and situational-awareness aid. It does not replace
> the official AIP, NOTAMs, weather briefing or the aircraft flight manual.

## 1. Moving map and charts

| Feature | Engine | App |
|---|---|---|
| Full-screen moving map, north-up / track-up / heading-up | SkyCore | Map |
| Base layers: Apple standard / satellite / hybrid, OpenStreetMap, OpenTopoMap, openAIP aeronautical tiles (API key) | SkyData | Map |
| Vector aeronautical overlay: airspace by class/type in ICAO chart style, aerodromes by type, navaids, VRPs, obstacles, user waypoints | SkyCore, SkyData | Map |
| Airspace labels with vertical limits; declutter by altitude band ("hide airspace above FL 65") | SkyCore | Map |
| "What's here?" — tap anywhere to list every airspace stacked over that point with limits, class, frequencies and activation | SkyData | Map |
| Extended runway centre-lines near aerodromes | SkyNav | Map |
| Range rings, track-vector line (1/2/5/10 min), glide-range ring with wind | SkyNav | Map |
| Weather overlays: METAR flight-category dots, rain radar animation (RainViewer), wind barbs at altitude | SkyWeather, SkyData | Map |
| NOTAM overlays: circles/polygons of area NOTAMs, coloured by activity at the selected time | SkyNotam | Map |
| Night mode (red-shifted dark palette), auto from sunset | SkyCore (sun) | Settings |
| Measure tool (distance/bearing between two points) | SkyCore | Map |

## 2. Route planning

| Feature | Engine | App |
|---|---|---|
| Rubber-band planning: tap to add, drag a leg to insert a point, drag points to move, snap to aerodromes/navaids/VRPs | SkyCore (`Route.insertIntoNearestLeg`) | Map / Plan |
| Search: ICAO code, name (accent-insensitive: "Liege" ↔ "Liège"), navaid ident, VRP, coordinates in any notation | SkyData, SkyCore | Search |
| Per-leg altitude, VFR semicircular-level suggestion, transition altitude 4500 ft (Belgium) | SkyPlanning | Plan |
| Auto-route around controlled / restricted airspace at the planned altitude | SkyPlanning | Plan |
| Winds aloft applied automatically per leg (Open-Meteo pressure-level forecast) or manual wind | SkyWeather, SkyData | Plan |
| Navigation log (PLOG): TC, MC, variation, WCA, TH, MH, GS, distance, time, fuel, ETA, MSA, frequencies; TOC/TOD | SkyPlanning | PLOG |
| Fuel planning to EASA Part-NCO (taxi, trip, contingency, alternate, final reserve 30/45 min, extra) | SkyPlanning | Plan |
| Vertical profile: terrain, obstacles, airspace slabs, planned altitude with climb/descent; conflicts highlighted | SkyPlanning | Profile |
| Route airspace briefing: every airspace crossed or skimmed, entry/exit distance, vertical relation, clearance needed, frequencies, activation | SkyPlanning | Briefing |
| Radio frequencies along route, in order of use | SkyPlanning | Briefing |
| Route check: controlled/restricted penetrations, semicircular rule, below MSA, insufficient fuel, W&B out of limits, night arrival, PPR destinations | SkyPlanning | Plan |
| Sunrise/sunset/civil twilight at departure and destination; night (EASA) warnings | SkyCore | Plan |
| Alternates, reverse route, duplicate, route library | SkyCore, SkyData | Routes |
| Diversion planner (any point on route → candidate aerodromes with heading/time/fuel) | SkyPlanning | Fly |
| Import/export: GPX, KML, Garmin FPL, GeoJSON, CSV waypoints, ICAO route string | SkyFormats | Share |

## 3. Aircraft

| Feature | Engine | App |
|---|---|---|
| Aircraft profiles: registration, ICAO type, speeds, climb/cruise/descent performance, fuel system, equipment, colours | SkyCore | Aircraft |
| Template library of common types (C152, C172, PA-28, DR400, DA40, Tecnam, Aquila, Cirrus, ULM…) — typical values to be replaced with the POH | SkyAircraft | Aircraft |
| Weight & balance: stations, fuel tanks, envelope(s), ramp/take-off/landing/zero-fuel CG, chart with CG travel | SkyAircraft | W&B |
| Take-off and landing performance with UK CAA Safety Sense 7 factors (mass, altitude, temperature, surface, slope, wind, safety factor) against TORA/TODA/LDA | SkyAircraft | Performance |
| Crosswind/headwind per runway vs maximum demonstrated crosswind | SkyAircraft, SkyWeather | Airport |
| Checklists per aircraft (normal & emergency), interactive | SkyCore | Checklists |

## 4. Weather

| Feature | Engine | App |
|---|---|---|
| METAR and TAF for Belgian and nearby stations (aviationweather.gov), raw + plain-language decode | SkyWeather, SkyData | Weather |
| Flight category (VFR/MVFR/IFR/LIFR) and NATO colour state (BLU…RED, used by Belgian military aerodromes) | SkyWeather | Weather |
| Personal minima and VFR assessment per aerodrome and along the route (TAF timeline at ETA) | SkyWeather | Weather |
| Winds and temperatures aloft, freezing level | SkyWeather | Weather |
| Density altitude, pressure altitude, runway wind components from live METAR | SkyWeather, SkyCore | Airport |
| Rain radar (animated) | SkyData | Map |
| Links to official Belgian sources: skeyes MET (GAMET, LLSWC), KMI/IRM | — | Weather |

## 5. NOTAMs

| Feature | Engine | App |
|---|---|---|
| ICAO NOTAM parser (Q-line, items A–G) with Q-code and abbreviation decoding | SkyNotam | NOTAM |
| Route briefing: NOTAMs in a corridor around the route, filtered by altitude band and time window; aerodrome NOTAMs for departure/destination/alternates; FIR-wide NOTAMs | SkyNotam | NOTAM |
| Graphical NOTAMs (circles/polygons) on the map; temporary areas feed the airspace alerts | SkyNotam | Map |
| Sources: autorouter API (account), paste/import ICAO text | SkyData | Settings |
| Read/unread tracking | — | NOTAM |

## 6. Flight plan filing

| Feature | Engine | App |
|---|---|---|
| ICAO FPL (Doc 4444) builder from route + aircraft: items 7–19, EET, FIR-boundary EETs, DOF, REG, item 19 | SkyFlightPlan | FPL |
| Validation with explanations (ZZZZ rules, equipment consistency, endurance ≥ EET…) | SkyFlightPlan | FPL |
| DLA / CHG / CNL / ARR messages | SkyFlightPlan | FPL |
| File by e-mail / share sheet to Brussels ARO or a filing service; copy AFTN text | SkyFlightPlan | FPL |

## 7. In flight

| Feature | Engine | App |
|---|---|---|
| Instrument strip: GS, TRK, ALT, VS, next waypoint, DTK, BRG, DIST, ETE, ETA, XTK, fuel remaining | SkyNav | Fly |
| Automatic waypoint sequencing, skip/back, direct-to (any object or map point), rejoin route | SkyNav | Fly |
| Airspace alerts: inside / approaching (look-ahead time) / vertical proximity; acknowledge, "cleared into"; MIL ON/OFF awareness; spoken alerts | SkyNav | Fly |
| Obstacle and terrain proximity alerts | SkyNav | Fly |
| Nearest aerodromes with bearing/distance/ETE, runway & frequency, glide-reachable flag; one-tap divert | SkyNav | Fly |
| Radio assistant: frequency of the unit you are in or about to enter, nearest aerodrome, Brussels Information, 121.5 | SkyNav | Fly |
| Traffic from ADS-B / FLARM receivers (GDL90 over Wi-Fi: SkyEcho, Stratux, PilotAware-compatible; FLARM NMEA) with CPA-based alerts and clock-position call-outs | SkyTraffic | Fly |
| External GPS/AHRS via GDL90 (ownship, attitude) | SkyTraffic | Fly |
| Track recording, flight-phase detection (take-off/landing/touch-and-go), screen kept awake | SkyNav | Fly |
| Live Activity / Dynamic Island: next waypoint, ETA, distance | — | Fly |
| Georeferenced plates/VACs with own-ship position | SkyCore | Documents |
| Simulator mode (fly the route with wind, speed-up, pause) for practice and demos | SkyNav | Fly |

## 8. After the flight

| Feature | Engine | App |
|---|---|---|
| Automatic logbook entries (EASA columns: block/flight time, night time, day/night landings) | SkyNav, SkyCore | Logbook |
| Logbook totals, CSV export | SkyData | Logbook |
| Track replay with altitude/speed graph; GPX/KML export | SkyFormats | Logbook |

## 9. Documents and tools

| Feature | Engine | App |
|---|---|---|
| Document library (PDF): VACs, plates, POH, checklists; link to aerodrome/aircraft; geo-reference pages | SkyCore | Documents |
| E6B: wind triangle, TAS, density altitude, crosswind, time/speed/distance, fuel, unit conversions, cloud base, 1-in-60, turn radius, descent planning | SkyAircraft, SkyCore | Tools |
| UTC clock and timers | — | Tools |
| AIRAC cycle display and data freshness | SkyCore | Settings |
| Briefing pack PDF: route, PLOG, fuel, W&B, weather, NOTAMs, airspace briefing, sun times | SkyPlanning | Briefing |

## 10. Belgium first

* Bundled seed dataset of Belgian aerodromes (civil, military, ULM, glider), navaids and
  approximate airspace for planning and demos; full, current data via openAIP download.
  The seed set is clearly labelled **approximate — not for navigation** until real data is loaded.
* Brussels FIR conventions: transition altitude 4500 ft, Brussels Information FIS, Belgian
  military CTRs with MIL ON/OFF, TRA/TSA activated through the AUP.
* Official links: skeyes eAIP (AD 2 / VAC), skeyes MET, KMI/IRM, FPS Mobility (DGLV/DGTA).
* App fully localised in **English, Nederlands, Français and Deutsch**.
* Units default to European VFR practice (NM, kt, ft, hPa, °C, litres, kg) with km/h and metres
  available for ULM pilots.

## 11. Data, sync and privacy

* All user data (aircraft, routes, logbook, waypoints, checklists, documents) stored locally as
  JSON in Application Support; optional iCloud Drive folder sync.
* No account required. API keys (openAIP, autorouter) are stored in the Keychain.
* Network sources are optional; the app works offline with cached data.
