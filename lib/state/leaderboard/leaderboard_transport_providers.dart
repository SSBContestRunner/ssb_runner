import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/platform/leaderboard/credential_store.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http_client.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api_client.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_clock_ports.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_credential_vault.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_endpoint.dart';

/// Platform endpoint: same-origin Web paths or configured desktop hosts.
final leaderboardEndpointProvider = Provider<LeaderboardEndpoint?>(
  (ref) => LeaderboardEndpoint.tryForPlatform(),
);

/// Lazily created transport shared by every API call.
final leaderboardHttpClientProvider = Provider<LeaderboardHttpClient>((ref) {
  final client = createLeaderboardHttpClient();
  ref.onDispose(client.close);
  return client;
});

/// OS secure credential store (no-op on the Web).
final leaderboardCredentialStoreProvider = Provider<LeaderboardCredentialStore>(
  (ref) => createLeaderboardCredentialStore(),
);

/// In-memory session cache mirrored to [leaderboardCredentialStoreProvider].
final leaderboardCredentialVaultProvider = Provider<LeaderboardCredentialVault>(
  (ref) => LeaderboardCredentialVault(
    store: ref.watch(leaderboardCredentialStoreProvider),
  ),
);

/// Monotonic clock used for the start anchor and run timeline.
final leaderboardMonotonicClockProvider = Provider<MonotonicClock>(
  (ref) => SystemMonotonicClock(),
);

/// Timer scheduler for polls and backoff retries.
final leaderboardSchedulerProvider = Provider<LeaderboardScheduler>((ref) {
  final scheduler = TimerLeaderboardScheduler();
  ref.onDispose(scheduler.cancelAll);
  return scheduler;
});

/// Concrete Protocol v1 client.
final leaderboardApiClientProvider = Provider<LeaderboardApiClient>((ref) {
  return LeaderboardApiClient(
    http: ref.watch(leaderboardHttpClientProvider),
    endpoint: ref.watch(leaderboardEndpointProvider),
    tokenProvider: () async =>
        ref.read(leaderboardCredentialVaultProvider).token,
    monotonicClock: ref.watch(leaderboardMonotonicClockProvider),
  );
});

/// Interface seam overridden by fakes in controller tests.
final leaderboardApiProvider = Provider<LeaderboardApi>(
  (ref) => ref.watch(leaderboardApiClientProvider),
);
