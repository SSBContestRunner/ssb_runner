[English](practice-formats.md) | [简体中文](practice-formats.zh-CN.md)

[SSB Runner](../../README.md) › Features

# Practice formats

SSB Runner trains the listening and logging loop of an SSB contest. A practice
profile combines a contest ruleset, a training mode, a difficulty and an
optional practice seed.

## Contests

| Contest | You send | They send |
| --- | --- | --- |
| CQ WPX SSB | 59 + serial number | Callsign + serial number |
| CQ WW SSB | 59 + CQ zone | Callsign + CQ zone |
| ARRL DX SSB | W/VE: 59 + state/province; DX: 59 + power | The other side's matching exchange |
| IARU HF SSB | 59 + ITU zone | Callsign + ITU zone |
| JIDX SSB | JA: 59 + prefecture; non-JA: 59 + CQ zone | The other side's matching exchange |

The contest rules are also available in the app from the Contest settings
section, including while a run is in progress.

These five contests are **single-band training profiles**. They are not
Cabrillo-log certification: official multi-band scoring also needs the event's
category, band, date and current rule revision. See
[Scoring and scope](scoring-and-scope.md).

## Training modes

| Mode | What it trains | Behaviour |
| --- | --- | --- |
| Run | Calling CQ and working callers in sequence | Callers answer one at a time |
| S&P | Search and pounce | Find and work one station at a time |
| Pile-up | Pulling one station out of overlapping callers | Callers answer at once; pull a station by full or partial callsign |

Pile-up uses several callers with different speeds, timbres and offsets. The
difficulty controls how many competitors answer and how close together they
start.

## Difficulty

Three official presets are built in:

| Difficulty | Playback speed | Design target SNR | QSB depth | Default interference |
| --- | --- | --- | --- | --- |
| Beginner | 1.00× | 20 dB | None | None |
| Standard | 1.08× | 10 dB | 0.10 | Heterodyne whistle, CW, offset speech, adjacent station |
| Advanced | 1.18× | 3 dB | 0.22 | Heterodyne whistle, CW, RTTY, offset speech, adjacent station and splatter |

The target SNR is the design value for the base noise budget; it no longer
decides which interferers are enabled. The receiver noise bed and in-signal
noise have independent switches and share that SNR budget, while QRN and each
station interferer can be toggled and set to weak, medium or strong. See
[Receiver realism](receiver-realism.md) for the noise model.

### Custom profile

Settings › Training › Training environment also offers a single **Custom**
slot next to the three presets:

- **One persistent slot** — derived from any official preset, with the source
  shown beside the title (for example, "Custom (from Standard)"). It stores the
  complete configuration, including the remembered tier of disabled items.
  Selecting Custom again restores the saved values.
- **Grouped editor** — voice speed (0.80×–1.30×), base SNR (0–30 dB), noise bed
  and in-signal noise, QSB / carrier offset / signal variation, speech
  compression, QRN, heterodyne whistle / CW / RTTY / offset speech / adjacent
  station (with leakage and splatter children), and stage hints. Edits go to a
  draft and take effect for the next run only after **Apply**; cancelling or
  collapsing keeps the saved profile.
- **Pile-up only** — station count (2–4), overlap level with its millisecond
  range, weakest caller SNR (6–30 dB), and per-station volume, speed, timbre and
  frequency differences. Changing the station count warns that the question
  sequence may change; overlap only changes the gap between caller starts, not
  letter gaps, per-station settings or questions.
- **Reset and clear interference** — Reset restores the source preset values
  while keeping the custom identity; Clear interference disables the noise bed,
  in-signal noise, QRN, every station interferer, QSB, carrier offset and signal
  variation, keeping speed, compression, pile-up and hints.
- **Read-only state** — while a run, loaded replay or challenge is active the
  effective configuration is read-only; unload it to edit again.
- **Run consistency** — the configuration is resolved once at run start and
  frozen into a snapshot shared by questions, audio, hints, review, replay,
  poster and share. History and share links keep the full effective
  configuration and fingerprint; friend challenges use the v2 share format to
  carry it, while old v1 links still open.

Items that do not apply to the current mode are hidden but keep their values,
and only the effective items are used at run time.

## Practice seeds

A session records two seeds:

- **Question seed** — callsigns, exchanges, pile-up candidates and phonic
  choices.
- **Audio seed** — noise bed, in-signal noise and QSB phase.

Either seed can be locked in Settings so the same questions or the same audio
environment are reused. A completed session also stores its seed so it can be
replayed from the review. Replay verifies that the recording belongs to the
same contest, mode, difficulty and seed; see
[Review and replay](review-and-replay.md).

---

[← Back to README](../../README.md) · [Next: Receiver realism →](receiver-realism.md)
