import 'dart:async';

import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_replay.dart';

/// The audio seed the next run uses.
///
/// A pending snapshot wins, then a locked seed, then a fresh random candidate
/// claimed from the idle pre-warmed floor so the already-rendered noise matches
/// the run exactly.
int resolveAudioSeed(
  AppSettings settings,
  PendingReplay? pendingReplay,
  int settingsQuestionSeed,
) {
  if (settings.pendingAudioSeed != null) {
    return settings.pendingAudioSeed!;
  }
  if (settings.lockAudioSeed) {
    return settings.audioSeed ?? settingsQuestionSeed;
  }
  if (pendingReplay == null) {
    // Ordinary run with a fresh random audio seed: claim the idle-prewarmed
    // candidate so the already-rendered floor matches this run exactly. The
    // claimed seed is still recorded in the metadata and event log, so a
    // replay stays bit-identical (design §2.1.1).
    return noiseBedPrewarmer.claimAudioSeed(
          settings.plannedDifficulty.resolved,
        ) ??
        settingsQuestionSeed;
  }
  return settingsQuestionSeed;
}

/// Prerenders the receiver floor for the next run while standby is idle.
///
/// Mirrors the seed rules of the next start: an armed replay or challenge and
/// a one-shot/locked seed are known ahead of time, otherwise a fresh random
/// candidate is prepared and offered to the next run. The planned difficulty
/// is the same decision the run plan and the settings summary use.
void prepareNoiseBedForNextRun({
  required AppSettings settings,
  required bool Function() isAudioActive,
}) {
  final planned = settings.plannedDifficulty.resolved;
  unawaited(
    noiseBedPrewarmer.prepare(
      difficulty: planned,
      audioSeed: _nextFloorSeed(settings),
      isAudioActive: isAudioActive,
    ),
  );
}

/// Drops any pending standby floor render so it cannot outlive its owner.
void cancelStandbyNoiseBedPrewarm() => noiseBedPrewarmer.cancel();

/// Audio seed the standby floor is rendered for.
int _nextFloorSeed(AppSettings settings) {
  final challenge = settings.pendingChallenge;
  if (challenge != null && challenge.hasKnownDifficulty) {
    return challenge.audioSeed;
  }
  final replay = settings.pendingReplay;
  if (replay != null && replay.hasKnownDifficulty) {
    return replay.audioSeed;
  }
  return _randomSeed(settings);
}

/// A fresh candidate seed, unless the settings pin or lock one.
int _randomSeed(AppSettings settings) {
  if (settings.pendingAudioSeed != null) {
    return settings.pendingAudioSeed!;
  }
  if (settings.lockAudioSeed) {
    return settings.audioSeed ?? settings.questionSeed ?? 0;
  }
  return DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
}
