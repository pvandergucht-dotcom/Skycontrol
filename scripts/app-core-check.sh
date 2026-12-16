#!/usr/bin/env bash
# Compile (and test) the platform-independent part of the iOS app on Linux.
#
# Xcode is the real build, but no Mac is needed to check the app's logic layer:
# every app source file whose imports are limited to Foundation, Observation and
# the SkyKit modules (settings, router, formatting, map models, controllers…) is
# compiled here as a module named `SkyControl`, with the app target's compiler
# settings: Swift 5 language mode, MainActor default isolation, approachable
# concurrency and member import visibility. App test files that import only
# Testing/Foundation/SkyKit (plus `@testable import SkyControl`) run as tests.
#
#   scripts/app-core-check.sh            # build + run the Linux-compatible app tests
#   BUILD_ONLY=1 scripts/app-core-check.sh
#   scripts/app-core-check.sh --list     # show which files are included / skipped
#   scripts/app-core-check.sh -- --filter Planning   # extra args go to `swift test`
#
#   APP_CORE_SCOPE="Planning Weather" scripts/app-core-check.sh
#       Only these folders under SkyControl/Controllers/ (and only the test files
#       SkyControlTests/<Name>*.swift for them, plus AppCoreTests.swift) are
#       included; other controller folders are left out. Lets several people work
#       on different controllers at once without one half-written controller
#       breaking another's build. Each scope gets its own build directory.
#
# Only the SkyKit modules that the included files import (and their dependencies)
# are built. Files that import SwiftUI, UIKit, MapKit, CoreLocation, AVFoundation,
# ActivityKit, Network, Security, … are skipped automatically: keep logic out of them.
set -euo pipefail

IMAGE="${SWIFT_IMAGE:-swift:6.2-noble}"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="${SKYKIT_CACHE:-/tmp/skykit-build}"
SCOPE="${APP_CORE_SCOPE:-}"
SCOPE_KEY=$(echo "${SCOPE:-all}" | tr ' ' '\n' | sort | tr '\n' '-' | sed 's/-$//')
PKG="$CACHE/app-core-$SCOPE_KEY"
mkdir -p "$CACHE"

ENGINE='SkyCore|SkyWeather|SkyNotam|SkyFormats|SkyAircraft|SkyPlanning|SkyFlightPlan|SkyNav|SkyTraffic|SkyData'
ALLOWED="^(Foundation|Observation|Testing|Dispatch|$ENGINE)\$"

LIST=0
EXTRA=()
seen_sep=0
for a in "$@"; do
  if [[ $seen_sep == 1 ]]; then EXTRA+=("$a");
  elif [[ $a == "--" ]]; then seen_sep=1;
  elif [[ $a == "--list" ]]; then LIST=1;
  fi
done

imports_of() {
  grep -E '^[[:space:]]*(@testable[[:space:]]+)?import[[:space:]]+' "$1" \
    | sed -E 's/^[[:space:]]*(@testable[[:space:]]+)?import[[:space:]]+([A-Za-z0-9_]+).*/\2/' || true
}
portable() { # $1 = file; succeeds when every import is allowed
  local bad
  bad=$(imports_of "$1" | grep -Ev "$ALLOWED" | grep -v '^SkyControl$' || true)
  [[ -z $bad ]]
}
in_scope() { # $1 = repo-relative path
  [[ -z $SCOPE ]] && return 0
  if [[ $1 =~ ^SkyControl/Controllers/([^/]+)/ ]]; then
    local name=${BASH_REMATCH[1]}
    for s in $SCOPE; do [[ $s == "$name" ]] && return 0; done
    return 1
  fi
  if [[ $1 =~ ^SkyControlTests/(.+)\.swift$ ]]; then
    local base=${BASH_REMATCH[1]}
    [[ $base == AppCoreTests ]] && return 0
    for s in $SCOPE; do [[ $base == "$s"* ]] && return 0; done
    return 1
  fi
  return 0
}

deps_of() {
  case "$1" in
    SkyCore) echo "" ;;
    SkyData) echo "SkyCore SkyWeather SkyNotam SkyFormats" ;;
    *) echo "SkyCore" ;;
  esac
}

rm -rf "$PKG/Sources" "$PKG/Tests" "$PKG/Package.swift"
mkdir -p "$PKG/Sources/SkyControl" "$PKG/Tests/SkyControlTests"

declare -A NEED=()
add() { local m=$1; [[ -n ${NEED[$m]:-} ]] && return; NEED[$m]=1; for d in $(deps_of "$m"); do add "$d"; done; }
need_imports() { for m in $(imports_of "$1" | grep -E "^($ENGINE)\$" || true); do add "$m"; done; }

included=0; skipped=0; excluded=0
while IFS= read -r f; do
  rel=${f#"$REPO"/}
  if ! in_scope "$rel"; then excluded=$((excluded+1)); [[ $LIST == 1 ]] && echo "  x $rel (out of scope)"; continue; fi
  if portable "$f"; then
    included=$((included+1))
    [[ $LIST == 1 ]] && echo "  + $rel"
    ln -s "/repo/$rel" "$PKG/Sources/SkyControl/$(echo "$rel" | tr '/' '_')"
    need_imports "$f"
  else
    skipped=$((skipped+1))
    [[ $LIST == 1 ]] && echo "  - $rel"
  fi
done < <(find "$REPO/SkyControl" "$REPO/Shared" -name '*.swift' | sort)

tests=0
while IFS= read -r f; do
  rel=${f#"$REPO"/}
  if ! in_scope "$rel"; then [[ $LIST == 1 ]] && echo "  x $rel (out of scope)"; continue; fi
  if portable "$f"; then
    tests=$((tests+1))
    [[ $LIST == 1 ]] && echo "  T $rel"
    ln -s "/repo/$rel" "$PKG/Tests/SkyControlTests/$(echo "$rel" | tr '/' '_')"
    need_imports "$f"
  else
    [[ $LIST == 1 ]] && echo "  t $rel (not portable)"
  fi
done < <(find "$REPO/SkyControlTests" -name '*.swift' | sort)

# Linux stand-ins for Apple-only Foundation APIs (String(localized:), URL dirs, …).
for f in "$REPO"/scripts/app-core-shims/*.swift; do
  ln -s "/repo/scripts/app-core-shims/$(basename "$f")" "$PKG/Sources/SkyControl/_shim_$(basename "$f")"
done

echo "app-core [${SCOPE:-all}]: $included app files compiled, $skipped skipped (platform UI/services), $excluded out of scope, $tests test files; engine modules: ${!NEED[*]}"
[[ $LIST == 1 ]] && exit 0

engine_targets=""; engine_deps=""
for m in "${!NEED[@]}"; do
  ln -s "/repo/Packages/SkyKit/Sources/$m" "$PKG/Sources/$m"
  dl=""; for d in $(deps_of "$m"); do dl+="\"$d\","; done
  res=""; [[ $m == SkyData ]] && res=', resources: [.process("Resources")]'
  engine_targets+="    .target(name: \"$m\", dependencies: [${dl%,}]$res, swiftSettings: [.swiftLanguageMode(.v6)]),"$'\n'
  engine_deps+="\"$m\","
done

test_target=""
if [[ $tests -gt 0 ]]; then
  test_target="    .testTarget(name: \"SkyControlTests\", dependencies: [\"SkyControl\", ${engine_deps%,}], swiftSettings: appSettings),"
fi

cat >"$PKG/Package.swift" <<EOF
// swift-tools-version: 6.2
// Generated by scripts/app-core-check.sh — do not edit.
import PackageDescription

// Mirrors the SkyControl app target in project.yml.
let appSettings: [SwiftSetting] = [
  .swiftLanguageMode(.v5),
  .defaultIsolation(MainActor.self),
  .enableUpcomingFeature("MemberImportVisibility"),
  // SWIFT_APPROACHABLE_CONCURRENCY = YES
  .enableUpcomingFeature("DisableOutwardActorInference"),
  .enableUpcomingFeature("GlobalActorIsolatedTypesUsability"),
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("InferSendableFromCaptures"),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
  name: "SkyControlAppCore",
  defaultLocalization: "en",
  platforms: [.iOS(.v17), .macOS(.v14)],
  targets: [
$engine_targets    .target(name: "SkyControl", dependencies: [${engine_deps%,}], swiftSettings: appSettings),
$test_target
  ]
)
EOF

if [[ ${BUILD_ONLY:-0} == 1 || $tests -eq 0 ]]; then
  CMD="swift build"; [[ $tests -gt 0 ]] && CMD="swift build --build-tests"
else
  CMD="swift test"
fi

if ! docker info >/dev/null 2>&1; then
  (nohup dockerd >"$CACHE/dockerd.log" 2>&1 &)
  for _ in $(seq 1 30); do docker info >/dev/null 2>&1 && break; sleep 1; done
fi

docker run --rm --network host -v "$REPO":/repo -v "$CACHE":/work -w "/work/app-core-$SCOPE_KEY" "$IMAGE" \
  bash -c "$CMD --scratch-path '/work/app-core-$SCOPE_KEY/.build' ${EXTRA[*]:-} 2>&1"
