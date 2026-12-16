[English](receiver-realism.md) | [简体中文](receiver-realism.zh-CN.md)

[SSB Runner](../../README.md) › Features

# Receiver realism

The receiver is modelled in layers, so a quiet beginner exercise and a crowded
advanced pile-up use the same audio path with different parameters.

## Noise and fading

- **Receiver noise bed** — constant hiss between signals. Its level is derived
  from the difficulty's target SNR rather than a hand-tuned gain.
- **In-signal noise** — noise mixed into the voice itself, so weak signals are
  harder to copy without simply lowering the volume.
- **QRN** — impulsive static crashes at a difficulty-dependent rate and peak
  level.
- **QSB** — slow fading of the incoming signal. Beginner has no fading;
  Standard and Advanced add progressively deeper and faster fading.
- **Adjacent-channel interference** — heterodyne whistle, adjacent-channel
  babble, mains hum and digital hash. Which of these appear is set by the
  difficulty.

Difficulty levels and their exact noise, QRN and QSB values are listed in
[Practice formats](practice-formats.md#difficulty).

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
