#!/usr/bin/env python3
"""Build the bundled Belgian seed dataset for SkyControl.

Writes Packages/SkyKit/Sources/SkyData/Resources/belgium.json — a JSON encoding of
SkyCore's `AviationDatabase` exactly as Swift's synthesized `Codable` expects
(keys = Swift property names, enums as raw values, optionals omitted when unknown).

    python3 scripts/data/build_belgium_seed.py            # write the file
    python3 scripts/data/build_belgium_seed.py --check    # fail if the file is stale

Python 3 standard library only; the output is deterministic (no timestamps).

ACCURACY — READ THIS
====================
This is APPROXIMATE SEED DATA for planning demos and offline first-run, NOT for
navigation. Values were compiled from memory and from public secondary sources
(aggregators that mirror the Belgian eAIP, OurAirports, Wikipedia infoboxes) and
were cross-checked where possible, but they were NOT verified against the current
AIRAC cycle of the official AIP Belgium & Luxembourg (skeyes), the Dutch, French or
German AIPs. In particular:

* Airspace geometry is synthetic: circles / runway-aligned "capsules" / rough
  polygons generated below. Real CTR, MIL CTR and P-area boundaries differ.
  Vertical limits are plausible placeholders unless a remark says otherwise.
* Radio frequencies are seed values; several sources disagreed (noted in remarks).
* True runway headings are either published values or derived from the designator
  (designator x 10 + ~2 deg E variation) and flagged as such.
* Fuel lists, PPR and customs flags are best-effort and may be incomplete.

Every item carries source = "SkyControl seed (approximate — verify with AIP)" and
every airspace name ends with " (approx.)". Replace with openAIP / AIP data.
"""

from __future__ import annotations

import argparse
import json
import math
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
OUT_PATH = REPO / "Packages/SkyKit/Sources/SkyData/Resources/belgium.json"

SOURCE = "SkyControl seed (approximate — verify with AIP)"
PROVENANCE = (
    "SkyControl bundled seed dataset for Belgium & Luxembourg and nearby aerodromes. "
    "APPROXIMATE DATA — NOT FOR NAVIGATION. Compiled from memory and public secondary "
    "sources without verification against the current AIRAC cycle; airspace shapes are "
    "synthetic approximations (circles / capsules / rough polygons) and frequencies, "
    "runway data, fuel, PPR and customs flags may be wrong or outdated. Replace with "
    "openAIP data or the official AIP Belgium & Luxembourg (skeyes eAIP) before flight."
)

#: Mean earth radius in NM — identical to SkyCore `Geodesy.earthRadiusNM`.
EARTH_RADIUS_NM = 3440.069
#: Approximate magnetic variation over Belgium in 2026 (deg, east positive). Only used
#: to derive true runway headings from designators when no published value is known.
APPROX_VARIATION_DEG = 2.0
#: Points per full circle when tessellating circles.
CIRCLE_POINTS = 72

AIP_URL = "https://ops.skeyes.be/html/belgocontrol_static/eaip/eAIP_Main/html/eAIP/EB-AD-2.{icao}-en-GB.html"
#: Aerodromes whose skeyes eAIP AD 2 page (pattern above) was seen to exist.
AIP_PAGES = {
    "EBBR", "EBCI", "EBLG", "EBAW", "EBOS", "EBKT", "EBGB", "EBZH", "EBSP", "EBNM", "EBTN",
    "EBZR", "EBCF", "EBSH", "EBUL", "EBZW", "EBKH", "EBMO", "EBTX", "EBSG", "EBHN", "EBLE",
    "EBGG", "EBAM", "EBBY", "EBTY", "EBST", "EBBE", "EBFS", "EBFN", "EBCV", "EBWE", "EBMB",
    "ELLX",
}

FREQ_REMARK = "Seed value — verify on the current VAC/AIP before use."


# ---------------------------------------------------------------------------
# Geometry helpers (spherical earth, same formulae as SkyCore Geodesy)
# ---------------------------------------------------------------------------

def coord(lat: float, lon: float, digits: int = 5) -> dict:
    return {"latitude": round(lat, digits), "longitude": round(lon, digits)}


def destination(lat: float, lon: float, bearing_deg: float, distance_nm: float) -> tuple[float, float]:
    """Great-circle destination point (bearing true, distance NM)."""
    d = distance_nm / EARTH_RADIUS_NM
    th = math.radians(bearing_deg)
    p1, l1 = math.radians(lat), math.radians(lon)
    p2 = math.asin(math.sin(p1) * math.cos(d) + math.cos(p1) * math.sin(d) * math.cos(th))
    l2 = l1 + math.atan2(math.sin(th) * math.sin(d) * math.cos(p1), math.cos(d) - math.sin(p1) * math.sin(p2))
    lon2 = (math.degrees(l2) + 540.0) % 360.0 - 180.0
    return math.degrees(p2), lon2


def distance_nm(a: tuple[float, float], b: tuple[float, float]) -> float:
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    dp, dl = p2 - p1, math.radians(b[1] - a[1])
    h = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * EARTH_RADIUS_NM * math.atan2(math.sqrt(h), math.sqrt(max(0.0, 1 - h)))


def close_ring(points: list[tuple[float, float]]) -> list[dict]:
    ring = [coord(lat, lon) for lat, lon in points]
    if ring[0] != ring[-1]:
        ring.append(dict(ring[0]))
    return ring


def circle(lat: float, lon: float, radius_nm: float, n: int = CIRCLE_POINTS) -> list[dict]:
    """Closed ring of `n` points (+ closing point) around a centre, clockwise from north."""
    return close_ring([destination(lat, lon, 360.0 * i / n, radius_nm) for i in range(n)])


def capsule(lat: float, lon: float, axis_deg: float, half_length_nm: float, radius_nm: float,
            n: int = CIRCLE_POINTS) -> list[dict]:
    """Runway-aligned stadium: two semicircles of `radius_nm` centred `half_length_nm`
    either side of the aerodrome along `axis_deg`, joined by straight sides."""
    ends = [destination(lat, lon, axis_deg, half_length_nm), destination(lat, lon, axis_deg + 180, half_length_nm)]
    half = n // 2
    pts: list[tuple[float, float]] = []
    for k, (clat, clon) in enumerate(ends):
        start = axis_deg - 90 + 180 * k
        for i in range(half + 1):
            pts.append(destination(clat, clon, start + 180.0 * i / half, radius_nm))
    return close_ring(pts)


def polar_polygon(lat: float, lon: float, vertices: list[tuple[float, float]]) -> list[dict]:
    """Polygon from (bearing true, distance NM) pairs around a reference point."""
    return close_ring([destination(lat, lon, b, d) for b, d in vertices])


# ---------------------------------------------------------------------------
# Model builders — keys mirror SkyCore property names exactly
# ---------------------------------------------------------------------------

def freq(mhz: float, ftype: str, name: str, remarks: str | None = None) -> dict:
    f = {"mhz": mhz, "type": ftype, "name": name}
    f["remarks"] = f"{remarks} {FREQ_REMARK}" if remarks else FREQ_REMARK
    return f


def _norm_deg(x: float) -> float:
    return round(x % 360.0, 1)


def runway(designator: str, length: float | None = None, width: float | None = None, surface: str = "unknown",
           lighted: bool = False, true_heading: float | None = None, remarks: str | None = None,
           end_extras: tuple[dict, dict] | None = None) -> dict:
    """A runway with two ends. When `true_heading` (of the first end) is None it is
    derived from the designator and the runway remarks say so."""
    idents = designator.split("/")
    notes = [remarks] if remarks else []
    if true_heading is None:
        digits = re.match(r"\d+", idents[0])
        true_heading = int(digits.group()) * 10 + APPROX_VARIATION_DEG if digits else None
        if true_heading is not None:
            notes.append("True headings derived from the designator (±5°), not published values.")
    ends = []
    for k, ident in enumerate(idents):
        end: dict = {"ident": ident}
        if true_heading is not None:
            end["trueHeading"] = _norm_deg(true_heading + 180 * k)
        if end_extras:
            end.update(end_extras[k])
        ends.append(end)
    rwy: dict = {"designator": designator}
    if length is not None:
        rwy["lengthM"] = float(length)
    if width is not None:
        rwy["widthM"] = float(width)
    rwy["surface"] = surface
    rwy["lighted"] = lighted
    rwy["ends"] = ends
    if notes:
        rwy["remarks"] = " ".join(notes)
    return rwy


def airport(icao: str, name: str, city: str, country: str, atype: str, lat: float, lon: float, elev_ft: float,
            runways: list[dict] | None = None, freqs: list[dict] | None = None, fuel: list[str] | None = None,
            ppr: bool = False, customs: bool = False, iata: str | None = None, circuit_ft: float | None = None,
            remarks: str | None = None) -> dict:
    a: dict = {"id": icao, "icao": icao}
    if iata:
        a["iata"] = iata
    a.update({
        "name": name,
        "city": city,
        "country": country,
        "type": atype,
        "coordinate": coord(lat, lon, 4),
        "elevationFt": float(elev_ft),
        "runways": runways or [],
        "frequencies": freqs or [],
        "fuel": fuel or [],
        "ppr": ppr,
        "customs": customs,
    })
    if icao in AIP_PAGES:
        a["aipURL"] = AIP_URL.format(icao=icao)
    if circuit_ft is not None:
        a["circuitAltitudeFt"] = float(circuit_ft)
    base = "Approximate seed data — verify every value in the AIP/VAC."
    a["remarks"] = f"{remarks} {base}" if remarks else base
    a["source"] = SOURCE
    return a


def gnd() -> dict:
    return {"value": 0.0, "reference": "ground"}


def ft_msl(v: float) -> dict:
    return {"value": float(v), "reference": "msl"}


def fl(v: float) -> dict:
    return {"value": float(v), "reference": "flightLevel"}


def airspace(aid: str, name: str, atype: str, aclass: str, lower: dict, upper: dict, polygons: list[list[dict]],
             freqs: list[dict] | None = None, activation: str = "permanent", schedule: str | None = None,
             country: str = "BE", remarks: str = "") -> dict:
    act: dict = {"kind": activation}
    if schedule:
        act["schedule"] = schedule
    base = "Synthetic approximation of the real airspace for planning demos only — shape and limits differ from the AIP."
    return {
        "id": aid,
        "name": f"{name} (approx.)",
        "type": atype,
        "airspaceClass": aclass,
        "lower": lower,
        "upper": upper,
        "polygons": polygons,
        "frequencies": freqs or [],
        "activation": act,
        "country": country,
        "remarks": f"{remarks} {base}".strip(),
        "source": SOURCE,
    }


def navaid(ident: str, name: str, ntype: str, frequency: float, lat: float, lon: float, elev_ft: float | None,
           country: str = "BE") -> dict:
    n: dict = {
        "id": f"seed-navaid-{ident}-{country}",
        "ident": ident,
        "name": name,
        "type": ntype,
        "frequency": frequency,
    }
    channel = dme_channel(frequency) if ntype in ("VOR/DME", "DVOR/DME", "VORTAC", "DME", "TACAN") else None
    if channel:
        n["channel"] = channel
    n["coordinate"] = coord(lat, lon, 5)
    if elev_ft is not None:
        n["elevationFt"] = float(elev_ft)
    n["country"] = country
    n["source"] = SOURCE
    return n


def dme_channel(mhz: float) -> str | None:
    """ICAO Annex 10 VHF/DME pairing (X = .x0, Y = .x5):
    108.00–111.95 → 17–56, 112.00–112.25 → 57–59, 112.30–117.95 → 70–126."""
    hundredths = round(mhz * 100)
    if not 10800 <= hundredths <= 11795 or hundredths % 5:
        return None
    suffix = "Y" if hundredths % 10 == 5 else "X"
    tenths = (hundredths - (5 if suffix == "Y" else 0)) // 10
    if tenths < 1120:
        channel = 17 + tenths - 1080
    elif tenths <= 1122:
        channel = 57 + tenths - 1120
    else:
        channel = 70 + tenths - 1123
    return f"{channel}{suffix}"


# ---------------------------------------------------------------------------
# Aerodromes
# ---------------------------------------------------------------------------

DECL_CHIEVRES = ({"threshold": coord(50.57483, 3.82133), "toraM": 2500.0, "todaM": 2500.0, "asdaM": 2500.0, "ldaM": 2500.0},
                 {"threshold": coord(50.57867, 3.85617), "toraM": 2500.0, "todaM": 2500.0, "asdaM": 2500.0, "ldaM": 2500.0})

AIRPORTS: list[dict] = [
    # --- International -------------------------------------------------------
    airport("EBBR", "Brussels Airport", "Zaventem", "BE", "international", 50.9014, 4.4844, 184, iata="BRU",
            runways=[runway("07L/25R", 3638, 45, "asphalt", True, 65),
                     runway("07R/25L", 3211, 45, "asphalt", True, 65),
                     runway("01/19", 2987, 45, "asphalt", True)],
            freqs=[freq(118.600, "TWR", "Brussels Tower", "Second tower frequency 120.775 also published; allocation per runway varies."),
                   freq(121.875, "GND", "Brussels Ground"),
                   freq(132.475, "ATIS", "Brussels ATIS", "Arrival ATIS.")],
            fuel=["JET A-1"], ppr=True, customs=True,
            remarks="Major hub: GA only with prior permission/slot. Runway surfaces and true headings approximate. "
                    "Military side: Melsbroek (EBMB)."),
    airport("EBCI", "Brussels South Charleroi Airport", "Charleroi", "BE", "international", 50.4600, 4.4528, 606, iata="CRL",
            runways=[runway("06/24", 2550, 45, "asphalt", True, 65,
                            "Re-designated from 07/25 (c. 2018). Runway was extended (sources report 2,900–3,200 m); "
                            "the conservative pre-extension length 2,550 m is stored — verify.")],
            freqs=[freq(121.300, "TWR", "Charleroi Tower")],
            fuel=["JET A-1"], customs=True,
            remarks="Elevation 606 ft per eAIP extract (other sources 614 ft)."),
    airport("EBLG", "Liège Airport", "Liège", "BE", "international", 50.6372, 5.4431, 659, iata="LGG",
            runways=[runway("04R/22L", 3690, 45, "asphalt", True),
                     runway("04L/22R", 2340, 45, "asphalt", True)],
            freqs=[freq(118.130, "TWR", "Liège Tower", "Sources also list 118.125 / 129.250."),
                   freq(119.280, "APP", "Liège Approach", "Also listed as 119.275."),
                   freq(126.255, "ATIS", "Liège ATIS")],
            fuel=["JET A-1"], customs=True,
            remarks="Busy cargo airport (night operations)."),
    # --- Regional ---------------------------------------------------------------
    airport("EBAW", "Antwerp International Airport (Deurne)", "Antwerpen", "BE", "regional", 51.1894, 4.4603, 39, iata="ANR",
            runways=[runway("11/29", 1510, 45, "asphalt", True, 109, "RWY 11 threshold displaced (~144 m).")],
            freqs=[freq(135.205, "TWR", "Antwerpen Tower", "Older listings: 119.700 / 135.200."),
                   freq(121.905, "GND", "Antwerpen Ground"),
                   freq(124.205, "ATIS", "Antwerpen ATIS")],
            fuel=["100LL", "JET A-1"], customs=True),
    airport("EBOS", "Ostend-Bruges International Airport", "Oostende", "BE", "regional", 51.1989, 2.8622, 13, iata="OST",
            runways=[runway("08/26", 3200, 45, "asphalt", True, 78, "Surface reported as asphalt or concrete.")],
            freqs=[freq(118.175, "TWR", "Oostende Tower"),
                   freq(120.600, "APP", "Oostende Approach"),
                   freq(121.975, "GND", "Oostende Ground")],
            fuel=["100LL", "JET A-1"], customs=True),
    airport("EBKT", "Kortrijk-Wevelgem International Airport", "Wevelgem", "BE", "regional", 50.8178, 3.2047, 64, iata="KJK",
            runways=[runway("06/24", 1900, 45, "asphalt", True, None, "Length reported 1,838–2,000 m; 1,900 m most common.")],
            freqs=[freq(120.255, "AFIS", "Kortrijk Information", "AFIS (no ATC) since late 2017.")],
            fuel=["100LL", "JET A-1"], customs=True,
            remarks="AFIS aerodrome — no control tower."),
    # --- GA airfields -------------------------------------------------------------
    airport("EBGB", "Grimbergen", "Grimbergen", "BE", "airfield", 50.9483, 4.3919, 62,
            runways=[runway("01/19", 615, 30, "grass", False, 11,
                            "Grass, 3,000 kg limit. RWY 19 left-hand circuit with a turn to avoid residential areas.",
                            ({}, {"rightHandCircuit": False}))],
            freqs=[freq(119.505, "RADIO", "Grimbergen Radio", "INFO only, no ATC.")],
            fuel=["100LL"],
            remarks="Close to the Brussels CTR and below the Brussels TMA — strict local procedures (see VAC). "
                    "Elevation reported 62–70 ft."),
    airport("EBZH", "Hasselt-Kiewit", "Hasselt", "BE", "airfield", 50.9700, 5.3750, 141,
            runways=[runway("09/27", 600, None, "grass")],
            freqs=[freq(118.330, "RADIO", "Hasselt Radio")],
            remarks="Elevation reported 133–141 ft."),
    airport("EBSP", "Spa-La Sauvenière", "Spa", "BE", "airfield", 50.4825, 5.9122, 1542,
            runways=[runway("05/23", 799, 30, "asphalt", False, None, "2019 chart: RWY 05 LDA 716 m (may have changed).")],
            freqs=[freq(124.640, "RADIO", "Spa Radio", "Some sources list 124.750 — conflicting.")],
            fuel=["100LL"],
            remarks="Hilly terrain, elevation reported 1,534–1,581 ft (1,542 ft on the 2019 AIP chart)."),
    airport("EBNM", "Namur-Suarlée", "Namur", "BE", "airfield", 50.4881, 4.7681, 594,
            runways=[runway("06R/24L", 689, None, "asphalt"),
                     runway("06L/24R", 627, None, "unknown", False, None,
                            "Reported converted from grass to asphalt (c. 2018) — surface unverified.")],
            freqs=[freq(118.005, "RADIO", "Namur Radio", "Single secondary source.")],
            fuel=["100LL"],
            remarks="Runway layout differs between sources (single 06/24 or parallel 06L/06R)."),
    airport("EBTN", "Goetsenhoven", "Tienen", "BE", "airfield", 50.7814, 4.9578, 238,
            runways=[runway("17/35", 780, None, "asphalt"),
                     runway("06/24", 728, None, "asphalt", False, None, "Some sources list 655 m.")],
            freqs=[freq(125.380, "RADIO", "Goetsenhoven Radio", "Also listed as 125.375.")],
            remarks="Former military airfield. Elevation reported 238–246 ft."),
    airport("EBDT", "Schaffen-Diest", "Diest", "BE", "airfield", 51.0040, 5.0660, 100,
            runways=[runway("06/24", 750, 45, "grass", False, None, "Length reported 600–761 m.")],
            freqs=[freq(118.930, "RADIO", "Schaffen Radio")],
            ppr=True,
            remarks="Military-owned airfield (parachute training) with civil club flying — intense parachuting "
                    "activity. Position approximate (±1 km)."),
    airport("EBZR", "Zoersel-Oostmalle", "Zoersel", "BE", "airfield", 51.2644, 4.7531, 53, iata="OBL",
            runways=[runway("05/23", 799, 45, "concrete", False, None,
                            "Surface reported as asphalt/concrete; 150 m starter strip for gliders at RWY 05.")],
            freqs=[freq(123.805, "RADIO", "Zoersel Radio", "INFO only, no ATC.")],
            remarks="Former military airfield; gliding activity."),
    airport("EBCF", "Cerfontaine", "Cerfontaine", "BE", "airfield", 50.1528, 4.3872, 955,
            runways=[runway("12L/30R", 800, None, "grass"),
                     runway("12R/30L", 675, None, "grass")],
            freqs=[freq(123.205, "RADIO", "Cerfontaine Radio", "INFO only, no ATC.")]),
    airport("EBSH", "Saint-Hubert", "Saint-Hubert", "BE", "airfield", 50.0358, 5.4042, 1847,
            runways=[runway("05L/23R", 600, None, "grass"),
                     runway("05R/23L", 600, None, "grass"),
                     runway("14L/32R", 799, None, "grass"),
                     runway("14R/32L", 799, None, "grass")],
            freqs=[freq(122.180, "RADIO", "Saint-Hubert Radio", "INFO only, no ATC.")],
            remarks="Civil airfield with intensive gliding. Not to be confused with the military reserve "
                    "base EBSU nearby (not in this seed)."),
    airport("EBKH", "Balen-Keiheuvel", "Balen", "BE", "airfield", 51.1808, 5.2208, 131,
            runways=[runway("07/25", None, None, "grass", False, None, "Length reported 690–998 m — omitted.")],
            freqs=[freq(120.310, "RADIO", "Balen Radio", "INFO only, no ATC. One source lists 119.200.")],
            remarks="Elevation reported 123–131 ft."),
    airport("EBMO", "Moorsele", "Moorsele", "BE", "airfield", 50.8528, 3.1472, 57,
            runways=[runway("04/22", 650, None, "grass", False, None, "Length reported 650–700 m.")],
            freqs=[freq(120.505, "RADIO", "Moorsele Radio", "INFO only, no ATC.")],
            remarks="About 3 NM NW of Kortrijk-Wevelgem (EBKT) — coordinate with Kortrijk traffic. "
                    "No jet operations. Elevation reported 57–66 ft."),
    airport("EBAM", "Amougies", "Mont-de-l'Enclus", "BE", "airfield", 50.7406, 3.4872, 49,
            runways=[runway("11/29", 610, 18, "unknown")],
            freqs=[freq(119.755, "RADIO", "Amougies Radio", "INFO only, no ATC.")],
            fuel=["100LL"],
            remarks="Position unverified (±2 km). No jet operations."),
    airport("EBZW", "Genk-Zwartberg", "Genk", "BE", "airfield", 51.0156, 5.5258, 278,
            runways=[runway("03L/21R", 799, None, "asphalt"),
                     runway("03R/21L", 655, None, "grass")],
            freqs=[freq(120.405, "RADIO", "Genk Radio")]),
    airport("EBTX", "Verviers-Theux", "Theux", "BE", "airfield", 50.5528, 5.8553, 1099,
            runways=[runway("06/24", 738, 22, "grass")],
            freqs=[freq(119.005, "RADIO", "Theux Radio", "INFO only, no ATC.")]),
    airport("EBSG", "Saint-Ghislain", "Saint-Ghislain", "BE", "airfield", 50.4583, 3.8194, 75,
            runways=[runway("09/27", 640, None, "asphalt", False, None, "Length reported 640–700 m.")],
            freqs=[freq(119.555, "RADIO", "Saint-Ghislain Radio", "INFO only, no ATC. Older listing 122.170.")],
            remarks="Position approximate (±1 km)."),
    airport("EBST", "Sint-Truiden-Brustem", "Sint-Truiden", "BE", "airfield", 50.7925, 5.2014, 238,
            runways=[runway("06/24", 1096, None, "asphalt", False, None, "One source lists 1,199 m.")],
            freqs=[freq(119.980, "RADIO", "Brustem Radio")],
            remarks="Former military air base."),
    airport("EBTY", "Tournai-Maubray", "Maubray", "BE", "airfield", 50.5297, 3.4944, 153,
            runways=[runway("11/29", 640, None, "grass")],
            freqs=[freq(118.430, "RADIO", "Tournai Radio", "Single secondary source.")]),
    airport("EBUL", "Ursel", "Ursel", "BE", "airfield", 51.1444, 3.4756, 87,
            runways=[runway("07/25", 2980, 45, "concrete", False, None,
                            "Former military runway; only part of it may be in use for civil traffic (one source: ~800 m between markers).")],
            ppr=True,
            remarks="Military reserve airfield with civil use. Radio frequency omitted: sources disagree "
                    "(127.375 / 135.125 / 135.130)."),
    airport("EBLE", "Leopoldsburg-Beverlo", "Leopoldsburg", "BE", "airfield", 51.1200, 5.3072, 207,
            runways=[runway("08/26", 600, 18, "asphalt")],
            freqs=[freq(125.530, "RADIO", "Beverlo Radio", "Per AIP extract: used when Kleine-Brogel (EBBL) is closed.")],
            ppr=True,
            remarks="Military-owned field near the Kleine-Brogel MIL CTR. No jet operations."),
    airport("EBHN", "Hoevenen", "Hoevenen", "BE", "privateStrip", 51.3061, 4.3872, 10,
            runways=[runway("15/33", None, None, "grass")],
            freqs=[freq(135.005, "RADIO", "Hoevenen Radio", "INFO only, no ATC.")],
            ppr=True,
            remarks="Private aerodrome. Close to the Antwerp CTR and the Doel nuclear site."),
    airport("EBGG", "Overboelare", "Geraardsbergen", "BE", "glider", 50.7556, 3.8639, 56,
            runways=[runway("03/21", None, None, "grass", False, None, "Length reported 183–500 m — omitted.")],
            freqs=[freq(124.155, "RADIO", "Overboelare Radio", "INFO only, no ATC.")],
            ppr=True,
            remarks="Glider site — winch launching up to 1,500 ft AGL."),
    airport("EBBY", "Baisy-Thy", "Genappe", "BE", "ulm", 50.5686, 4.4347, 517,
            runways=[runway("14/32", 355, None, "grass", False, 139.3, "Length reported 298–355 m."),
                     runway("05/23", 251, None, "grass", False, 49.3)],
            ppr=True,
            remarks="Ultralight field. Frequency not included (unverified)."),
    # --- Military -------------------------------------------------------------------
    airport("EBMB", "Melsbroek Air Base", "Steenokkerzeel", "BE", "military", 50.9134, 4.4910, 184, ppr=True,
            remarks="Military side of Brussels Airport; uses the EBBR runways (not duplicated here)."),
    airport("EBBE", "Beauvechain Air Base", "Beauvechain", "BE", "military", 50.7578, 4.7669, 362,
            runways=[runway("04L/22R", 2791, 45, "unknown", True, None, "Length from a secondary source."),
                     runway("04R/22L", 2341, 23, "unknown", True, None, "Length from a secondary source.")],
            ppr=True, remarks="Military aerodrome — PPR; MIL CTR active during military operating hours."),
    airport("EBFS", "Florennes Air Base", "Florennes", "BE", "military", 50.2433, 4.6458, 935,
            runways=[runway("08L/26R", 3418, 45, "unknown", True, None, "Length from a secondary source."),
                     runway("08R/26L", 2236, 23, "unknown", True, None, "Length from a secondary source.")],
            ppr=True, remarks="Military aerodrome (fighter base) — PPR; MIL CTR active during military operating hours."),
    airport("EBBL", "Kleine-Brogel Air Base", "Peer", "BE", "military", 51.1683, 5.4694, 199,
            runways=[runway("05L/23R", 3086, 45, "unknown", True, None, "Length from a secondary source."),
                     runway("05R/23L", 2397, 23, "unknown", True, None, "Length from a secondary source.")],
            ppr=True, remarks="Military aerodrome (fighter base) — PPR; MIL CTR active during military operating hours."),
    airport("EBFN", "Koksijde Air Base", "Koksijde", "BE", "military", 51.0903, 2.6528, 11, ppr=True,
            remarks="Military aerodrome (helicopters, SAR) — PPR. Runway data not included (sources conflict)."),
    airport("EBCV", "Chièvres Air Base", "Chièvres", "BE", "military", 50.5758, 3.8311, 194,
            runways=[runway("08/26", 2500, 45, "unknown", True, 80.2,
                            "Threshold positions and declared distances from a secondary source.", DECL_CHIEVRES)],
            ppr=True, remarks="Military aerodrome (NATO/US Army) — PPR."),
    airport("EBLB", "Elsenborn", "Bütgenbach", "BE", "military", 50.4848, 6.1830, 1830,
            runways=[runway("04/22", 590, 20, "asphalt", False, 39)],
            ppr=True,
            remarks="Military training-camp strip, mainly helicopters; reportedly no longer published in the AIP."),
    # --- Nearby foreign aerodromes ----------------------------------------------------
    airport("ELLX", "Luxembourg Airport (Findel)", "Luxembourg", "LU", "international", 49.6233, 6.2044, 1234, iata="LUX",
            runways=[runway("06/24", 4000, 60, "asphalt", True)],
            freqs=[freq(118.105, "TWR", "Luxembourg Tower", "Older listings 118.100.")],
            fuel=["100LL", "JET A-1"], customs=True,
            remarks="Approach frequency omitted: sources disagree (118.900 / 120.885)."),
    airport("EHBK", "Maastricht Aachen Airport", "Beek", "NL", "regional", 50.9161, 5.7767, 375, iata="MST",
            runways=[runway("03/21", 2500, 45, "asphalt", True, None, "Length reported 2,500–2,750 m; conservative value stored.")],
            freqs=[freq(119.475, "TWR", "Beek Tower", "Also listed as 119.480.")],
            fuel=["100LL", "JET A-1"], customs=True,
            remarks="Dutch AIP applies. Runway re-designated 03/21 (from 04/22) in 2005."),
    airport("EHMZ", "Midden-Zeeland", "Middelburg", "NL", "airfield", 51.5122, 3.7311, 6,
            runways=[runway("09/27", 1000, 30, "grass")],
            freqs=[freq(119.255, "RADIO", "Midden-Zeeland Radio")],
            fuel=["100LL"], remarks="Dutch AIP applies."),
    airport("LFQQ", "Lille-Lesquin", "Lille", "FR", "international", 50.5633, 3.0869, 157, iata="LIL",
            runways=[runway("08/26", 2825, 45, "asphalt", True, None, "Main runway — designator/length unverified."),
                     runway("01/19", 1580, 30, "asphalt", False)],
            freqs=[freq(118.550, "TWR", "Lille Tower")],
            fuel=["100LL", "JET A-1"], customs=True, remarks="French AIP applies."),
    airport("LFAT", "Le Touquet-Côte d'Opale", "Le Touquet", "FR", "regional", 50.5174, 1.6206, 36, iata="LTQ",
            runways=[runway("13/31", 1850, 40, "asphalt", True)],
            freqs=[freq(118.450, "TWR", "Le Touquet Tower")],
            fuel=["100LL", "JET A-1"], customs=True, remarks="French AIP applies. Popular UK/Belgium GA destination."),
    airport("LFAC", "Calais-Dunkerque", "Marck", "FR", "regional", 50.9621, 1.9548, 12, iata="CQF",
            runways=[runway("06/24", 1535, 45, "asphalt", True)],
            freqs=[freq(128.925, "AFIS", "Calais Information", "Listed as \"128.92\" (taken as 128.925).")],
            remarks="French AIP applies. Customs availability not verified (on request?)."),
    airport("EDKA", "Aachen-Merzbrück", "Würselen", "DE", "airfield", 50.8231, 6.1861, 623,
            runways=[runway("07/25", 1160, None, "asphalt", False, None,
                            "Older listings show 08/26 (520 m) — runway was rebuilt/extended; verify.")],
            remarks="German AIP applies. Frequency not included (unverified)."),
]


# ---------------------------------------------------------------------------
# Navaids (positions/frequencies from public secondary sources; skeyes is
# rationalising its DVOR network, so some stations may be withdrawn)
# ---------------------------------------------------------------------------

NAVAIDS: list[dict] = [
    #       ident  name           type        MHz      lat        lon       elev ft
    navaid("BUB", "Brussels",    "VOR/DME", 114.600, 50.902199, 4.538060, 187),
    navaid("HUL", "Huldenberg",  "VOR/DME", 117.550, 50.749401, 4.641670, 335),
    navaid("AFI", "Affligem",    "VOR/DME", 114.900, 50.907799, 4.138890, 284),
    navaid("NIK", "Nicky",       "VOR/DME", 117.400, 51.165001, 4.183890, 119),
    navaid("ANT", "Antwerpen",   "VOR/DME", 113.500, 51.18940, 4.47100, None),   # position ≈0.4 NM E of EBAW ARP
    navaid("COA", "Costa",       "VOR/DME", 110.050, 51.348099, 3.355280, 30),
    navaid("KOK", "Koksijde",    "VORTAC",  114.500, 51.094700, 2.651670, 30),
    navaid("CIV", "Chièvres",    "VOR",     113.200, 50.573898, 3.832780, 221),
    navaid("SPI", "Sprimont",    "VOR/DME", 113.100, 50.514702, 5.623330, 966),
    navaid("LNO", "Olno",        "VOR/DME", 112.800, 50.585800, 5.710300, 811),
    navaid("DIK", "Diekirch",    "VOR/DME", 114.400, 49.861401, 6.129720, 1109, country="LU"),
]


# ---------------------------------------------------------------------------
# Airspace (synthetic approximations)
# ---------------------------------------------------------------------------

def ap(icao: str) -> tuple[float, float]:
    a = next(x for x in AIRPORTS if x["id"] == icao)
    return a["coordinate"]["latitude"], a["coordinate"]["longitude"]


def ap_freq(icao: str) -> list[dict]:
    a = next(x for x in AIRPORTS if x["id"] == icao)
    return [f for f in a["frequencies"] if f["type"] in ("TWR", "AFIS")][:1]


MIL_SCHEDULE = ("Active during military operating hours (MIL ON) — typically weekdays; check AUP/UUP, NOTAM "
                "and Brussels Information. Outside those hours the airspace reverts to its underlying class.")
MIL_REMARKS = ("Military CTR, approximated as a 5 NM circle, class D, GND–3,000 ft AMSL (the published Kleine-Brogel "
               "CTR 2 uses these limits; other MIL CTRs are unverified). Contact the military ATC unit published in "
               "the AIP before entering while active.")

# Brussels FIR (EBBU) — rough polygon following the Belgian/Luxembourg borders with a margin.
FIR_POINTS = [
    (51.09, 2.54), (51.40, 2.25), (51.60, 2.75), (51.40, 3.37), (51.28, 3.55), (51.20, 3.80), (51.30, 4.15),
    (51.38, 4.25), (51.48, 4.45), (51.51, 4.78), (51.46, 5.05), (51.30, 5.22), (51.26, 5.55), (51.18, 5.85),
    (51.00, 5.78), (50.85, 5.64), (50.76, 5.70), (50.76, 6.03), (50.64, 6.22), (50.48, 6.38), (50.33, 6.40),
    (50.14, 6.15), (49.93, 6.25), (49.80, 6.45), (49.71, 6.53), (49.46, 6.38), (49.48, 6.00), (49.54, 5.81),
    (49.49, 5.47), (49.70, 5.20), (49.79, 4.86), (50.17, 4.84), (50.10, 4.70), (49.97, 4.45), (49.98, 4.15),
    (50.13, 4.13), (50.30, 4.05), (50.37, 3.90), (50.40, 3.67), (50.50, 3.56), (50.55, 3.35), (50.65, 3.24),
    (50.73, 3.15), (50.78, 2.98), (50.69, 2.86), (50.82, 2.62), (50.97, 2.58),
]

# Brussels CTR: rough (bearing, NM) outline around EBBR, elongated along the 07/25 runways.
EBBR_CTR = [(0, 4.0), (20, 5.0), (45, 7.5), (65, 9.0), (85, 7.0), (110, 5.0), (140, 4.5), (180, 4.5),
            (215, 5.0), (245, 9.0), (265, 6.5), (285, 4.0), (310, 3.2), (335, 3.5)]

NUCLEAR_SITES = [
    # id suffix, name, lat, lon, radius NM
    ("DOEL", "Doel nuclear site", 51.3247, 4.2586, 3.0),
    ("TIHANGE", "Tihange nuclear site", 50.5347, 5.2719, 3.0),
    ("MOL", "Mol-Dessel nuclear sites", 51.2186, 5.0947, 3.0),
    ("FLEURUS", "Fleurus (IRE) nuclear site", 50.4550, 4.5400, 2.0),
]


def build_airspaces() -> list[dict]:
    spaces: list[dict] = []
    brussels_info = [freq(126.900, "INFO", "Brussels Information", "Brussels FIC (FIS on request).")]
    spaces.append(airspace(
        "seed-airspace-EBBU-FIR", "Brussels FIR", "FIR", "G", gnd(), fl(195), [close_ring(FIR_POINTS)],
        brussels_info,
        remarks="Rough outline of the Brussels FIR (Belgium + Luxembourg + Belgian sea area). Class G is a "
                "placeholder only — the FIR contains controlled and special-use airspace. Upper limit not verified."))

    lat, lon = ap("EBBR")
    spaces.append(airspace(
        "seed-airspace-EBBR-CTR", "Brussels CTR", "CTR", "C", gnd(), ft_msl(2500), [polar_polygon(lat, lon, EBBR_CTR)],
        ap_freq("EBBR"),
        remarks="Outline drawn so that Grimbergen (EBGB), believed to lie outside the CTR, stays outside. "
                "Upper limit 2,500 ft AMSL is a placeholder."))
    civil_ctrs = [
        # icao, name, axis, half-length NM, radius NM, upper ft AMSL
        ("EBAW", "Antwerpen CTR", 109, 4.0, 5.0, 2000),
        ("EBCI", "Charleroi CTR", 65, 5.0, 5.0, 2500),
        ("EBLG", "Liège CTR", 42, 5.0, 5.0, 2500),
        ("EBOS", "Oostende CTR", 78, 5.0, 5.0, 2000),
    ]
    for icao, name, axis, half, radius, upper in civil_ctrs:
        lat, lon = ap(icao)
        spaces.append(airspace(
            f"seed-airspace-{icao}-CTR", name, "CTR", "D", gnd(), ft_msl(upper),
            [capsule(lat, lon, axis, half, radius)], ap_freq(icao),
            remarks=f"Approximated as a runway-aligned capsule ({2 * (half + radius):.0f} x {2 * radius:.0f} NM). "
                    f"Upper limit {upper:,} ft AMSL is a placeholder."))

    lat, lon = ap("EBKT")
    spaces.append(airspace(
        "seed-airspace-EBKT-ATZ", "Kortrijk ATZ", "ATZ", "G", gnd(), ft_msl(2000), [circle(lat, lon, 2.5)],
        ap_freq("EBKT"),
        remarks="Kortrijk-Wevelgem has AFIS (no ATC); the type, size and limits of its surrounding airspace are "
                "unverified (it may be published as an ATZ/RMZ or a larger zone). Moorsele (EBMO) lies just outside."))

    for icao, name in [("EBBE", "Beauvechain CTR"), ("EBFS", "Florennes CTR"), ("EBBL", "Kleine-Brogel CTR"),
                       ("EBFN", "Koksijde CTR"), ("EBCV", "Chièvres CTR")]:
        lat, lon = ap(icao)
        extra = " One source reports an upper limit of FL055 for Koksijde." if icao == "EBFN" else ""
        spaces.append(airspace(
            f"seed-airspace-{icao}-MCTR", name, "MCTR", "D", gnd(), ft_msl(3000), [circle(lat, lon, 5.0)],
            activation="militaryHours", schedule=MIL_SCHEDULE, remarks=MIL_REMARKS + extra))

    for suffix, name, lat, lon, radius in NUCLEAR_SITES:
        spaces.append(airspace(
            f"seed-airspace-P-{suffix}", f"{name} prohibited area", "P", "SUA", gnd(), ft_msl(3500),
            [circle(lat, lon, radius)],
            remarks=f"Belgium publishes prohibited areas over its nuclear installations (AIP ENR 5.1). Centre is the "
                    f"site position; the {radius:g} NM radius and 3,500 ft AMSL upper limit are conservative "
                    f"placeholders — the real area may differ in size and height."))
    return spaces


# ---------------------------------------------------------------------------
# Sanity relations the synthetic shapes must respect
# ---------------------------------------------------------------------------

def point_in_ring(lat: float, lon: float, ring: list[dict]) -> bool:
    """Ray casting in a local equirectangular projection (fine at CTR scale)."""
    k = math.cos(math.radians(lat))
    pts = [((p["longitude"] - lon) * k, p["latitude"] - lat) for p in ring]
    inside = False
    j = len(pts) - 1
    for i in range(len(pts)):
        xi, yi = pts[i]
        xj, yj = pts[j]
        if (yi > 0) != (yj > 0):
            x_cross = xj + (0 - yj) * (xi - xj) / (yi - yj)
            if x_cross > 0:
                inside = not inside
        j = i
    return inside


SANITY = [
    # (airspace id, aerodrome, expected inside?)
    ("seed-airspace-EBBR-CTR", "EBBR", True),
    ("seed-airspace-EBBR-CTR", "EBMB", True),
    ("seed-airspace-EBBR-CTR", "EBGB", False),
    ("seed-airspace-EBAW-CTR", "EBHN", False),
    ("seed-airspace-EBCI-CTR", "EBBY", False),
    ("seed-airspace-EBCI-CTR", "EBNM", False),
    ("seed-airspace-EBKT-ATZ", "EBMO", False),
    ("seed-airspace-EBBL-MCTR", "EBLE", False),
    ("seed-airspace-EBBE-MCTR", "EBTN", False),
    ("seed-airspace-EBCV-MCTR", "EBSG", False),
    ("seed-airspace-P-DOEL", "EBHN", False),
]


def check_sanity(db: dict) -> list[str]:
    problems = []
    spaces = {s["id"]: s for s in db["airspaces"]}
    fir = spaces["seed-airspace-EBBU-FIR"]["polygons"][0]
    for a in db["airports"]:
        lat, lon = a["coordinate"]["latitude"], a["coordinate"]["longitude"]
        if a["country"] in ("BE", "LU") and not point_in_ring(lat, lon, fir):
            problems.append(f"{a['id']} is outside the seed Brussels FIR polygon")
    for sid, icao, expected in SANITY:
        lat, lon = ap(icao)
        inside = any(point_in_ring(lat, lon, ring) for ring in spaces[sid]["polygons"])
        if inside != expected:
            problems.append(f"{icao} should be {'inside' if expected else 'outside'} {sid}")
    return problems


# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

def build() -> dict:
    return {
        "airports": AIRPORTS,
        "navaids": NAVAIDS,
        "airspaces": build_airspaces(),
        "reportingPoints": [],
        "obstacles": [],
        "provenance": PROVENANCE,
    }


_COORD_RE = re.compile(r'\{\s*"latitude": (-?[\d.eE+-]+),\s*"longitude": (-?[\d.eE+-]+)\s*\}')
_LIMIT_RE = re.compile(r'\{\s*"value": (-?[\d.eE+-]+),\s*"reference": ("[a-zA-Z]+")\s*\}')


def render(db: dict) -> str:
    text = json.dumps(db, indent=2, ensure_ascii=False)
    text = _COORD_RE.sub(r'{"latitude": \1, "longitude": \2}', text)
    text = _LIMIT_RE.sub(r'{"value": \1, "reference": \2}', text)
    return text + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true", help="exit 1 if the committed file differs")
    parser.add_argument("--output", type=Path, default=OUT_PATH)
    args = parser.parse_args()

    db = build()
    problems = check_sanity(db)
    if problems:
        for p in problems:
            print(f"sanity: {p}", file=sys.stderr)
        return 1
    text = render(db)
    if args.check:
        current = args.output.read_text(encoding="utf-8") if args.output.exists() else ""
        if current != text:
            print(f"{args.output} is stale — run {Path(__file__).name}", file=sys.stderr)
            return 1
        print(f"{args.output} is up to date")
        return 0
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(text, encoding="utf-8")
    ring_points = sum(len(r) for s in db["airspaces"] for r in s["polygons"])
    print(f"wrote {args.output.relative_to(REPO) if args.output.is_relative_to(REPO) else args.output}")
    print(f"  airports:        {len(db['airports'])}")
    print(f"  navaids:         {len(db['navaids'])}")
    print(f"  airspaces:       {len(db['airspaces'])} ({ring_points} ring points)")
    print(f"  reportingPoints: {len(db['reportingPoints'])}")
    print(f"  obstacles:       {len(db['obstacles'])}")
    print(f"  bytes:           {len(text.encode('utf-8'))}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
