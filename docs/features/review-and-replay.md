[English](review-and-replay.md) | [简体中文](review-and-replay.zh-CN.md)

[SSB Runner](../../README.md) › Features

# Review and replay

## Session review

Every completed session is saved to **Past sessions**. The review reports:

- QSO count and duplicates;
- accuracy;
- rate;
- verified score, raw score and corrections;
- call errors and exchange errors;
- duration and effective practice time;
- paused duration and pause count.

A session also records its contest, mode, difficulty and practice seed.

## Per-QSO voice replay

The corrections list can replay the original audio for each corrected QSO:

- Each QSO stores the accent and phonetic directories it was sent with, so the
  replay plays the exact exchange instead of regenerating it.
- Replaying again interrupts the previous clip; the last click wins.
- Replay never disturbs a run. All replay entry points are hidden while a run
  is running or paused.
- Legacy QSOs without accent/phonetic data are marked **No correct value
  (legacy)** and cannot be replayed.

## Replaying a session

Arming a replay from **Past sessions** stores the recorded contest, mode,
difficulty and seed snapshot.

- A recording without the run-start header, or one that does not match the
  armed replay, is refused and the run starts from the current settings.
- Replay reproduces the incoming stations only. You transmit with your current
  station settings.
- Contest, mode and difficulty are locked until the replay is cancelled.
- A replay is not a scheduled task: it starts immediately the next time you
  start training.

Recordings made before the run-start header was introduced cannot prove which
run they belong to, so they are refused rather than replayed with guessed
settings.

---

[← Previous: Console and controls](console-and-controls.md) · [Back to README](../../README.md) · [Next: Scoring and scope →](scoring-and-scope.md)
