[English](scoring-and-scope.md) | [简体中文](scoring-and-scope.zh-CN.md)

[SSB Runner](../../README.md) › Features

# Scoring and scope

## Scoring

| Situation | Result |
| --- | --- |
| Correct QSO | Scores the contest's point value × multiplier |
| Busted callsign | Charged 2× the QSO's point value |
| Wrong exchange | NIL only; no extra penalty |
| Duplicate QSO | Free; not scored |

A wrong exchange makes the QSO invalid but does not deduct additional points. A
busted callsign is charged in every contest. JIDX has no official log-check
penalty clause, so its 2× rule is a training convention.

The score shown during a run is the **verified** score. Corrections are also
reported so the raw and verified values can be compared.

## Training scope

- The five contests are **single-band training profiles**. They are not
  Cabrillo-log certification: official multi-band scoring also needs the
  event's category, band, date and current rule revision.
- JIDX scoring follows the same 2× convention as the other contests because the
  official rules define no penalty for a busted callsign.
- There is no online leaderboard. Score submission and server-side replay
  verification are not part of this release.

## Known limitations

- **No downgrade.** The database is migrated to schema v7. A `0.2.x` build may
  refuse to open a database written by `0.3.0`; back up or export QSO history
  before switching back.
- **Old recordings cannot prove ownership.** A replay armed from a `0.2.1` or
  earlier recording is refused and the run starts from the current settings.
- **macOS desktop builds require Apple Silicon.** The `-macos-arm64.dmg` app
  supports M-series chips only; Intel Mac users should use the browser Web
  build (desktop Chrome / Edge 100+).
- **Audio warnings depend on the platform probe.** Linux needs `pactl`
  (PulseAudio/PipeWire) or `wpctl`; macOS checks the default output device
  only. If the system exposes neither volume, mute nor a default device, the
  badge stays silent by design.
- **Installers are unsigned.** Windows SmartScreen and macOS Gatekeeper may
  warn on first launch.

---

[← Previous: Review and replay](review-and-replay.md) · [Back to README](../../README.md)
