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

| Difficulty | Playback speed | Design target SNR | QSB depth | Extra interference |
| --- | --- | --- | --- | --- |
| Beginner | 1.00× | 20 dB | None | None |
| Standard | 1.08× | 10 dB | 0.10 | Heterodyne whistle, adjacent-channel babble |
| Advanced | 1.18× | 3 dB | 0.22 | Heterodyne whistle, mains hum, digital hash, adjacent-channel babble |

The target SNR is the design intent. The receiver noise bed, in-signal noise,
QRN rate and all level budgets are derived from it so that the bed, the caller
audio and the operator volume share one budget. See
[Receiver realism](receiver-realism.md) for the noise model.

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
