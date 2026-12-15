#!/usr/bin/env python3
"""Static sanity checks for the iOS app sources (which cannot be compiled on Linux).

Catches the cross-file mistakes a compiler would report first:
  * the same top-level type declared twice in the app module (or app + Shared),
  * app types that shadow public SkyKit engine types (confusing, often accidental),
  * public SkyKit type names declared in more than one engine module (ambiguous for the app),
  * files that use a framework's types without importing it (MemberImportVisibility is on),
  * references to `appModel.<controller>` properties that AppModel does not declare.

Usage: python3 scripts/check-app-symbols.py   (exit code 1 when problems are found)
"""
import os
import re
import sys
from collections import defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP_DIRS = ["SkyControl", "Shared", "SkyControlWidgets"]
ENGINE = os.path.join(ROOT, "Packages", "SkyKit", "Sources")

DECL = re.compile(r"^(?:\s*)(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|internal|private|fileprivate|open|final|nonisolated|indirect)\s+)*"
                  r"(struct|class|enum|protocol|actor|typealias)\s+([A-Z][A-Za-z0-9_]*)")
PUBLIC_DECL = re.compile(r"^(?:\s*)(?:@\w+(?:\([^)]*\))?\s+)*(?:public|open)\s+(?:(?:final|indirect|nonisolated)\s+)*"
                         r"(struct|class|enum|protocol|actor|typealias)\s+([A-Z][A-Za-z0-9_]*)")

FRAMEWORK_HINTS = {
    "SwiftUI": [r"\bsome View\b", r"\bView\s*\{", r"@State\b", r"@Binding\b", r"@Environment\b", r"\bText\(", r"\bVStack\b", r"\bHStack\b"],
    "MapKit": [r"\bMKMapView\b", r"\bMKOverlay\b", r"\bMKAnnotation\b", r"\bMKPolygon\b", r"\bMKTileOverlay\b", r"\bMKCoordinateRegion\b"],
    "CoreLocation": [r"\bCLLocation\b", r"\bCLLocationCoordinate2D\b", r"\bCLLocationUpdate\b", r"\bCLServiceSession\b"],
    "UIKit": [r"\bUIColor\b", r"\bUIImage\b", r"\bUIView\b", r"\bUIApplication\b", r"\bUIGraphicsImageRenderer\b"],
    "Charts": [r"\bChart\s*\{", r"\bLineMark\b", r"\bPointMark\b", r"\bAreaMark\b", r"\bBarMark\b", r"\bRuleMark\b"],
    "PDFKit": [r"\bPDFView\b", r"\bPDFDocument\b"],
    "Network": [r"\bNWListener\b", r"\bNWConnection\b", r"\bNWEndpoint\b"],
    "AVFoundation": [r"\bAVSpeechSynthesizer\b", r"\bAVAudioSession\b"],
    "ActivityKit": [r"\bActivity<", r"\bActivityAttributes\b", r"\bActivityContent\b"],
    "WidgetKit": [r"\bWidgetBundle\b", r"\bActivityConfiguration\b", r"\bWidgetConfiguration\b"],
}
# Modules that re-export others for the purposes of this check (SwiftUI exposes CoreGraphics types, etc.)
IMPLIED = {"SwiftUI": {"SwiftUI"}, "MapKit": {"MapKit"}, "UIKit": {"UIKit"}}


def swift_files(dirs):
    for d in dirs:
        base = os.path.join(ROOT, d) if not os.path.isabs(d) else d
        for dp, _, fns in os.walk(base):
            for fn in fns:
                if fn.endswith(".swift"):
                    yield os.path.join(dp, fn)


def strip_comments(src):
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    return re.sub(r"//[^\n]*", "", src)


def top_level_decls(path):
    """Type declarations at brace depth 0 (nested types are fine to repeat)."""
    out = []
    depth = 0
    with open(path, encoding="utf-8") as f:
        src = strip_comments(f.read())
    # remove string literals to keep brace counting sane
    src = re.sub(r'"""(?:.|\n)*?"""', '""', src)
    src = re.sub(r'"(?:\\.|[^"\\\n])*"', '""', src)
    for line in src.splitlines():
        if depth == 0:
            m = DECL.match(line)
            if m:
                out.append((m.group(2), m.group(1)))
        depth += line.count("{") - line.count("}")
        depth = max(depth, 0)
    return out


def top_level_public_decls(path):
    out = []
    depth = 0
    with open(path, encoding="utf-8") as f:
        src = strip_comments(f.read())
    src = re.sub(r'"""(?:.|\n)*?"""', '""', src)
    src = re.sub(r'"(?:\\.|[^"\\\n])*"', '""', src)
    for line in src.splitlines():
        if depth == 0:
            m = PUBLIC_DECL.match(line)
            if m:
                out.append(m.group(2))
        depth += line.count("{") - line.count("}")
        depth = max(depth, 0)
    return out


def main():
    problems = []

    # 1) Engine public names per module
    engine_names = defaultdict(set)
    if os.path.isdir(ENGINE):
        for module in sorted(os.listdir(ENGINE)):
            for path in swift_files([os.path.join(ENGINE, module)]):
                for name in top_level_public_decls(path):
                    engine_names[name].add(module)
    for name, mods in sorted(engine_names.items()):
        if len(mods) > 1:
            problems.append(f"ENGINE CLASH: public type '{name}' declared in several modules: {', '.join(sorted(mods))}")

    # 2) App top-level duplicates (app + Shared form one module; widgets + Shared another)
    for group in (["SkyControl", "Shared"], ["SkyControlWidgets", "Shared"]):
        seen = defaultdict(list)
        for path in swift_files(group):
            for name, kind in top_level_decls(path):
                seen[name].append(os.path.relpath(path, ROOT))
        for name, paths in sorted(seen.items()):
            if len(paths) > 1:
                problems.append(f"DUPLICATE in {'+'.join(group)}: '{name}' declared in {', '.join(paths)}")
            if name in engine_names and group[0] == "SkyControl":
                problems.append(f"SHADOWS ENGINE: app type '{name}' ({paths[0]}) hides SkyKit type from {', '.join(sorted(engine_names[name]))}")

    # 3) Missing imports
    app_decls_all = set()
    for path in swift_files(APP_DIRS):
        for name, _ in top_level_decls(path):
            app_decls_all.add(name)
    for path in swift_files(APP_DIRS):
        with open(path, encoding="utf-8") as f:
            raw = f.read()
        src = strip_comments(raw)
        imports = set(re.findall(r"^\s*(?:@\w+\s+)?import\s+(?:struct\s+|class\s+|enum\s+)?(\w+)", raw, flags=re.M))
        for fw, pats in FRAMEWORK_HINTS.items():
            if fw in imports:
                continue
            if any(re.search(p, src) for p in pats):
                problems.append(f"MISSING IMPORT {fw}: {os.path.relpath(path, ROOT)}")
        # Names declared in this app module shadow engine names, so skip those.
        local_names = set(app_decls_all)
        for name, mods in engine_names.items():
            if name in local_names or len(name) < 4:
                continue
            if re.search(r"(?<![.\w])" + re.escape(name) + r"\s*[(<.\[{]|:\s*\[?" + re.escape(name) + r"\b", src):
                if not (mods & imports):
                    problems.append(f"MISSING IMPORT {'/'.join(sorted(mods))}?: {os.path.relpath(path, ROOT)} uses '{name}'")

    # 4) AppModel controller references
    appmodel = os.path.join(ROOT, "SkyControl", "App", "AppModel.swift")
    if os.path.exists(appmodel):
        with open(appmodel, encoding="utf-8") as f:
            am = strip_comments(f.read())
        props = set(re.findall(r"\b(?:let|var)\s+([a-z][A-Za-z0-9_]*)\s*[:=]", am))
        for path in swift_files(["SkyControl"]):
            with open(path, encoding="utf-8") as f:
                src = strip_comments(f.read())
            for ref in set(re.findall(r"\b(?:appModel|model)\.([a-z][A-Za-z0-9_]*)", src)):
                if ref not in props and not re.search(r"\bfunc\s+" + ref + r"\b", am) and not re.search(r"\b(?:var|func)\s+" + ref + r"\b", src):
                    problems.append(f"UNKNOWN AppModel member '{ref}' used in {os.path.relpath(path, ROOT)}")

    for p in problems:
        print(p)
    print(f"\n{len(problems)} problem(s) found." if problems else "No problems found.")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
