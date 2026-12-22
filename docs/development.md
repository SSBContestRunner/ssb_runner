[English](development.md) | [简体中文](development.zh-CN.md)

[SSB Runner](../README.md) › Development

# Development

> **License & Contributing**: This repository uses a custom Source-Available Non-Commercial & No-Claude license ([LICENSE](../LICENSE)), NOT an OSI-approved Open Source license. Using Claude / Claude Code to read, analyze, or modify repository content is strictly prohibited. All Pull Requests are governed by the commercial-capable inbound license grant in [CONTRIBUTING.md](../CONTRIBUTING.md).

## Requirements

- **Flutter 3.50.3 / Dart 3.14.3**, pinned in `.fvmrc`.
- **FVM** is recommended so the pinned SDK is used automatically.
- The `assets` git submodule provides callsigns, DXCC data and voice clips.
- Platform toolchains:
  - Windows: Visual Studio with the C++ desktop workload; Inno Setup for the
    installer.
  - macOS: Xcode with the macOS SDK.
  - Linux: GTK 3, GL/EGL and ALSA/PulseAudio development packages.

## Setup

```bash
git clone --recurse-submodules git@github.com:SSBContestRunner/ssb_runner.git
cd ssb_contest_runner
fvm install
fvm flutter pub get
```

If the repository was cloned without submodules:

```bash
git submodule update --init --recursive
```

## Analyze and test

```bash
fvm flutter analyze --fatal-infos
fvm flutter test
```

Info-level lints are gating, so `--fatal-infos` must stay clean.

## Preflight and Git hooks

Enable the repository hooks once per clone; all linked worktrees share the
configuration:

```bash
git config core.hooksPath .githooks
```

- `pre-commit` runs `preflight --fast --staged`: staged Dart formatting,
  analyzer, affected `tool/*` package analysis, `static_checks.dart` and the
  optional local linters for the changed paths. Documentation-only commits
  return immediately.
- `pre-push` runs `preflight --pr`: the full fast gate with the base-ref
  Public API and ratchet checks, followed by the local coverage gate. It runs
  the changed test files with a temporary coverage anchor and enforces
  `PR diff >= 95.0%` and `New files == 100.0%`, printing the exact uncovered
  lines on failure. The base branch is inferred from `origin/main`,
  `origin/dev` or `origin/release/*`; override it with
  `PREFLIGHT_BASE_REF=origin/...`.

Run the same checks manually from `tool/ci`:

```bash
(cd tool/ci && fvm dart run bin/preflight.dart --fast)
(cd tool/ci && fvm dart run bin/preflight.dart --fast --staged)
(cd tool/ci && fvm dart run bin/preflight.dart --pr --base-ref origin/release/v0.5.0)
(cd tool/ci && fvm dart run bin/preflight.dart --pr --all-tests)
```

Use `--all-tests` when a `lib/` change has no matching changed test file. The
local coverage gate intentionally enforces only the PR diff and new-file
thresholds; overall, branch and directory floors need the full suite and stay
enforced by CI.

## Run

```bash
fvm flutter run -d macos
fvm flutter run -d windows
fvm flutter run -d linux
fvm flutter run -d chrome
```

A bare `fvm flutter run -d chrome` runs without COOP/COEP headers and without the
noise-bed worker, which changes audio behaviour (single-threaded SoLoud,
main-thread bed synthesis). Use the matching dev entry instead:

```bash
fvm dart run tool/web/builder/bin/run_web_dev.dart            # incremental worker build + headers
fvm dart run tool/web/builder/bin/run_web_dev.dart --rebuild  # force the worker recompile
```

The web build is a release target from v0.4.0. Desktop packages are built by
the macOS, Windows and Linux runners.

## Build and packaging

- **Web static bundle**: `fvm dart run tool/web/builder/bin/build_web.dart`
- **Fonts**: `python3 tool/build_fonts.py`
- **Voice clips**: from the assets repository (or `assets` submodule) root, run `python3 tool/voice/transcode_voice.py` (see the [assets repository](https://github.com/SSBContestRunner/ssb_runner_assets))
- **Packaging contracts and dry runs**: `tool/packaging/`
- **CI workflow**: [.github/workflows/ci.yml](../.github/workflows/ci.yml)

The packaging dry runs exercise Inno Setup, `dpkg-deb`, `appimagetool` and
`appdmg` before merge. Platform packages and smoke tests are only produced when
the corresponding platform is built.

## Documentation map

- `docs/design/` — implementation designs and state-machine notes.
- `docs/research/` — platform and packaging investigations.
- `docs/release/` — bilingual release notes.
- `docs/features/` — user-facing feature documentation.

Contest rules, scoring and replay behaviour are implemented in
`lib/contest_type/`, `lib/training/` and `lib/contest_run/`.

---

[← Back to README](../README.md)
