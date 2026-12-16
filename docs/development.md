[English](development.md) | [简体中文](development.zh-CN.md)

[SSB Runner](../README.md) › Development

# Development

## Requirements

- **Flutter 3.50.2 / Dart 3.14**, pinned in `.fvmrc`.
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
