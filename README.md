[English](README.md) | [简体中文](README.zh-CN.md)

<p align="center">
  <img src="img/logo_128.png" width="96" alt="SSB Runner logo">
</p>

<h1 align="center">SSB Runner</h1>

<p align="center">SSB contest listening and training software</p>

<p align="center">
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases/latest"><img src="https://img.shields.io/github/v/release/SSBContestRunner/ssb_runner?label=release&color=0059BA" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platforms-Windows%20%7C%20macOS%20%7C%20Linux-0059BA" alt="Supported platforms">
  <a href="https://codecov.io/gh/SSBContestRunner/ssb_runner"><img src="https://img.shields.io/codecov/c/github/SSBContestRunner/ssb_runner?color=0059BA" alt="Test coverage"></a>
  <a href="https://sonarcloud.io/summary/new_code?id=SSBContestRunner_ssb_runner"><img src="https://sonarcloud.io/api/project_badges/measure?project=SSBContestRunner_ssb_runner&metric=alert_status" alt="Quality Gate Status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0-blue" alt="License"></a>
</p>

<p align="center">
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases/latest"><strong>Download the latest release</strong></a>
  &nbsp;·&nbsp;
  <a href="https://ssbrunner.com/">Website</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases">All releases</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/SSBContestRunner/ssb_runner/issues/new">Report an issue</a>
</p>

![SSB Runner main console](img/hero-main-en.png)

Inspired by [MorseRunner](https://github.com/w7sst/MorseRunner).

## Download

Desktop releases are available now. The browser build is a release target from
**v0.4.0** and is not part of the current **0.3.x** downloads.

| Platform | Available | Package | Minimum |
| --- | --- | --- | --- |
| Windows x64 | Yes | `.exe` installer / `.zip` portable | Windows 10 version 1607 (build 14393) or later, or Windows 11 |
| macOS (Apple Silicon) | Yes | `.dmg` | macOS 13 Ventura or later |
| Linux x86_64 | Yes | `.deb` / `.AppImage` / `.zip` | glibc 2.35 or later |
| Web (Chromium) | Planned | — | v0.4.0 (desktop Chrome/Edge 100+; phones unsupported) |

### Packages

- **Windows** — the `.exe` is a single-file per-user installer. It installs
  without an admin prompt to `%LOCALAPPDATA%\Programs\SSB_Runner` and adds
  Start menu and uninstall entries. The `.zip` is portable. Both bundle the
  MSVC runtime DLLs.
- **macOS** — the `.dmg` (`-macos-arm64.dmg`) is an Apple Silicon-only app for
  M-series chips. Intel Macs are not supported; use the browser Web build
  (desktop Chrome / Edge 100+) instead.
- **Linux** — the `.deb` installs with `apt` and pulls in the EGL/GLES runtime.
  The `.AppImage` bundles libstdc++ and libgcc but not glibc. Mounting it needs
  FUSE 2 (`libfuse2` / `fusermount`); otherwise run it with
  `--appimage-extract-and-run`. The `.zip` is portable.
- **Web** — a Chromium-only browser build is planned for v0.4.0. It targets
  desktop Chrome or Edge 100+ and Android tablets; phones are blocked at load
  time because the training console needs a physical F1–F12 keyboard.

### Platform notes

- Windows 10 1507/1511 (build 10240/10586) is not supported. On 1607 the
  process is DPI-unaware, so at 125%/150% the UI is bitmap-stretched;
  per-monitor scaling starts with 1703.
- macOS 12 is not supported. Flutter 3.50 builds native assets (sqlite3,
  cnativeapi, flutter_soloud, objective_c) with a fixed macOS 13 deployment
  target, and dyld refuses to load those binaries on an older system.
- macOS desktop builds are Apple Silicon-only (`-macos-arm64.dmg`). Intel Mac
  users should use the browser Web build (desktop Chrome / Edge 100+).

### Verify downloads

Every release publishes a `SHA256SUMS.txt` asset and lists the same SHA-256
fingerprints at the top of the release notes.

- **Linux** — run `sha256sum -c SHA256SUMS.txt` in the download directory.
- **macOS** — run `shasum -a 256 -c SHA256SUMS.txt` in the download directory.
- **Windows** — run `Get-FileHash -Algorithm SHA256 <file>` (or
  `certutil -hashfile <file> SHA256`) and compare the value with the release
  notes.

A matching fingerprint means the file arrived intact. It is not a code
signature, so it does not prove who built the package.

### First launch

Releases are currently **unsigned**:

- **Windows** — SmartScreen may warn about an unknown publisher; choose
  *More info → Run anyway*.
- **macOS** — right-click the app and choose *Open*, or allow it under
  *System Settings → Privacy & Security*.

## Explore the trainer

| Topic | Summary | Read |
| --- | --- | --- |
| Practice formats | Five contests, Run / S&P / Pile-up, three difficulties | [Open](docs/features/practice-formats.md) |
| Receiver realism | Noise bed, QRN/QSB, interference, accents and phonetics | [Open](docs/features/receiver-realism.md) |
| Console and controls | A Console, themes, languages, F1–F12, pause and resume | [Open](docs/features/console-and-controls.md) |
| Review and replay | Session review, per-QSO replay, seed replay checks | [Open](docs/features/review-and-replay.md) |
| Scoring and scope | Penalties, training limits, known limitations | [Open](docs/features/scoring-and-scope.md) |

## Troubleshooting

![SSB Runner crash page](img/crash-page-en.png)

If SSB Runner hits an unhandled error, it opens a full-screen error page. Use
**Export logs** or **Copy diagnostics** to collect evidence. **Send report**
appears when the build has a crash endpoint configured. **Close** returns to
the app.

Log files are written under the application data directory, in `log/`:

- Windows: `%APPDATA%\com.ssbrunner\ssb_runner\log`
- macOS (release builds run sandboxed):
  `~/Library/Containers/com.ssbrunner.app/Data/Library/Application Support/com.ssbrunner.app/log`
  (non-sandboxed debug builds use
  `~/Library/Application Support/com.ssbrunner.app/log`)
- Linux: `~/.local/share/com.ssbrunner.app/log`

The same actions are available from **Settings → System → Diagnostics**.
Please [open an issue](https://github.com/SSBContestRunner/ssb_runner/issues/new)
and attach the exported zip or the relevant log.

---

[Feature documentation](docs/features/practice-formats.md) · [Development](docs/development.md) · [Design notes](docs/design) · [Release notes](docs/release) · [License](LICENSE) · [Website](https://ssbrunner.com/) · [Issues](https://github.com/SSBContestRunner/ssb_runner/issues)
