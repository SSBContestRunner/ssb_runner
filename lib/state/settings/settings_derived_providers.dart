import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/settings/settings_readiness.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings/settings_state_providers.dart';
import 'package:ssb_runner/state/settings/training_options.dart';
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
    return TrainingOptions(
      run: TrainingRunOptions(
        mode: TrainingMode.fromId(run.modeId),
        duration: run.configuredDurationMinutes ?? settings.contestDuration,
        difficulty: TrainingDifficulty.fromId(run.difficultyId),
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
        difficulty: TrainingDifficulty.fromId(settings.effectiveDifficultyId),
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
      difficulty: TrainingDifficulty.fromId(settings.effectiveDifficultyId),
    ),
    audio: TrainingAudioOptions(
      phonicType: settings.phonicType,
      incomingAccent: settings.incomingAccent,
      volume: settings.audioVolume,
    ),
  );
});

/// Whether the next run can start. Active sessions never re-evaluate settings,
/// so editing them mid-run cannot disturb the status chip.
final settingsReadinessProvider = Provider<List<SettingsIssue>>((ref) {
  final phase = ref.watch(sessionPhaseProvider);
  if (phase != ContestSessionPhase.idle) {
    return const [];
  }
  final dxccManager = ref.watch(dxccManagerProvider);
  ref.watch(settingsStateProvider);
  return checkSettingsReadiness(
    settings: ref.read(appSettingsProvider),
    dxccManager: dxccManager,
  );
});

/// Frozen duration shown by the timer and the progress bar. A live run keeps
/// the duration it started with, so a settings edit cannot re-scale it.
final sessionTotalDurationProvider = Provider<Duration>((ref) {
  final phase = ref.watch(sessionPhaseProvider);
  final timer = ref.watch(contestTimerProvider);
  final options = ref.watch(trainingOptionsProvider);
  final challenge = ref.watch(pendingChallengeProvider);
  final frozen = timer.totalDuration;
  if (phase != ContestSessionPhase.idle && frozen > Duration.zero) {
    return frozen;
  }
  final standbyMinutes = challenge?.durationMinutes ?? options.duration;
  return Duration(minutes: standbyMinutes);
});
