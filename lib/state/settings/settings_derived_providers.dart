import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/settings/settings_readiness.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings/settings_state_providers.dart';
import 'package:ssb_runner/state/settings/training_options_providers.dart';

export 'package:ssb_runner/state/settings/training_options_providers.dart';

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
