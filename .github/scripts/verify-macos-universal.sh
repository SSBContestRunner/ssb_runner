#!/usr/bin/env bash
# Asserts that every Mach-O binary in the packaged macOS bundle is universal
# (arm64 + x86_64).
#
# Why this exists: the bundle is universal only because Xcode's Release
# configuration leaves ARCHS_STANDARD (arm64 + x86_64) in place; nothing in the
# repository pins it, so an ONLY_ACTIVE_ARCH / EXCLUDED_ARCHS change would
# silently drop the x86_64 slice while still building fine on Apple Silicon.
# `lipo` reads both slices without needing Intel hardware.
#
# Replaces the old Intel-runner smoke test, whose VM froze intermittently and
# was cancelled before it could report anything.
#
# Must run from the repository root after `fastforge package`.

set -euo pipefail

app=$(find build/macos/Build/Products/Release -maxdepth 1 -name '*.app' -print -quit)
[[ -n "$app" ]] || { echo "::error::no .app under build/macos/Build/Products/Release"; exit 1; }
echo "checking $app"
status=0
check_universal() {
  local bin="$1" info
  info=$(lipo -info "$bin" 2>&1) || true
  if grep -q 'x86_64' <<<"$info" && grep -q 'arm64' <<<"$info"; then
    echo "  ok   $(basename "$bin"): $info"
  else
    echo "::error::$(basename "$bin") is not universal: $info"
    status=1
  fi
}
exe="$app/Contents/MacOS/$(basename "$app" .app)"
[[ -x "$exe" ]] || { echo "::error::no executable at $exe"; exit 1; }
check_universal "$exe"
# Covers the engine (FlutterMacOS), the plugins, and App.framework -- the Dart AOT
# snapshot is compiled per architecture by two gen_snapshot runs and lipo'd
# together, so it is the piece most likely to drift.
for fw in "$app/Contents/Frameworks"/*.framework; do
  [[ -d "$fw" ]] || continue
  name=$(basename "$fw" .framework)
  # Versioned bundles keep the binary under Versions/A; flat bundles do not.
  bin="$fw/Versions/A/$name"
  [[ -f "$bin" ]] || bin="$fw/$name"
  if [[ -f "$bin" ]]; then
    check_universal "$bin"
  else
    echo "::error::no binary inside $(basename "$fw")"
    status=1
  fi
done
[[ $status -eq 0 ]] || exit 1
