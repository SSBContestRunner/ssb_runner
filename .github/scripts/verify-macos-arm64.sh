#!/usr/bin/env bash
# Asserts that every Mach-O binary in the packaged macOS bundle is arm64-only
# (no x86_64 slice and no fat binary).
#
# Why this exists: macOS desktop builds are Apple Silicon-only (see
# docs/design/macos_apple_silicon_only_design.md). The Xcode project pins
# ARCHS=arm64 and EXCLUDED_ARCHS=x86_64, and Flutter forwards EXCLUDED_ARCHS to
# SwiftPM and native assets; this script is the proof that no third-party plugin
# or nested dylib reintroduced an x86_64 slice.
#
# Must run from the repository root after `fastforge package` or
# `flutter build macos --release`.

set -euo pipefail

app=$(find build/macos/Build/Products/Release -maxdepth 1 -name '*.app' -print -quit)
[[ -n "$app" ]] || { echo "::error::no .app under build/macos/Build/Products/Release"; exit 1; }
echo "checking $app"

exe="$app/Contents/MacOS/$(basename "$app" .app)"
[[ -x "$exe" ]] || { echo "::error::no executable at $exe"; exit 1; }
[[ -d "$app/Contents/Frameworks" ]] || { echo "::error::no Frameworks directory in $app"; exit 1; }

status=0
checked=0
check_arm64() {
  local bin="$1" archs
  archs=$(lipo -archs "$bin" 2>&1) || true
  if [[ "$archs" == 'arm64' ]]; then
    echo "  ok   $(basename "$bin"): $archs"
  else
    echo "::error::$(basename "$bin") is not arm64-only: $archs"
    status=1
  fi
  checked=$((checked + 1))
}

# Check the main executable explicitly first so a missing binary fails clearly.
check_arm64 "$exe"

# Scan every Mach-O file in the bundle, including nested frameworks and dylibs.
# `file` recognises both thin and fat Mach-O images; `lipo -archs` then reports
# the slices of each one. Flutter emits some frameworks as single-arch fat
# containers, so only the slice list matters: it must be exactly "arm64".
while IFS= read -r -d '' file; do
  [[ "$file" == "$exe" ]] && continue
  kind=$(file -b "$file" 2>/dev/null || true)
  case "$kind" in
    *Mach-O*) check_arm64 "$file" ;;
  esac
done < <(find "$app" -type f -print0)

[[ $checked -ge 1 ]] || { echo "::error::no Mach-O binaries found in $app"; exit 1; }
[[ $status -eq 0 ]] || exit 1
echo "ok: $checked Mach-O binaries are arm64-only"
