import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings/settings_state_providers.dart';
import 'package:ssb_runner/state/settings/training_options.dart';
import 'package:ssb_runner/training/difficulty/difficulty_runtime.dart';
import 'package:ssb_runner/training/training_profile.dart';

final effectiveContestProvider = Provider<ContestDefinition>((ref) {
  ref.watch(sessionPhaseProvider);
  final run = ref.watch(contestManagerProvider).activeRun;
  if (run != null) {
    return ContestRegistry.byId(run.contestId);
  }
  return ContestRegistry.byId(
    ref.watch(settingsStateProvider).effectiveContestId,
  );
});

final trainingOptionsProvider = Provider<TrainingOptions>((ref) {
  ref.watch(sessionPhaseProvider);
  final settings = ref.watch(settingsStateProvider);
  final run = ref.watch(contestManagerProvider).activeRun;
  if (run != null) {
    final difficulty =
        restoreSessionDifficulty(
          difficultyId: run.difficultyId,
          modeId: run.modeId,
          snapshot: run.difficultySnapshot,
        ) ??
        resolveDifficulty(
          DifficultyPresetRegistry.defaultConfig,
          modeId: run.modeId,
        );
    return TrainingOptions(
      run: TrainingRunOptions(
        mode: TrainingMode.fromId(run.modeId),
        duration: run.configuredDurationMinutes ?? settings.contestDuration,
        difficulty: difficulty,
      ),
      audio: TrainingAudioOptions(
        phonicType: settings.phonicType,
        incomingAccent: IncomingAccent.fromId(run.accentId),
        volume: settings.audioVolume,
      ),
    );
  }

  final challenge = settings.pendingChallenge;
  if (challenge != null) {
    return TrainingOptions(
      run: TrainingRunOptions(
        mode: TrainingMode.fromId(settings.effectiveModeId),
        duration: challenge.durationMinutes,
        difficulty: settings.plannedDifficulty.resolved,
      ),
      audio: TrainingAudioOptions(
        phonicType: settings.phonicType,
        incomingAccent: IncomingAccent.fromId(challenge.accentId),
        volume: settings.audioVolume,
      ),
    );
  }

  return TrainingOptions(
    run: TrainingRunOptions(
      mode: TrainingMode.fromId(settings.effectiveModeId),
      duration: settings.contestDuration,
      difficulty: settings.plannedDifficulty.resolved,
    ),
    audio: TrainingAudioOptions(
      phonicType: settings.phonicType,
      incomingAccent: settings.incomingAccent,
      volume: settings.audioVolume,
    ),
  );
});
