import 'dart:async';

import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/training_profile.dart';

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
    return noiseBedPrewarmer.claimAudioSeed(settings.difficulty) ??
        settingsQuestionSeed;
  }
  return settingsQuestionSeed;
}

/// Prerenders the receiver floor for the next run while standby is idle.
///
/// Mirrors the seed rules of the next start: an armed replay and a
/// one-shot/locked seed are known ahead of time, otherwise a fresh random
/// candidate is prepared and offered to the next run.
void prepareNoiseBedForNextRun({
  required AppSettings settings,
  required bool Function() isAudioActive,
}) {
  final (difficulty, audioSeed) = _nextFloor(settings);
  unawaited(
    noiseBedPrewarmer.prepare(
      difficulty: difficulty,
      audioSeed: audioSeed,
      isAudioActive: isAudioActive,
    ),
  );
}

/// Difficulty and audio seed the standby floor is rendered for.
(TrainingDifficulty, int) _nextFloor(AppSettings settings) {
  final challenge = settings.pendingChallenge;
  if (challenge != null && challenge.hasKnownDifficulty) {
    return (
      TrainingDifficulty.fromId(challenge.difficultyId),
      challenge.audioSeed,
    );
  }
  final replay = settings.pendingReplay;
  final knownReplay = replay != null && replay.hasKnownDifficulty;
  final difficulty = knownReplay
      ? TrainingDifficulty.fromId(replay.difficultyId)
      : settings.difficulty;
  return (difficulty, knownReplay ? replay.audioSeed : _randomSeed(settings));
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
