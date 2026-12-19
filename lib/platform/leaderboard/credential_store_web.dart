import 'package:ssb_runner/platform/leaderboard/leaderboard_credential_store.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_credentials.dart';

export 'leaderboard_credential_store.dart';
export 'leaderboard_credentials.dart';

/// Browser credential store: the session stays in an HttpOnly cookie, so the
/// page never persists or reads a token.
class _WebLeaderboardCredentialStore implements LeaderboardCredentialStore {
  const new();

  @override
  Future<LeaderboardCredentials?> read() async => null;

  @override
  Future<void> save(LeaderboardCredentials credentials) => Future<void>.value();

  @override
  Future<void> clear() => Future<void>.value();
}

/// Creates the browser credential store, which never persists credentials.
LeaderboardCredentialStore createLeaderboardCredentialStore() =>
    const _WebLeaderboardCredentialStore();
