# SkyControl ✈️🇧🇪

**A VFR electronic flight bag for iPhone and iPad (iOS 27), built for pilots flying in and
around Belgium.** Plan on the chart, brief the route, fly with a moving map and airspace
warnings, and log the flight afterwards — the full SkyDemon-style workflow, with Belgian
airspace, aerodromes, weather sources and regulations treated as first-class citizens.

> ⚠️ **Not a primary means of navigation.** SkyControl is a planning and
> situational-awareness aid. Always check the official AIP Belgium & Luxembourg, NOTAMs,
> the AUP for TRA/TSA/military CTR activity, an official weather briefing and your aircraft's
> flight manual. The bundled Belgian dataset is **approximate** and is labelled as such in the
> app until you download current data.

## Highlights

* **Moving map** with airspace in ICAO-chart style, aerodromes (civil, military, ULM, glider),
  navaids, VRPs, obstacles, OpenStreetMap / OpenTopoMap / openAIP / satellite base layers,
  rain radar, METAR dots and graphical NOTAMs. Tap anywhere for **“What’s here?”** — every
  airspace stacked over that point with limits, class, frequencies and activation.
* **Rubber-band route planning**: tap, drag and insert points; per-leg altitudes with VFR
  semicircular suggestions; **auto-route around controlled airspace**.
* **PLOG / nav log** with winds aloft (Open-Meteo), TOC/TOD, EASA Part-NCO fuel plan, MSA,
  frequencies; **vertical profile** with terrain, obstacles and airspace; **route airspace
  briefing** and route checks (penetrations, semicircular rule, night, fuel, W&B).
* **Weather**: METAR/TAF with plain-language decoding, flight categories and NATO colour
  states (used at Belgian military aerodromes), runway wind components, personal minima.
* **NOTAMs**: ICAO parser with Q-code and abbreviation decoding, route-corridor filtering,
  NOTAM areas on the map and in the airspace alerts.
* **Aircraft**: profiles, weight & balance with envelope chart, take-off/landing performance
  (Safety Sense 7 factors), templates for common European types, checklists.
* **ICAO flight plan** builder and validator (FPL, DLA, CHG, CNL, ARR) with FIR-boundary EETs,
  ready to e-mail or share.
* **In flight**: instrument strip, automatic sequencing, direct-to, nearest aerodromes,
  glide range with wind, airspace / obstacle alerts with speech, traffic from ADS-B and FLARM
  receivers (GDL90 / NMEA), track recording, Live Activity on the Lock Screen and Dynamic
  Island, simulator mode.
* **After the flight**: automatic logbook (EASA columns, night time, landings), track replay,
  GPX/KML export.
* **Documents**: PDF library for VACs, plates and POHs with geo-referencing and own-ship
  position on the chart.
* **E6B tools**, UTC clock, AIRAC cycle, sunrise/sunset/civil twilight.
* Fully localised in **English, Nederlands, Français and Deutsch**.

See [docs/FEATURES.md](docs/FEATURES.md) for the complete feature matrix and
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how the code is organised.

## Getting started

Requirements: **Xcode 27** (iOS 27 SDK) on macOS.

```sh
git clone <this repo>
open SkyControl.xcodeproj
```

1. Select the **SkyControl** target → *Signing & Capabilities* → choose your team (and change
   the bundle identifier `be.skycontrol.efb` if needed; also for `SkyControlWidgets`).
2. Run on an iPhone or iPad (or the simulator — use the built-in simulator mode to “fly”).
3. Optional, in the app’s *Settings → Data sources*:
   * **openAIP API key** (free account at openaip.net) to download current airspace, aerodromes,
     navaids and reporting points for Belgium and its neighbours.
   * **autorouter account** for NOTAMs (or paste NOTAM text manually).

The project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen).
The generated project is committed; run `xcodegen generate` only after changing `project.yml`.

### Engine tests

The engine (`Packages/SkyKit`) is pure Swift and runs anywhere Swift runs:

```sh
cd Packages/SkyKit && swift test          # macOS / Linux with a Swift 6.2+ toolchain
scripts/swift-test.sh                     # Linux via the official swift:6.2 Docker image
scripts/swift-test.sh SkyWeather          # one module in isolation
```

## Data sources

| Data | Source | Notes |
|---|---|---|
| Aerodromes, airspace, navaids, VRPs, obstacles | [openAIP](https://www.openaip.net) (API key) | Bundled approximate Belgian seed set for offline demo |
| Airspace files | OpenAir / GeoJSON import | e.g. from your club or national sources |
| METAR / TAF | [aviationweather.gov](https://aviationweather.gov) Data API | No key needed |
| Winds & temperatures aloft, terrain elevation | [Open-Meteo](https://open-meteo.com) | No key needed |
| Rain radar | [RainViewer](https://www.rainviewer.com/api.html) | No key needed |
| NOTAMs | [autorouter](https://www.autorouter.aero) API or pasted ICAO text | Account needed for the API |
| Map tiles | Apple Maps, OpenStreetMap, OpenTopoMap, openAIP | Respect each tile server’s usage policy |

Official Belgian references linked from the app: skeyes (AIP, MET), KMI/IRM, FPS Mobility
(Belgian Civil Aviation Authority).

## Licence

Private project — all rights reserved unless a licence file says otherwise.
