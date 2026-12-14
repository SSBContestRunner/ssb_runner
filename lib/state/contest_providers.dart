import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/platform/input/immersive_input.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/training/session_review.dart';

final contestInputHandlerProvider = Provider<ContestInputHandler>(
  (ref) => ContestInputHandler(),
);

final contestDataManagerProvider = Provider<ContestDataManager>((ref) {
  return ContestDataManager(
    audioLoader: ref.watch(audioLoaderProvider),
    audioPlayer: ref.watch(audioPlayerProvider),
    appSettings: ref.watch(appSettingsProvider),
    appDatabase: ref.watch(appDatabaseProvider),
    callsignLoader: ref.watch(callsignLoaderProvider),
    dxccManager: ref.watch(dxccManagerProvider),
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

final currentRunIdProvider = NotifierProvider<CurrentRunIdNotifier, String>(
  CurrentRunIdNotifier.new,
);

class CurrentRunIdNotifier extends Notifier<String> {
  @override
  String build() {
    final manager = ref.watch(contestManagerProvider);
    final subscription = manager.contestRunIdStream.listen((runId) {
      if (ref.mounted) {
        state = runId;
      }
    });
    ref.onDispose(() => unawaited(subscription.cancel()));
    return '';
  }
}

final activeContestTypeProvider =
    NotifierProvider<ActiveContestTypeNotifier, ContestType?>(
      ActiveContestTypeNotifier.new,
    );

class ActiveContestTypeNotifier extends Notifier<ContestType?> {
  @override
  ContestType? build() {
    final manager = ref.watch(contestManagerProvider);
    final subscription = manager.contestTypeStream.listen((contestType) {
      if (ref.mounted) {
        state = contestType;
      }
    });
    ref.onDispose(() => unawaited(subscription.cancel()));
    return manager.contestType;
  }
}

final sessionElapsedProvider =
    NotifierProvider<SessionElapsedNotifier, Duration>(
      SessionElapsedNotifier.new,
    );

class SessionElapsedNotifier extends Notifier<Duration> {
  @override
  Duration build() {
    final timer = ref.watch(contestTimerProvider);
    final subscription = timer.elapseTimeStream.listen((elapsed) {
      if (ref.mounted) {
        state = elapsed;
      }
    });
    ref.onDispose(() => unawaited(subscription.cancel()));
    return Duration.zero;
  }
}

/// Raw and verified score of the current run, reset whenever the run id
/// changes and re-bound to that run's own `ScoreManager`.
class SessionScoreState {
  const new({required this.rawScore, required this.verifiedScore});

  new initial()
    : rawScore = ScoreData(count: 0, multiple: 0, score: 0),
      verifiedScore = ScoreData(count: 0, multiple: 0, score: 0);

  final ScoreData rawScore;
  final ScoreData verifiedScore;

  SessionScoreState copyWith({ScoreData? rawScore, ScoreData? verifiedScore}) {
    return SessionScoreState(
      rawScore: rawScore ?? this.rawScore,
      verifiedScore: verifiedScore ?? this.verifiedScore,
    );
  }
}

final sessionScoreProvider =
    NotifierProvider<SessionScoreNotifier, SessionScoreState>(
      SessionScoreNotifier.new,
    );

class SessionScoreNotifier extends Notifier<SessionScoreState> {
  @override
  SessionScoreState build() {
    final runId = ref.watch(currentRunIdProvider);
    final manager = ref.watch(contestManagerProvider);
    StreamSubscription<ScoreData>? rawSubscription;
    StreamSubscription<ScoreData>? verifiedSubscription;
    ref.onDispose(() {
      unawaited(rawSubscription?.cancel());
      unawaited(verifiedSubscription?.cancel());
    });

    final scoreManager = runId.isEmpty
        ? null
        : manager.contestRunningManager?.scoreManager;
    if (scoreManager != null) {
      rawSubscription = scoreManager.rawScoreDataStream.stream.listen((raw) {
        if (ref.mounted) {
          state = state.copyWith(rawScore: raw);
        }
      });
      verifiedSubscription = scoreManager.verifiedScoreDataStream.stream.listen(
        (verified) {
          if (ref.mounted) {
            state = state.copyWith(verifiedScore: verified);
          }
        },
      );
    }
    return SessionScoreState.initial();
  }
}

/// Rolling QSO rate in QSOs per hour, or null when it cannot be measured yet.
final qsoSpeedProvider = NotifierProvider<QsoSpeedNotifier, double?>(
  QsoSpeedNotifier.new,
);

class QsoSpeedNotifier extends Notifier<double?> {
  double? _last;

  @override
  double? build() {
    final elapsed = ref.watch(sessionElapsedProvider);
    final manager = ref.watch(contestManagerProvider);
    unawaited(_update(elapsed, manager));
    return _last;
  }

  Future<void> _update(Duration elapsed, ContestManager manager) async {
    final totalSeconds = elapsed.inSeconds;

    if (totalSeconds == 0) {
      _emit(null);
      return;
    }

    final qsoTimes = await manager.recentCurrentRunQsoTimes();
    final qsoCount = qsoTimes.length;
    if (!ref.mounted) {
      return;
    }
    if (qsoCount == 0) {
      _emit(null);
      return;
    }
    // The first contacts use elapsed practice time. Once five intervals exist,
    // display a rolling five-QSO rate rather than a diluted session rate.
    final measuredSeconds = qsoCount >= 6
        ? qsoTimes.last - qsoTimes.first
        : totalSeconds;
    if (measuredSeconds <= 0) {
      return;
    }
    final measuredQsos = qsoCount >= 6 ? 5 : qsoCount;
    _emit(measuredQsos / measuredSeconds * 3600);
  }

  void _emit(double? value) {
    _last = value;
    if (ref.mounted) {
      state = value;
    }
  }
}

/// Most recent completed review, shown by the training-review overlay.
final sessionReviewProvider =
    NotifierProvider<SessionReviewNotifier, TrainingRunReview?>(
      SessionReviewNotifier.new,
    );

class SessionReviewNotifier extends Notifier<TrainingRunReview?> {
  @override
  TrainingRunReview? build() {
    final manager = ref.watch(contestManagerProvider);
    final subscription = manager.reviewStream.listen((review) {
      if (ref.mounted) {
        state = review;
      }
    });
    ref.onDispose(() => unawaited(subscription.cancel()));
    return null;
  }

  void dismiss() {
    state = null;
  }
}

/// True while the first voice clips are still being prepared.
final audioWarmUpProvider = NotifierProvider<AudioWarmUpNotifier, bool>(
  AudioWarmUpNotifier.new,
);

class AudioWarmUpNotifier extends Notifier<bool> {
  @override
  bool build() {
    final loader = ref.watch(audioLoaderProvider);
    void listener() {
      state = loader.warmingUp.value;
    }

    loader.warmingUp.addListener(listener);
    ref.onDispose(() => loader.warmingUp.removeListener(listener));
    return loader.warmingUp.value;
  }
}
