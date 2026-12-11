[English](console-and-controls.md) | [简体中文](console-and-controls.zh-CN.md)

[SSB Runner](../../README.md) › Features

# Console and controls

## Layout

The desktop UI is the **A Console** layout:

- top bar with the contest, mode, difficulty and version;
- QSO log card;
- single-row QSO console with call, RST, sent exchange and received exchange;
- session card with the timer, rate, score and start/pause controls;
- contest-rules card;
- settings drawer with four tabs: **Contest & station**, **Training**,
  **Audio** and **System**.

The window opens at its minimum content size and remembers the last normal
window size.

## Themes and languages

- Light and dark themes use the "Clear Sky" palette. The choice is persisted.
- The interface is available in **English**, **简体中文**, **繁體中文** and
  **日本語**. **Auto** follows the system language and can be overridden in
  Settings.
- Contest names and standard radio abbreviations stay untranslated.

## Start readiness and rules

The session card shows whether a run can start:

- **Ready** — all required settings are present.
- **Running** — a session is in progress.
- **Pending** — one or more settings are missing.

Tapping a pending chip lists every blocker with its settings path. Selecting a
blocker opens the owning tab and focuses the field. Contest rules are available
from the Contest settings section header, including during a run.

## Function keys

Function keys are **key-centric F1–F12** with explicit **Spare** slots.

- Each command must use a different function key.
- If a stored configuration assigns one action to several keys, the lowest F
  key keeps the action and the rest become Spare.
- Invalid actions are cleared. A one-time notice explains an automatic repair.
- Actions already assigned to another key are greyed out in the picker with an
  "already used by Fx" note.
- Function keys and fixed shortcuts accept **bare keys only**; Ctrl, Alt, Meta
  and Shift are ignored.
- **F12** clears only the operator input. It does not play audio, change state,
  write a QSO or add a log entry.
- **F1** abandons an in-flight QSO and requeues the station.
- **`;`** transmits his call and our serial once, with no second clip queued
  behind it, and shows a hint when the phase cannot use it. As a manual key it
  never changes the input focus.
- **Esc** stops our transmission and returns a report that is still being sent
  to the phase it started from, so a mistyped callsign can be corrected.
- Editing the callsign while copying his serial and pressing Enter, `;` or F5
  re-sends the report addressed to the new callsign and rebases what he answers.
- **F5** transmits the copied callsign; once it finishes, the round advances
  with that callsign as the new baseline.
- **F2** transmits only our serial and then lets him repeat his.
- **F3** signs a QSO off when both fields are filled (otherwise it only plays
  `TU QRZ`); **F4** plays our callsign (and pounces a Search & Pounce CQ when a
  call is copied); **F6** plays the "worked before" clip. None of them interrupt
  a running report or sign-off.
- Only **Enter** (ESM) moves the caret to the received exchange field once our
  report finishes. `;`, `F2`, `F5` and the other function keys never change the
  focus: the operator keeps control with `Space` or the mouse.
- Signing off logs the QSO, updates the score and clears both fields
  immediately. `TU QRZ` and the next question follow; `Esc` may stop the
  sign-off clip early without losing the already logged QSO.

Phase hints appear at Beginner difficulty only. They name Enter/Esc and the
on-screen actions instead of hard-coded F keys, so rebinding never makes a hint
point at the wrong control.

## Pause and resume

A timed run can be paused instead of abandoned:

- The clock, input, retry timers and audio freeze in place.
- Resuming shows a 3-2-1 countdown that can be skipped. The run continues from
  the pause point, not from the start of the question.
- The paused console is read-only. Typing, paste and IME input are blocked;
  drafts are kept and the log is read-only.
- **End session** stays available and asks for confirmation. Ending keeps the
  QSOs already logged and discards unfinished questions and remaining time.
- Pause duration and pause count are reported separately from effective
  practice time.
- Enter, Esc, Space, `;` and F1–F12 are handled explicitly while paused so a
  run cannot be lost silently.

## Audio monitoring

A resident monitor watches the output chain:

- CoreAudio on macOS;
- WASAPI on Windows;
- `pactl` / `wpctl` on Linux;
- the SoLoud engine state.

It recognises four faults:

- output muted;
- volume below 10%;
- no output device;
- the audio engine never initialised.

Low volume and mute use different icons. A reading that cannot be taken stays
**unknown** instead of claiming healthy output. Hard faults appear immediately;
entering low volume and leaving an alert wait for a quiet window so dragging the
volume slider does not make the badge flicker.

Before **RUN**, a pre-flight check shows the reason, volume and device with
**Check again**, a shortcut to the system sound settings and **Start anyway**.
Only low volume can be dismissed permanently. During a run, faults appear as
one non-modal toast per reason per session and never pause the clock. Settings
also offer **Play test sound** at the recording's own level.

`SSB_RUNNER_DISABLE_AUDIO=1` turns the monitor off for troubleshooting. On the
web build, the monitor watches the browser audio state instead of the system
mixer.

---

[← Previous: Receiver realism](receiver-realism.md) · [Back to README](../../README.md) · [Next: Review and replay →](review-and-replay.md)
