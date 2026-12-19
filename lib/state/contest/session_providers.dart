import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest/contest_core_providers.dart';
import 'package:ssb_runner/training/session_review.dart';

final currentRunIdProvider = NotifierProvider<_CurrentRunIdNotifier, String>(
  _CurrentRunIdNotifier.new,
);

class _CurrentRunIdNotifier extends Notifier<String> {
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
    NotifierProvider<_ActiveContestTypeNotifier, ContestType?>(
      _ActiveContestTypeNotifier.new,
    );

class _ActiveContestTypeNotifier extends Notifier<ContestType?> {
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
    NotifierProvider<_SessionElapsedNotifier, Duration>(
      _SessionElapsedNotifier.new,
    );

class _SessionElapsedNotifier extends Notifier<Duration> {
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
class _SessionScoreState {
  const new({required this.rawScore, required this.verifiedScore});

  new initial()
    : rawScore = ScoreData(count: 0, multiple: 0, score: 0),
      verifiedScore = ScoreData(count: 0, multiple: 0, score: 0);

  final ScoreData rawScore;
  final ScoreData verifiedScore;

  _SessionScoreState copyWith({ScoreData? rawScore, ScoreData? verifiedScore}) {
    return _SessionScoreState(
      rawScore: rawScore ?? this.rawScore,
      verifiedScore: verifiedScore ?? this.verifiedScore,
    );
  }
}

final sessionScoreProvider =
    NotifierProvider<_SessionScoreNotifier, _SessionScoreState>(
      _SessionScoreNotifier.new,
    );

class _SessionScoreNotifier extends Notifier<_SessionScoreState> {
  @override
  _SessionScoreState build() {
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
    return _SessionScoreState.initial();
  }
}

/// Rolling QSO rate in QSOs per hour, or null when it cannot be measured yet.
final qsoSpeedProvider = NotifierProvider<_QsoSpeedNotifier, double?>(
  _QsoSpeedNotifier.new,
);

class _QsoSpeedNotifier extends Notifier<double?> {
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

/// Settlement failures so the page can show a recoverable-save notice.
final settlementFailureProvider = StreamProvider<String>((ref) {
  return ref.watch(contestManagerProvider).settlementFailureStream;
});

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
final audioWarmUpProvider = NotifierProvider<_AudioWarmUpNotifier, bool>(
  _AudioWarmUpNotifier.new,
);

class _AudioWarmUpNotifier extends Notifier<bool> {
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
