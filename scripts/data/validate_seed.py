#!/usr/bin/env python3
"""Validate the bundled Belgian seed data against SkyCore's Swift schema.

    python3 scripts/data/validate_seed.py                 # validate both resource files
    python3 scripts/data/validate_seed.py path/to/db.json # validate another AviationDatabase JSON
    python3 scripts/data/validate_seed.py --seed db.json  # ... and apply the seed-only rules

Checks belgium.json as Swift's synthesized `Codable` would decode it (required keys,
JSON types, enum raw values — read from the SkyCore sources, unknown keys that would
be silently dropped) plus data sanity: coordinates inside 48–53°N / 1–7.5°E, closed,
non-self-intersecting rings with ≥ 4 points, unique ids, radio frequencies in band
and on valid 25 / 8.33 kHz channel names, VOR/DME channel pairing, runway designators
consistent with true headings after magnetic variation, vertical limits ordered.
Also validates belgium-info.json.

Exit status 0 when there are no errors (warnings are printed but do not fail).
Python 3 standard library only.
"""

from __future__ import annotations

import argparse
import json
import math
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
RESOURCES = REPO / "Packages/SkyKit/Sources/SkyData/Resources"
SKYCORE = REPO / "Packages/SkyKit/Sources/SkyCore"

SEED_SOURCE = "SkyControl seed (approximate — verify with AIP)"
LAT_RANGE = (48.0, 53.0)
LON_RANGE = (1.0, 7.5)
HEADING_TOLERANCE_DEG = 15.0

# Fallback enum raw values (from the task specification / SkyCore at the time of writing).
FALLBACK_ENUMS: dict[str, set[str]] = {
    "AirportType": {"international", "regional", "airfield", "military", "ulm", "glider", "heliport",
                    "privateStrip", "water", "closed"},
    "RunwaySurface": {"asphalt", "concrete", "grass", "gravel", "dirt", "sand", "water", "unknown"},
    "FuelAvailability": {"100LL", "UL91", "MOGAS", "JET A-1"},
    "FrequencyType": {"TWR", "GND", "APP", "DEP", "DEL", "APRON", "ATIS", "AFIS", "INFO", "RADIO", "UNICOM",
                      "MULTICOM", "RADAR", "CTR", "VOLMET", "GLIDING", "EMERG", "OTHER"},
    "NavaidType": {"VOR", "VOR/DME", "VORTAC", "DME", "NDB", "TACAN", "DVOR", "DVOR/DME"},
    "ObstacleType": {"windTurbine", "mast", "antenna", "chimney", "building", "tower", "crane", "powerline", "other"},
    "AirspaceClass": {"A", "B", "C", "D", "E", "F", "G", "SUA"},
    "AirspaceType": {"CTR", "MCTR", "TMA", "CTA", "ATZ", "MATZ", "RMZ", "TMZ", "R", "D", "P", "TRA", "TSA", "CBA",
                     "LFA", "GLIDING", "PARA", "FIS", "FIR", "UIR", "AWY", "NOTAM", "OTHER"},
    "AirspaceActivation.Kind": {"permanent", "scheduled", "notam", "aup", "militaryHours", "unknown"},
    "VerticalLimit.Reference": {"ground", "msl", "agl", "flightLevel", "unlimited"},
}
INFO_LINK_CATEGORIES = {"aip", "weather", "notam", "authority", "flightplan", "other"}


# ---------------------------------------------------------------------------
# Enum raw values parsed from the Swift sources (source of truth)
# ---------------------------------------------------------------------------

def _split_cases(text: str) -> list[str]:
    """Splits `a = "A", b, c = "x,y"` on commas outside string literals."""
    parts, buf, in_str = [], [], False
    for ch in text:
        if ch == '"':
            in_str = not in_str
        if ch == "," and not in_str:
            parts.append("".join(buf))
            buf = []
        else:
            buf.append(ch)
    parts.append("".join(buf))
    return [p.strip() for p in parts if p.strip()]


def _block_end(src: str, open_index: int) -> int:
    """Index just past the brace that closes the block opened at `open_index` ('{')."""
    depth, i = 0, open_index
    while i < len(src):
        depth += {"{": 1, "}": -1}.get(src[i], 0)
        i += 1
        if depth == 0:
            break
    return i


def parse_swift_string_enums(root: Path) -> dict[str, set[str]]:
    """Returns {qualifiedName: {rawValue, ...}} for every `enum X: String` under `root`.
    Nested enums are qualified by their enclosing type, e.g. `AirspaceActivation.Kind`."""
    enums: dict[str, set[str]] = {}
    container = re.compile(r"\b(?:struct|enum|class|actor|extension)\s+(\w+)[^{;]*\{")
    header = re.compile(r"\benum\s+(\w+)\s*:\s*String\b[^{]*\{")
    for path in sorted(root.rglob("*.swift")):
        src = path.read_text(encoding="utf-8")
        spans = [(m.start(), _block_end(src, m.end() - 1), m.group(1)) for m in container.finditer(src)]
        for m in header.finditer(src):
            outer = [(s, e, n) for s, e, n in spans if s < m.start() < e]
            outer.sort(key=lambda t: t[0])
            name = ".".join([n for _, _, n in outer] + [m.group(1)])
            end = _block_end(src, m.end() - 1)
            body = src[m.end():end - 1]
            values: set[str] = set()
            depth = 0
            for raw_line in body.splitlines():
                line = raw_line.split("//", 1)[0].strip()
                if depth == 0 and line.startswith("case "):
                    for item in _split_cases(line[len("case "):]):
                        if "=" in item:
                            lit = re.search(r'"((?:[^"\\]|\\.)*)"', item)
                            if lit:
                                values.add(lit.group(1))
                        elif re.fullmatch(r"\w+", item):
                            values.add(item)
                depth += line.count("{") - line.count("}")
            if values:
                enums[name] = values
    return enums


def load_enums() -> tuple[dict[str, set[str]], list[str]]:
    notes: list[str] = []
    parsed = parse_swift_string_enums(SKYCORE) if SKYCORE.is_dir() else {}
    enums: dict[str, set[str]] = {}
    for name, fallback in FALLBACK_ENUMS.items():
        if name in parsed:
            enums[name] = parsed[name]
            if parsed[name] != fallback:
                notes.append(f"enum {name}: SkyCore values differ from the spec list "
                             f"(+{sorted(parsed[name] - fallback)} −{sorted(fallback - parsed[name])}) — using SkyCore")
        else:
            enums[name] = fallback
            notes.append(f"enum {name}: not found in SkyCore sources — using built-in list")
    return enums, notes


# ---------------------------------------------------------------------------
# Schema description (mirrors SkyCore stored properties)
# ---------------------------------------------------------------------------

# Field kinds: "str", "num", "bool", "coord", "obj:<Type>", "arr:<kind>", "enum:<Enum>", "date"
SCHEMA: dict[str, dict[str, tuple[str, bool]]] = {
    # type: {key: (kind, required)}
    "AviationDatabase": {
        "airports": ("arr:obj:Airport", True), "navaids": ("arr:obj:Navaid", True),
        "airspaces": ("arr:obj:Airspace", True), "reportingPoints": ("arr:obj:ReportingPoint", True),
        "obstacles": ("arr:obj:Obstacle", True), "airacCycle": ("str", False), "provenance": ("str", False),
        "generatedAt": ("date", False),
    },
    "Coordinate": {"latitude": ("num", True), "longitude": ("num", True)},
    "Airport": {
        "id": ("str", True), "icao": ("str", False), "iata": ("str", False), "name": ("str", True),
        "city": ("str", False), "country": ("str", True), "type": ("enum:AirportType", True),
        "coordinate": ("coord", True), "elevationFt": ("num", True), "runways": ("arr:obj:Runway", True),
        "frequencies": ("arr:obj:Frequency", True), "fuel": ("arr:enum:FuelAvailability", True),
        "ppr": ("bool", True), "customs": ("bool", True), "openingHours": ("str", False), "phone": ("str", False),
        "website": ("str", False), "aipURL": ("str", False), "circuitAltitudeFt": ("num", False),
        "remarks": ("str", False), "source": ("str", False),
    },
    "Runway": {
        "designator": ("str", True), "lengthM": ("num", False), "widthM": ("num", False),
        "surface": ("enum:RunwaySurface", True), "lighted": ("bool", True), "ends": ("arr:obj:RunwayEnd", True),
        "remarks": ("str", False),
    },
    "RunwayEnd": {
        "ident": ("str", True), "trueHeading": ("num", False), "threshold": ("coord", False),
        "elevationFt": ("num", False), "toraM": ("num", False), "todaM": ("num", False), "asdaM": ("num", False),
        "ldaM": ("num", False), "rightHandCircuit": ("bool", False),
    },
    "Frequency": {
        "mhz": ("num", True), "type": ("enum:FrequencyType", True), "name": ("str", False), "remarks": ("str", False),
    },
    "Navaid": {
        "id": ("str", True), "ident": ("str", True), "name": ("str", True), "type": ("enum:NavaidType", True),
        "frequency": ("num", True), "channel": ("str", False), "coordinate": ("coord", True),
        "elevationFt": ("num", False), "magneticVariation": ("num", False), "country": ("str", False),
        "source": ("str", False),
    },
    "ReportingPoint": {
        "id": ("str", True), "ident": ("str", True), "name": ("str", True), "coordinate": ("coord", True),
        "compulsory": ("bool", True), "airportICAO": ("str", False), "country": ("str", False),
        "source": ("str", False),
    },
    "Obstacle": {
        "id": ("str", True), "type": ("enum:ObstacleType", True), "coordinate": ("coord", True),
        "elevationFt": ("num", True), "heightAGLFt": ("num", True), "lighted": ("bool", True),
        "name": ("str", False), "source": ("str", False),
    },
    "Airspace": {
        "id": ("str", True), "name": ("str", True), "type": ("enum:AirspaceType", True),
        "airspaceClass": ("enum:AirspaceClass", True), "lower": ("obj:VerticalLimit", True),
        "upper": ("obj:VerticalLimit", True), "polygons": ("arr:arr:coord", True),
        "frequencies": ("arr:obj:Frequency", True), "activation": ("obj:AirspaceActivation", True),
        "country": ("str", False), "remarks": ("str", False), "source": ("str", False),
    },
    "VerticalLimit": {"value": ("num", True), "reference": ("enum:VerticalLimit.Reference", True)},
    "AirspaceActivation": {"kind": ("enum:AirspaceActivation.Kind", True), "schedule": ("str", False)},
}


class Report:
    def __init__(self) -> None:
        self.errors: list[str] = []
        self.warnings: list[str] = []

    def error(self, path: str, msg: str) -> None:
        self.errors.append(f"{path}: {msg}")

    def warn(self, path: str, msg: str) -> None:
        self.warnings.append(f"{path}: {msg}")


def is_num(v: object) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def check_value(v: object, kind: str, path: str, enums: dict[str, set[str]], rep: Report) -> None:
    if kind == "str":
        if not isinstance(v, str):
            rep.error(path, f"expected string, got {type(v).__name__}")
    elif kind == "num":
        if not is_num(v):
            rep.error(path, f"expected finite number, got {v!r}")
    elif kind == "bool":
        if not isinstance(v, bool):
            rep.error(path, f"expected bool, got {v!r}")
    elif kind == "date":
        if not (is_num(v) or isinstance(v, str)):
            rep.error(path, f"expected a date (number or string), got {type(v).__name__}")
    elif kind == "coord":
        check_object(v, "Coordinate", path, enums, rep)
        if isinstance(v, dict) and is_num(v.get("latitude")) and is_num(v.get("longitude")):
            lat, lon = v["latitude"], v["longitude"]
            if not (LAT_RANGE[0] <= lat <= LAT_RANGE[1] and LON_RANGE[0] <= lon <= LON_RANGE[1]):
                rep.error(path, f"coordinate {lat},{lon} outside {LAT_RANGE} / {LON_RANGE}")
    elif kind.startswith("enum:"):
        allowed = enums[kind[5:]]
        if not isinstance(v, str) or v not in allowed:
            rep.error(path, f"{v!r} is not a valid {kind[5:]} raw value")
    elif kind.startswith("obj:"):
        check_object(v, kind[4:], path, enums, rep)
    elif kind.startswith("arr:"):
        if not isinstance(v, list):
            rep.error(path, f"expected array, got {type(v).__name__}")
            return
        for i, item in enumerate(v):
            check_value(item, kind[4:], f"{path}[{i}]", enums, rep)
    else:  # pragma: no cover - programming error
        raise ValueError(kind)


def check_object(obj: object, tname: str, path: str, enums: dict[str, set[str]], rep: Report) -> None:
    if not isinstance(obj, dict):
        rep.error(path, f"expected {tname} object, got {type(obj).__name__}")
        return
    schema = SCHEMA[tname]
    for key, (kind, required) in schema.items():
        if key not in obj or obj[key] is None:
            if required:
                rep.error(path, f"missing required key '{key}' ({tname})")
            continue
        check_value(obj[key], kind, f"{path}.{key}", enums, rep)
    for key in obj:
        if key not in schema:
            rep.error(path, f"unknown key '{key}' — Swift would silently ignore it ({tname})")


# ---------------------------------------------------------------------------
# Domain checks
# ---------------------------------------------------------------------------

def magnetic_variation(lat: float, lon: float, when: datetime | None = None) -> float:
    """SkyCore `BeneluxMagneticModel` (linear WMM approximation), degrees east."""
    when = when or datetime.now(timezone.utc)
    years = when.timestamp() / (365.25 * 86_400) + 1970 - 2025.0
    return 2.2 + 0.33 * (lon - 4.35) + 0.05 * (lat - 50.85) + 0.17 * years


def angle_diff(a: float, b: float) -> float:
    d = abs(a - b) % 360.0
    return min(d, 360.0 - d)


def com_channel_ok(mhz: float) -> bool:
    """Valid 25 kHz frequency or 8.33 kHz channel name (x.x05/x.x10/x.x15 …)."""
    khz = round(mhz * 1000)
    return abs(mhz * 1000 - khz) < 1e-6 and khz % 5 == 0 and khz % 25 in (0, 5, 10, 15)


def check_frequency(f: dict, path: str, rep: Report) -> None:
    mhz, ftype = f.get("mhz"), f.get("type")
    if not is_num(mhz):
        return
    if not 108.0 <= mhz <= 137.0:
        rep.error(path, f"{mhz} MHz outside the 108–137 MHz VHF band")
    elif mhz < 117.975:
        rep.warn(path, f"{mhz} MHz is in the navigation sub-band (COM starts at 118.000)")
    elif not com_channel_ok(mhz):
        rep.error(path, f"{mhz} is not a valid 25 kHz frequency or 8.33 kHz channel name")
    name = f.get("name")
    if ftype in ("TWR", "GND", "APP", "AFIS", "RADIO", "INFO") and not name:
        rep.warn(path, "frequency has no call-sign name")


def dme_channel(mhz: float) -> str | None:
    hundredths = round(mhz * 100)
    if not 10800 <= hundredths <= 11795 or hundredths % 5:
        return None
    suffix = "Y" if hundredths % 10 == 5 else "X"
    tenths = (hundredths - (5 if suffix == "Y" else 0)) // 10
    if tenths < 1120:
        ch = 17 + tenths - 1080
    elif tenths <= 1122:
        ch = 57 + tenths - 1120
    else:
        ch = 70 + tenths - 1123
    return f"{ch}{suffix}"


def check_navaid(n: dict, path: str, rep: Report) -> None:
    ntype, f = n.get("type"), n.get("frequency")
    if not is_num(f):
        return
    if ntype == "NDB":
        if not 190 <= f <= 1750:
            rep.error(path, f"NDB frequency {f} kHz outside 190–1750 kHz")
    elif ntype in ("DME", "TACAN") and f == 0:
        pass  # channel-only station
    else:
        if not 108.0 <= f <= 117.95:
            rep.error(path, f"{ntype} frequency {f} MHz outside 108.00–117.95 MHz")
        else:
            hundredths = round(f * 100)
            if abs(f * 100 - hundredths) > 1e-6 or hundredths % 5:
                rep.error(path, f"{f} MHz is not on the 50 kHz VOR raster")
            elif ntype in ("VOR", "VOR/DME", "DVOR", "DVOR/DME", "VORTAC") and hundredths < 11200 \
                    and (hundredths // 10) % 2 == 1:
                rep.error(path, f"{f} MHz: odd tenths below 112 MHz are ILS localiser channels, not VOR")
    ch = n.get("channel")
    if isinstance(ch, str) and is_num(f) and ntype != "NDB":
        expected = dme_channel(f)
        if expected and ch != expected:
            rep.error(path, f"DME channel {ch} does not pair with {f} MHz (expected {expected})")
    if not re.fullmatch(r"[A-Z0-9]{1,4}", str(n.get("ident", ""))):
        rep.error(path, f"ident {n.get('ident')!r} is not 1–4 upper-case letters/digits")


IDENT_RE = re.compile(r"^(\d{2})([LRC]?)$")


def check_runway(rwy: dict, airport: dict, path: str, rep: Report) -> None:
    ends = rwy.get("ends") or []
    designator = rwy.get("designator", "")
    idents = [e.get("ident") for e in ends if isinstance(e, dict)]
    if len(ends) not in (1, 2):
        rep.error(path, f"runway must have 1 or 2 ends, has {len(ends)}")
    if "/".join(str(i) for i in idents) != designator:
        rep.error(path, f"designator {designator!r} does not match end idents {idents}")
    length, width = rwy.get("lengthM"), rwy.get("widthM")
    if is_num(length) and not 100 <= length <= 5000:
        rep.error(path, f"implausible runway length {length} m")
    if is_num(width) and not 5 <= width <= 80:
        rep.error(path, f"implausible runway width {width} m")
    coord = airport.get("coordinate") or {}
    lat, lon = coord.get("latitude"), coord.get("longitude")
    var = magnetic_variation(lat, lon) if is_num(lat) and is_num(lon) else 2.0
    numbers, suffixes, headings = [], [], []
    for k, end in enumerate(ends):
        if not isinstance(end, dict):
            continue
        epath = f"{path}.ends[{k}]"
        m = IDENT_RE.match(str(end.get("ident", "")))
        if not m or not 1 <= int(m.group(1)) <= 36:
            rep.error(epath, f"runway ident {end.get('ident')!r} is not 01–36 with optional L/R/C")
            continue
        numbers.append(int(m.group(1)))
        suffixes.append(m.group(2))
        th = end.get("trueHeading")
        if is_num(th):
            if not 0 <= th < 360:
                rep.error(epath, f"trueHeading {th} outside [0, 360)")
            magnetic = (th - var) % 360.0
            diff = angle_diff(magnetic, int(m.group(1)) * 10)
            if diff > HEADING_TOLERANCE_DEG:
                rep.error(epath, f"ident {m.group(1)} inconsistent with true heading {th}° "
                                 f"(magnetic ≈ {magnetic:.0f}° with {var:.1f}°E variation, off by {diff:.0f}°)")
            headings.append(th)
        for key in ("toraM", "todaM", "asdaM", "ldaM"):
            if is_num(end.get(key)) and is_num(length) and end[key] > length + 1500:
                rep.warn(epath, f"{key} {end[key]} much longer than the runway ({length} m)")
        if "threshold" in end and isinstance(end["threshold"], dict) and is_num(lat) and is_num(lon):
            t = end["threshold"]
            if is_num(t.get("latitude")) and is_num(t.get("longitude")):
                dist = math.hypot((t["latitude"] - lat) * 60, (t["longitude"] - lon) * 60 * math.cos(math.radians(lat)))
                if dist > 3:
                    rep.error(epath, f"threshold {dist:.1f} NM from the aerodrome reference point")
    if len(numbers) == 2:
        if (numbers[0] + 18 - 1) % 36 + 1 != numbers[1]:
            rep.error(path, f"runway numbers {numbers[0]:02d}/{numbers[1]:02d} are not reciprocal")
        pairs = {("", ""), ("L", "R"), ("R", "L"), ("C", "C")}
        if (suffixes[0], suffixes[1]) not in pairs:
            rep.error(path, f"parallel suffixes {suffixes[0]}/{suffixes[1]} are not reciprocal")
        if len(headings) == 2 and abs(angle_diff(headings[0], headings[1]) - 180) > 3:
            rep.error(path, f"end headings {headings} are not reciprocal")


def segments_intersect(p1, p2, p3, p4) -> bool:
    def orient(a, b, c):
        v = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
        return 0 if abs(v) < 1e-15 else (1 if v > 0 else -1)
    o1, o2, o3, o4 = orient(p1, p2, p3), orient(p1, p2, p4), orient(p3, p4, p1), orient(p3, p4, p2)
    return o1 != o2 and o3 != o4 and 0 not in (o1, o2, o3, o4)


def check_ring(ring: list, path: str, rep: Report) -> None:
    if not isinstance(ring, list) or len(ring) < 4:
        rep.error(path, f"ring needs ≥ 4 points (closed triangle), has {len(ring) if isinstance(ring, list) else '?'}")
        return
    pts = [(c.get("longitude"), c.get("latitude")) for c in ring if isinstance(c, dict)]
    if len(pts) != len(ring) or not all(is_num(x) and is_num(y) for x, y in pts):
        return  # type errors already reported
    if pts[0] != pts[-1]:
        rep.error(path, "ring is not closed (first point != last point)")
        return
    k = math.cos(math.radians(sum(y for _, y in pts) / len(pts)))
    xy = [(x * k, y) for x, y in pts]
    area = 0.5 * sum(xy[i][0] * xy[i + 1][1] - xy[i + 1][0] * xy[i][1] for i in range(len(xy) - 1))
    if abs(area) < 1e-7:
        rep.error(path, "ring has (near) zero area")
    for i in range(len(xy) - 1):
        if xy[i] == xy[i + 1]:
            rep.error(path, f"duplicate consecutive point at index {i}")
    n = len(xy) - 1
    for i in range(n):
        for j in range(i + 2, n):
            if i == 0 and j == n - 1:
                continue  # adjacent through the closing point
            if segments_intersect(xy[i], xy[i + 1], xy[j], xy[j + 1]):
                rep.error(path, f"ring self-intersects (segments {i} and {j})")
                return


def limit_ft(limit: dict) -> float | None:
    ref, v = limit.get("reference"), limit.get("value")
    if not is_num(v):
        return None
    return {"ground": 0.0, "msl": v, "agl": v, "flightLevel": v * 100, "unlimited": math.inf}.get(ref)


def check_unique(items: list, label: str, rep: Report) -> None:
    seen: set = set()
    for i, it in enumerate(items):
        if not isinstance(it, dict):
            continue
        ident = it.get("id")
        if ident in seen:
            rep.error(f"{label}[{i}]", f"duplicate id {ident!r}")
        seen.add(ident)


def check_frequency_list(freqs: list, path: str, rep: Report) -> None:
    seen: set = set()
    for i, f in enumerate(freqs):
        if not isinstance(f, dict):
            continue
        check_frequency(f, f"{path}[{i}]", rep)
        if is_num(f.get("mhz")):
            key = (f.get("type"), f"{f['mhz']:.3f}", f.get("name") or "")
            if key in seen:  # Frequency.id collides → SwiftUI ForEach duplicates
                rep.error(f"{path}[{i}]", f"duplicate Frequency.id {key}")
            seen.add(key)


def check_database(db: object, rep: Report, enums: dict[str, set[str]], seed: bool) -> dict[str, int]:
    check_object(db, "AviationDatabase", "$", enums, rep)
    if not isinstance(db, dict):
        return {}
    counts: dict[str, int] = {}
    for key in ("airports", "navaids", "airspaces", "reportingPoints", "obstacles"):
        items = db.get(key) if isinstance(db.get(key), list) else []
        counts[key] = len(items)
        check_unique(items, f"$.{key}", rep)
        if seed:
            for i, it in enumerate(items):
                if isinstance(it, dict) and it.get("source") != SEED_SOURCE:
                    rep.error(f"$.{key}[{i}]", f"source must be {SEED_SOURCE!r}")
    if seed:
        if db.get("airacCycle") is not None:
            rep.error("$.airacCycle", "seed data must not claim an AIRAC cycle")
        if "generatedAt" in db:
            rep.error("$.generatedAt", "omit generatedAt in the seed (the Date coding strategy is app-defined)")
        prov = db.get("provenance")
        if not isinstance(prov, str) or "NOT FOR NAVIGATION" not in prov.upper():
            rep.error("$.provenance", "provenance must say the data is not for navigation")

    by_icao = {}
    for i, a in enumerate(db.get("airports") or []):
        if not isinstance(a, dict):
            continue
        path = f"$.airports[{i}]({a.get('id')})"
        icao = a.get("icao")
        if icao is not None:
            by_icao[icao] = a
            if not re.fullmatch(r"[A-Z]{4}", str(icao)):
                rep.error(path, f"icao {icao!r} is not 4 upper-case letters")
            if a.get("id") != icao:
                rep.warn(path, "id differs from icao (openAIP merge replaces by id)")
        if a.get("iata") is not None and not re.fullmatch(r"[A-Z]{3}", str(a["iata"])):
            rep.error(path, f"iata {a['iata']!r} is not 3 upper-case letters")
        if not re.fullmatch(r"[A-Z]{2}", str(a.get("country", ""))):
            rep.error(path, f"country {a.get('country')!r} is not an ISO 3166 alpha-2 code")
        elev = a.get("elevationFt")
        if is_num(elev) and not -50 <= elev <= 3000:
            rep.error(path, f"implausible elevation {elev} ft for this region")
        if is_num(a.get("circuitAltitudeFt")) and is_num(elev) and not elev < a["circuitAltitudeFt"] <= elev + 3000:
            rep.error(path, "circuit altitude must be above the aerodrome elevation")
        for key in ("aipURL", "website"):
            if isinstance(a.get(key), str) and not a[key].startswith("https://"):
                rep.error(path, f"{key} must be an https URL")
        if a.get("type") != "military" and a.get("type") != "closed" and not a.get("runways") and seed:
            rep.warn(path, "civil aerodrome without runway data")
        fuel = a.get("fuel") or []
        if len(set(map(str, fuel))) != len(fuel):
            rep.error(path, "duplicate fuel entries")
        designators = set()
        for j, rwy in enumerate(a.get("runways") or []):
            if isinstance(rwy, dict):
                if rwy.get("designator") in designators:  # Runway.id collides
                    rep.error(f"{path}.runways[{j}]", f"duplicate runway designator {rwy.get('designator')!r}")
                designators.add(rwy.get("designator"))
                check_runway(rwy, a, f"{path}.runways[{j}]", rep)
        check_frequency_list(a.get("frequencies") or [], f"{path}.frequencies", rep)

    for i, n in enumerate(db.get("navaids") or []):
        if isinstance(n, dict):
            check_navaid(n, f"$.navaids[{i}]({n.get('ident')})", rep)

    for i, s in enumerate(db.get("airspaces") or []):
        if not isinstance(s, dict):
            continue
        path = f"$.airspaces[{i}]({s.get('id')})"
        if seed and not str(s.get("name", "")).endswith(" (approx.)"):
            rep.error(path, "seed airspace names must end with ' (approx.)'")
        if seed and not s.get("remarks"):
            rep.error(path, "seed airspace needs remarks explaining the approximation")
        polys = s.get("polygons") or []
        if isinstance(polys, list) and not polys:
            rep.error(path, "airspace has no polygon")
        for j, ring in enumerate(polys if isinstance(polys, list) else []):
            check_ring(ring, f"{path}.polygons[{j}]", rep)
        lo, hi = s.get("lower"), s.get("upper")
        if isinstance(lo, dict) and isinstance(hi, dict):
            lo_ft, hi_ft = limit_ft(lo), limit_ft(hi)
            if lo_ft is not None and hi_ft is not None and lo_ft >= hi_ft:
                rep.error(path, f"lower limit ({lo}) is not below upper limit ({hi})")
            if lo.get("reference") == "unlimited":
                rep.error(path, "lower limit cannot be unlimited")
        cls, typ = s.get("airspaceClass"), s.get("type")
        if typ in ("P", "R", "D") and cls != "SUA":
            rep.warn(path, f"special-use area {typ} usually has class SUA, not {cls}")
        act = s.get("activation") or {}
        if typ == "MCTR" and isinstance(act, dict) and act.get("kind") != "militaryHours":
            rep.warn(path, "military CTR activation is usually 'militaryHours'")
        check_frequency_list(s.get("frequencies") or [], f"{path}.frequencies", rep)

    for i, r in enumerate(db.get("reportingPoints") or []):
        if isinstance(r, dict) and r.get("airportICAO") and r["airportICAO"] not in by_icao:
            rep.warn(f"$.reportingPoints[{i}]", f"airportICAO {r['airportICAO']} not in this dataset")
    for i, o in enumerate(db.get("obstacles") or []):
        if isinstance(o, dict) and is_num(o.get("heightAGLFt")) and is_num(o.get("elevationFt")) \
                and o["heightAGLFt"] > o["elevationFt"] + 50:
            rep.error(f"$.obstacles[{i}]", "top elevation (AMSL) lower than height AGL")
    return counts


# ---------------------------------------------------------------------------
# belgium-info.json
# ---------------------------------------------------------------------------

def check_info(info: object, rep: Report, enums: dict[str, set[str]]) -> dict[str, int]:
    if not isinstance(info, dict):
        rep.error("info", "top level must be an object")
        return {}
    required = {"region": str, "fir": str, "transitionAltitudeFt": "num", "emergencyFrequencyMHz": "num",
                "fisFrequencies": list, "links": list, "rules": list}
    for key, kind in required.items():
        v = info.get(key)
        ok = is_num(v) if kind == "num" else isinstance(v, kind)
        if not ok:
            rep.error(f"info.{key}", f"missing or wrong type (expected {kind if kind == 'num' else kind.__name__})")
    for key in info:
        if key not in required:
            rep.warn(f"info.{key}", "unknown key")
    if info.get("fir") != "EBBU":
        rep.error("info.fir", "expected EBBU")
    if info.get("transitionAltitudeFt") != 4500:
        rep.error("info.transitionAltitudeFt", "Brussels FIR transition altitude is 4500 ft")
    if info.get("emergencyFrequencyMHz") != 121.5:
        rep.error("info.emergencyFrequencyMHz", "expected 121.5")
    for i, f in enumerate(info.get("fisFrequencies") or []):
        path = f"info.fisFrequencies[{i}]"
        if not isinstance(f, dict) or set(f) != {"mhz", "type", "name"}:
            rep.error(path, "expected exactly {mhz, type, name}")
            continue
        if f["type"] not in enums["FrequencyType"]:
            rep.error(path, f"{f['type']!r} is not a FrequencyType raw value")
        if not isinstance(f["name"], str) or not f["name"]:
            rep.error(path, "name must be a non-empty string")
        if is_num(f["mhz"]):
            check_frequency(f, path, rep)
        else:
            rep.error(path, "mhz must be a number")
    urls = set()
    for i, link in enumerate(info.get("links") or []):
        path = f"info.links[{i}]"
        if not isinstance(link, dict) or set(link) != {"title", "url", "category"}:
            rep.error(path, "expected exactly {title, url, category}")
            continue
        if not isinstance(link["title"], str) or not link["title"].strip():
            rep.error(path, "title must be a non-empty string")
        if not isinstance(link["url"], str) or not re.fullmatch(r"https://[A-Za-z0-9.-]+\.[a-z]{2,}(/\S*)?", link["url"]):
            rep.error(path, f"url {link.get('url')!r} must be an absolute https URL")
        elif link["url"] in urls:
            rep.error(path, f"duplicate url {link['url']}")
        urls.add(link.get("url"))
        if link["category"] not in INFO_LINK_CATEGORIES:
            rep.error(path, f"category {link['category']!r} not in {sorted(INFO_LINK_CATEGORIES)}")
    titles = set()
    for i, rule in enumerate(info.get("rules") or []):
        path = f"info.rules[{i}]"
        if not isinstance(rule, dict) or set(rule) != {"title", "body"}:
            rep.error(path, "expected exactly {title, body}")
            continue
        if not all(isinstance(rule[k], str) and rule[k].strip() for k in ("title", "body")):
            rep.error(path, "title and body must be non-empty strings")
        elif rule["title"] in titles:
            rep.error(path, f"duplicate rule title {rule['title']!r}")
        titles.add(rule.get("title"))
    return {"fisFrequencies": len(info.get("fisFrequencies") or []), "links": len(info.get("links") or []),
            "rules": len(info.get("rules") or [])}


# ---------------------------------------------------------------------------

def load_json(path: Path, rep: Report) -> object | None:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        rep.error(str(path), "file not found")
    except (json.JSONDecodeError, UnicodeDecodeError) as e:
        rep.error(str(path), f"invalid JSON: {e}")
    return None


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Validate SkyControl seed / AviationDatabase JSON.")
    parser.add_argument("database", nargs="?", type=Path, help="AviationDatabase JSON (default: bundled belgium.json)")
    parser.add_argument("--seed", action="store_true",
                        help="apply seed-only rules (source string, ' (approx.)' names, no AIRAC) to DATABASE")
    args = parser.parse_args(argv[1:])
    enums, notes = load_enums()
    for n in notes:
        print(f"note: {n}")
    rep = Report()
    db_path = args.database or RESOURCES / "belgium.json"
    seed = args.seed or args.database is None or db_path.name == "belgium.json"
    db = load_json(db_path, rep)
    counts = check_database(db, rep, enums, seed) if db is not None else {}
    info_counts: dict[str, int] = {}
    if args.database is None:
        info = load_json(RESOURCES / "belgium-info.json", rep)
        if info is not None:
            info_counts = check_info(info, rep, enums)
        if (RESOURCES / "placeholder.json").exists():
            rep.warn("Resources", "placeholder.json should be deleted")

    for w in rep.warnings:
        print(f"warning: {w}")
    for e in rep.errors:
        print(f"error: {e}")
    if counts:
        rings = sum(len(r) for s in (db.get("airspaces") or []) if isinstance(s, dict)
                    for r in (s.get("polygons") or []) if isinstance(r, list))
        runways = sum(len(a.get("runways") or []) for a in (db.get("airports") or []) if isinstance(a, dict))
        freqs = sum(len(a.get("frequencies") or []) for a in (db.get("airports") or []) if isinstance(a, dict))
        by_type: dict[str, int] = {}
        for a in db.get("airports") or []:
            if isinstance(a, dict):
                by_type[str(a.get("type"))] = by_type.get(str(a.get("type")), 0) + 1
        print(f"{db_path.name}: {counts.get('airports', 0)} airports "
              f"({', '.join(f'{k} {v}' for k, v in sorted(by_type.items()))}), {runways} runways, "
              f"{freqs} aerodrome frequencies, {counts.get('navaids', 0)} navaids, "
              f"{counts.get('airspaces', 0)} airspaces ({rings} ring points), "
              f"{counts.get('reportingPoints', 0)} reporting points, {counts.get('obstacles', 0)} obstacles")
    if info_counts:
        print(f"belgium-info.json: {info_counts['fisFrequencies']} FIS frequencies, {info_counts['links']} links, "
              f"{info_counts['rules']} rules")
    print(f"{len(rep.errors)} error(s), {len(rep.warnings)} warning(s)")
    return 1 if rep.errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
