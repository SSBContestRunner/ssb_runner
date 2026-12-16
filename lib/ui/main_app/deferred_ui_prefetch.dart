import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/platform/audio/voice_pack.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/main_page/key_reference_launcher.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet_launcher.dart';

/// Loads the deferred settings and keyboard-reference parts during idle time.
///
/// They are only needed after a user action, but fetching them once the app is
/// interactive removes the first-open delay without delaying the first frame.
/// [audioLoader] and [prepareNoiseBed] are test seams so the two-stage warm-up
/// and its seed rules can be observed without decoding clips or rendering a
/// real receiver floor, which would outlive a widget test.
Future<void> prefetchDeferredUiForSettings(
  AppSettings? settings, {
  AudioLoader Function() audioLoader = AudioLoader.new,
  Future<void> Function(TrainingDifficulty difficulty, int audioSeed)?
  prepareNoiseBed,
}) {
  return SchedulerBinding.instance.scheduleTask(
    () {
      unawaited(prefetchSettingsSheet());
      unawaited(prefetchKeyReferenceDialog());
      // Web production: pull the neutral/common voice packs during idle time
      // so a later RUN starts with zero network RTT.
      unawaited(voicePackRepository.prefetch());
      if (settings != null) {
        _warmUpVoices(settings, audioLoader);
        unawaited(
          _warmNoiseBedForNextRun(
            settings,
            prepareNoiseBed ?? _prepareNoiseBed,
          ),
        );
      }
    },
    Priority.idle,
    debugLabel: 'deferred-ui-prefetch',
  );
}

/// Renders the floor for the next run through the process-wide prewarmer.
Future<void> _prepareNoiseBed(TrainingDifficulty difficulty, int audioSeed) {
  return noiseBedPrewarmer.prepare(
    difficulty: difficulty,
    audioSeed: audioSeed,
  );
}

/// Two-stage silent warm-up (design §2.3.2): the pinned/default accent first,
/// then the remaining voices at low concurrency. Neither stage shows the
/// loading chip, so the standby screen stays quiet.
void _warmUpVoices(AppSettings settings, AudioLoader Function() audioLoader) {
  final defaultAccent = settings.incomingAccent.assetDir ?? 'US';
  final remainingAccents = <String>[
    for (final accent in const <String>['US', 'UK', 'JP', 'IN', 'RU', 'CN'])
      if (accent != defaultAccent) accent,
  ];
  unawaited(
    audioLoader()
        .warmUp(
          AudioWarmUpRequest(
            accentDirs: <String>['Global', defaultAccent],
            phonicType: settings.phonicType,
            progress: const AudioWarmUpProgress(
              stage: 'idle_primary',
              reportProgress: false,
            ),
          ),
        )
        .then((_) {
          return audioLoader().warmUp(
            AudioWarmUpRequest(
              accentDirs: remainingAccents,
              phonicType: settings.phonicType,
              progress: const AudioWarmUpProgress(
                stage: 'idle_secondary',
                reportProgress: false,
              ),
              concurrency: 2,
            ),
          );
        }),
  );
}

/// Renders the next run's receiver floor during the idle standby window.
///
/// Seed rules mirror `ContestManager.startContest`: an armed replay and a
/// one-shot/locked seed are known ahead of time, otherwise a fresh random
/// candidate is prepared and claimed by the next ordinary run.
Future<void> _warmNoiseBedForNextRun(
  AppSettings settings,
  Future<void> Function(TrainingDifficulty difficulty, int audioSeed) prepare,
) {
  final replay = settings.pendingReplay;
  final difficulty = replay != null && replay.hasKnownDifficulty
      ? TrainingDifficulty.fromId(replay.difficultyId)
      : settings.difficulty;

  final int? audioSeed;
  if (replay != null && replay.hasKnownDifficulty) {
    audioSeed = replay.audioSeed;
  } else if (settings.pendingAudioSeed != null) {
    audioSeed = settings.pendingAudioSeed;
  } else if (settings.lockAudioSeed) {
    audioSeed = settings.audioSeed ?? settings.questionSeed;
  } else {
    audioSeed = DateTime.now().microsecondsSinceEpoch & 0x7fffffff;
  }
  if (audioSeed == null) {
    return Future<void>.value();
  }
  return prepare(difficulty, audioSeed);
}
