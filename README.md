[English](README.md) | [简体中文](README.zh-CN.md)

<p align="center">
  <img src="img/logo_128.png" width="96" alt="SSB Runner logo">
</p>

<h1 align="center">SSB Runner</h1>

<p align="center">SSB contest listening and training software</p>

<p align="center">
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases/latest"><img src="https://img.shields.io/github/v/release/SSBContestRunner/ssb_runner?label=release&color=0059BA" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platforms-Windows%20%7C%20macOS%20%7C%20Linux%20%7C%20Web-0059BA" alt="Supported platforms">
  <a href="https://codecov.io/gh/SSBContestRunner/ssb_runner"><img src="https://img.shields.io/codecov/c/github/SSBContestRunner/ssb_runner?color=0059BA" alt="Test coverage"></a>
  <a href="https://sonarcloud.io/summary/new_code?id=SSBContestRunner_ssb_runner"><img src="https://sonarcloud.io/api/project_badges/measure?project=SSBContestRunner_ssb_runner&metric=alert_status" alt="Quality Gate Status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Source--Available%20(NC--NoClaude)-blue" alt="License"></a>
</p>

<p align="center">
  <a href="https://app.ssbrunner.com/"><strong>Train in your browser</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases/latest"><strong>Download for desktop</strong></a>
  &nbsp;·&nbsp;
  <a href="https://ssbrunner.com/">Website</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/SSBContestRunner/ssb_runner/releases">All releases</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/SSBContestRunner/ssb_runner/issues/new">Report an issue</a>
</p>

![SSB Runner main console](img/hero-main-en.png)

Inspired by [MorseRunner](https://github.com/w7sst/MorseRunner).

## Web and desktop

[SSB Runner v0.4.0](docs/release/0.4.0-en.md) brings training to the browser.
On web and desktop, you can pick a caller out of a pile-up with a single
letter, share a score poster and challenge a friend to the same session.

| Platform | Get SSB Runner | Requirements |
| --- | --- | --- |
| Web | [Open the web app](https://app.ssbrunner.com/) | Chrome or Edge 100+ on a computer or Android tablet, physical F1–F12 keys |
| Windows x64 | `.exe` installer / `.zip` portable | Windows 10 version 1607 (build 14393) or later, or Windows 11 |
| macOS (Apple Silicon) | `.dmg` | macOS 13 Ventura or later |
| Linux x86_64 | `.deb` / `.AppImage` / `.zip` | glibc 2.35 or later |

### Training in the browser

You can scan a QR code on your phone to save a score poster. Training is
blocked on phones because the console needs a larger screen and a physical
keyboard. Only one tab can run the trainer per site at a time.

Your browser stores training history locally for each site. **Clearing site
data deletes that site's history.** Back up your sessions regularly, especially
before switching from Nightly to the stable web app.

1. On [Nightly](https://nightly.ssbrunner.com/), choose
   **Settings → System → Back up history** and save the file.
2. Open the [stable web app](https://app.ssbrunner.com/). If you already have
   sessions there, back them up separately. **Restoring replaces all history
   on the destination site.**
3. Choose **Settings → System → Restore history**, select the Nightly file,
   check the QSO count and confirm **Replace history**.

### Desktop packages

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

In the browser, use **Export logs** to download the diagnostics before
reloading or closing the tab. Desktop apps write logs to the `log/` folder
in the application data directory.

- Windows: `%APPDATA%\com.ssbrunner\ssb_runner\log`
- macOS (release builds run sandboxed):
  `~/Library/Containers/com.ssbrunner.app/Data/Library/Application Support/com.ssbrunner.app/log`
  (non-sandboxed debug builds use
  `~/Library/Application Support/com.ssbrunner.app/log`)
- Linux: `~/.local/share/com.ssbrunner.app/log`

The same actions are available from **Settings → System → Diagnostics**.
Please [open an issue](https://github.com/SSBContestRunner/ssb_runner/issues/new)
and attach the exported zip or the relevant log.

## License

SSB Runner is distributed under the custom **SSB Runner Source-Available Non-Commercial & No-Claude License v1.0** ([LICENSE](LICENSE)), **not** an OSI-approved Open Source license.

- **Permitted non-commercial use**: Individuals, amateur radio (HAM) hobbyists, non-profit clubs, and accredited educational or non-profit research organizations may view, modify, and compile the source code for free non-commercial use on their own devices.
- **No third-party redistribution or public hosting**: Redistributing pre-compiled binaries/installers/packages or operating public hosted web mirrors (whether free or paid) is prohibited.
- **Commercial rights reserved**: All commercial rights — including official commercial releases (such as planned Steam distribution) and hosted services — are reserved exclusively by `<COPYRIGHT HOLDER>`. For commercial licensing inquiries, contact `<COMMERCIAL_CONTACT>`.
- **No Anthropic / No Claude**: Per Sections 4–5 of [LICENSE](LICENSE), Anthropic and any use of Claude or Claude Code (via CLI, IDE plugin, API, web interface, MCP server, or proxy) to read, analyze, train on, or modify any content of this repository are strictly prohibited.

Please review [CONTRIBUTING.md](CONTRIBUTING.md) before submitting Pull Requests.

---

[Feature documentation](docs/features/practice-formats.md) · [Development](docs/development.md) · [Contributing](CONTRIBUTING.md) · [Design notes](docs/design) · [Release notes](docs/release) · [License](LICENSE) · [Website](https://ssbrunner.com/) · [Issues](https://github.com/SSBContestRunner/ssb_runner/issues)
