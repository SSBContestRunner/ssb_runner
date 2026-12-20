[English](receiver-realism.md) | [简体中文](receiver-realism.zh-CN.md)

[SSB Runner](../../README.md) › Features

# Receiver realism

The receiver is modelled in layers, so a quiet beginner exercise and a crowded
advanced pile-up use the same audio path with different parameters.

## Noise and fading

- **Receiver noise bed** — continuous hiss between signals with its own
  switch. When enabled, its level is derived from the configured target SNR
  rather than a hand-tuned gain.
- **In-signal noise** — noise mixed into the voice itself, so weak signals are
  harder to copy without simply lowering the volume; also independently
  switchable.
- **SNR energy budget** — a single-station segment uses normalised speech RMS
  as reference. With both sources enabled, in-signal noise sits 10 dB below the
  target base noise and the remaining power goes to the bed. A single source
  receives the whole budget, and disabling both zeroes them while QRN and
  station interference can still play.
- **QRN** — impulsive static crashes with an independent switch and weak,
  medium or strong tier.
- **QSB** — slow fading of the incoming signal with an independent switch and
  tier; the tier sets both depth and rate.
- **Station interference** — heterodyne whistle, CW, RTTY, offset speech and
  adjacent station each have their own switch and tier, and disabled items
  remember their tier. The adjacent station owns filter leakage and wideband
  splatter children that are disabled and silent while the parent is off.
- **Pile-up** — in pile-up mode only, station count, overlap level, weakest
  caller SNR and per-station volume, speed, timbre and frequency differences
  are adjustable; overlap only changes the gap between caller starts.

Default values for the Beginner, Standard and Advanced presets are listed in
[Practice formats](practice-formats.md#difficulty), and the custom profile
exposes each switch and tier above.

## Incoming accents

The incoming station can use:

- **Auto** — follow the station's DXCC entity. Entities outside the voice-pack coverage use the US accent, and several stations of the same entity may share one accent.
- **US**
- **UK**
- **Japan**
- **Russia**
- **India / SEA**
- **China**

The operator's own voice stays neutral Global. The accent choice is resolved
into an immutable policy at run start, so changing it mid-session cannot alter
the audio of the current run.

## Phonic type

The caller can use:

- **Standard** — the standard phonetic alphabet.
- **Location** — place names.
- **Mixed** — a mixture of both.

The phonic type is part of the question seed, so replaying a session reproduces
the same choices.

## Volume

Incoming-station volume is configurable in Settings. The audio output monitor
also warns when the system output is muted, very quiet or missing; see
[Console and controls](console-and-controls.md#audio-monitoring).

---

[← Previous: Practice formats](practice-formats.md) · [Back to README](../../README.md) · [Next: Console and controls →](console-and-controls.md)
