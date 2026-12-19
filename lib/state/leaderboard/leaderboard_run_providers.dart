import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_pool_builder.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_clock_ports.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_production_ports.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_runtime_ports.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';
import 'package:ssb_runner/training/session_review.dart';

/// Wall clock seam for journal timestamps and window keys.
final leaderboardWallClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Local markers for retry-safe ticket issue and pending-result queries.
///
/// Stored in the platform preferences layer so a restart can still retry the
/// same attempt or query the same pending run; only opaque ids are kept.
final leaderboardPendingStoreProvider = Provider<LeaderboardPendingStore>(
  (ref) => PreferencesLeaderboardPendingStore(),
);

/// CSPRNG source for `issueAttemptId`.
final leaderboardRandomProvider = Provider<LeaderboardRandomPort>(
  (ref) => SecureLeaderboardRandomPort(),
);

/// Production audio port built from the app's shared audio stack.
final leaderboardAudioPortProvider = Provider<RankedAudioPort>((ref) {
  return createLeaderboardAudioPort(
    loader: ref.watch(audioLoaderProvider),
    player: ref.watch(audioPlayerProvider),
    settings: ref.watch(appSettingsProvider),
    dxcc: ref.watch(dxccManagerProvider),
  );
});

/// Backoff budget shared by start and submit retries.
final leaderboardRetryPolicyProvider = Provider<LeaderboardRetryPolicy>(
  (ref) => const LeaderboardRetryPolicy(),
);

/// Offline content latency manifest loaded lazily from the bundled asset.
final leaderboardLatencyLoaderProvider = Provider<LeaderboardLatencyLoader>(
  (ref) => LeaderboardAssetLatencyLoader(),
);

/// Ranked pool loader backed by the bundled callsigns and DXCC table.
final leaderboardPoolLoaderProvider = Provider<LeaderboardPoolLoader>(
  _AppLeaderboardPoolLoader.new,
);

/// Run journal persisted in the existing event log table.
final leaderboardJournalProvider = Provider<RankedJournal>((ref) {
  return RankedJournal(
    ref.watch(appDatabaseProvider),
    clock: ref.watch(leaderboardWallClockProvider),
  );
});

/// Sink receiving the one-time ranked `TrainingRunReview`.
typedef LeaderboardReviewSink = Future<void> Function(TrainingRunReview review);

/// Default sink stores the server-verified review in session history and as a
/// summary-only row in the listening-review catalogue.
final leaderboardReviewSinkProvider = Provider<LeaderboardReviewSink>((ref) {
  return (review) async {
    await ref.read(appSettingsProvider).saveSessionReview(review);
    await ref
        .read(practiceRunSettlementStoreProvider)
        .saveSummaryOnlyRun(review);
    ref.read(listeningReviewRevisionProvider.notifier).bump();
  };
});

final class _AppLeaderboardPoolLoader implements LeaderboardPoolLoader {
  const new(this._ref);

  final Ref _ref;

  @override
  Future<List<PoolEntry>> load() async {
    final builder = RankedPoolBuilder.fromDxcc(
      dxcc: _ref.read(dxccManagerProvider),
    );
    return builder.build(_ref.read(callsignLoaderProvider).callSigns);
  }
}
