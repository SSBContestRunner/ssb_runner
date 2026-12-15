import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/platform/input/immersive_input.dart';
import 'package:ssb_runner/state/app_providers.dart';

final contestInputHandlerProvider = Provider<ContestInputHandler>(
  (ref) => ContestInputHandler(),
);

final contestDataManagerProvider = Provider<ContestDataManager>((ref) {
  return ContestDataManager(
    audio: ContestAudioPorts(
      audioLoader: ref.watch(audioLoaderProvider),
      audioPlayer: ref.watch(audioPlayerProvider),
      appSettings: ref.watch(appSettingsProvider),
    ),
    storage: ContestStoragePorts(
      appDatabase: ref.watch(appDatabaseProvider),
      callsignLoader: ref.watch(callsignLoaderProvider),
      dxccManager: ref.watch(dxccManagerProvider),
    ),
    inputHandler: ref.watch(contestInputHandlerProvider),
  );
});

final contestManagerProvider = Provider<ContestManager>((ref) {
  final manager = ContestManager(
    contestDataManager: ref.watch(contestDataManagerProvider),
  );
  ref.onDispose(manager.dispose);
  return manager;
});

final contestTimerProvider = Provider<ContestTimer>(
  (ref) => ref.watch(contestManagerProvider).contestTimer,
);

/// Current lifecycle phase of the session, seeded synchronously from the
/// manager so the first frame never shows a spurious idle state.
final sessionPhaseProvider =
    NotifierProvider<SessionPhaseNotifier, ContestSessionPhase>(
      SessionPhaseNotifier.new,
    );

class SessionPhaseNotifier extends Notifier<ContestSessionPhase> {
  @override
  ContestSessionPhase build() {
    final manager = ref.watch(contestManagerProvider);
    final subscription = manager.sessionPhaseStream.listen((phase) {
      if (!ref.mounted) {
        return;
      }
      state = phase;
      if (phase == ContestSessionPhase.idle) {
        removeTrainingKeyGuard();
      }
    });
    ref.onDispose(() => unawaited(subscription.cancel()));
    return manager.sessionPhase;
  }
}

/// Whether a run is live. Surfaces that render before boot never call it; the
/// main page is mounted only after `AppBootReady`.
final isContestRunningProvider = Provider<bool>((ref) {
  return ref.watch(sessionPhaseProvider) != ContestSessionPhase.idle;
});
