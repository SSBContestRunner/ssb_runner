import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_domain.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';

part 'leaderboard_run_controller_prepare.dart';
part 'leaderboard_run_controller_query.dart';
part 'leaderboard_run_controller_result.dart';
part 'leaderboard_run_controller_running.dart';
part 'leaderboard_run_controller_start.dart';
part 'leaderboard_run_controller_submit.dart';

/// Ranked lobby and run state machine driven by injected ports.
final rankedRunControllerProvider =
    NotifierProvider<RankedRunController, RankedRunState>(
      RankedRunController.new,
    );

class RankedRunController extends Notifier<RankedRunState> {
  final List<RankedServed> _served = <RankedServed>[];
  final List<RankedAnswer> _answers = <RankedAnswer>[];
  RankedTicket? _ticket;
  RankedPack? _pack;
  RankedTimeAnchor? _anchor;
  int? _deadlineMonoMs;
  int? _startedAtServerMs;
  SubmissionPayload? _payload;
  int _previewScore = 0;
  int _previewQsoCount = 0;
  bool _hasPreview = false;
  bool _reviewSaved = false;
  bool _finishRecorded = false;
  bool _submitInFlight = false;
  int _submitAttempts = 0;
  int _startAttempts = 0;
  int _epoch = 0;
  int _pollEpoch = 0;
  LeaderboardScheduler? _scheduler;
  int _lastServedAtMs = 0;

  @override
  RankedRunState build() {
    ref.onDispose(_dispose);
    return const RankedRunState.idle();
  }

  RankedRunState get runState => state;
  set runState(RankedRunState value) => state = value;
  Ref get providerRef => ref;

  RankedRunState get _nextState => runState;
  set _nextState(RankedRunState value) => runState = value;

  RankedRunState _copy({
    RankedRunPhase? phase,
    RankedRunSession? session,
    RankedRunProgress? progress,
    RankedRunOutcome? outcome,
  }) {
    final current = _nextState;
    return RankedRunState(
      phase: phase ?? current.phase,
      session: session ?? current.session,
      progress: progress ?? current.progress,
      outcome: outcome ?? current.outcome,
    );
  }

  void _resetRun() {
    _epoch++;
    _pollEpoch++;
    _scheduler?.cancelAll();
    _clearSensitive();
    _ticket = null;
    _pack = null;
    _anchor = null;
    _deadlineMonoMs = null;
    _startedAtServerMs = null;
    _hasPreview = false;
    _reviewSaved = false;
    _finishRecorded = false;
    _submitInFlight = false;
    _submitAttempts = 0;
    _startAttempts = 0;
    _lastServedAtMs = 0;
  }

  void _clearSensitive() {
    _served.clear();
    _answers.clear();
    _payload = null;
  }

  void _dispose() {
    _epoch++;
    _pollEpoch++;
    _scheduler?.cancelAll();
  }
}

void _scheduleTask(
  RankedRunController c,
  Duration delay,
  Future<void> Function() callback,
) {
  final scheduler = c.providerRef.read(leaderboardSchedulerProvider);
  c._scheduler = scheduler;
  final epoch = c._epoch;
  scheduler.schedule(delay, () async {
    if (!c.providerRef.mounted || c._epoch != epoch) {
      return;
    }
    await callback();
  });
}

LeaderboardApi _api(RankedRunController c) =>
    c.providerRef.read(leaderboardApiProvider);

RankedJournal _journal(RankedRunController c) =>
    c.providerRef.read(leaderboardJournalProvider);

LeaderboardPendingStore _pending(RankedRunController c) =>
    c.providerRef.read(leaderboardPendingStoreProvider);

MonotonicClock _clock(RankedRunController c) =>
    c.providerRef.read(leaderboardMonotonicClockProvider);

LeaderboardRandomPort _random(RankedRunController c) =>
    c.providerRef.read(leaderboardRandomProvider);

RankedAudioPort _audio(RankedRunController c) =>
    c.providerRef.read(leaderboardAudioPortProvider);

LeaderboardRetryPolicy _policy(RankedRunController c) =>
    c.providerRef.read(leaderboardRetryPolicyProvider);

LeaderboardReviewSink _reviewSink(RankedRunController c) =>
    c.providerRef.read(leaderboardReviewSinkProvider);

void _noteFailure(RankedRunController c, LeaderboardOperationFailure failure) {
  c._nextState = c._copy(outcome: RankedRunOutcome(failure: failure));
}

LeaderboardOperationFailure _apiOpFailure(LeaderboardApiFailure failure) =>
    LeaderboardOperationFailure(api: failure);

LeaderboardOperationFailure _clientOpFailure(
  LeaderboardClientFailure failure, {
  String? detail,
}) => LeaderboardOperationFailure(client: failure, detail: detail);
