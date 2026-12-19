import 'package:ssb_runner/platform/leaderboard/leaderboard_credentials.dart';

/// Thrown when secure credential storage cannot be used.
///
/// Callers must refuse to save credentials instead of falling back to
/// plaintext files, preferences or the business database.
class LeaderboardCredentialStoreUnavailable implements Exception {
  const new([this.message = 'secure credential storage unavailable']);

  final String message;

  @override
  String toString() => 'LeaderboardCredentialStoreUnavailable: $message';
}

/// Platform credential store seam.
///
/// [read] returns null when no credential is stored or the stored value is
/// malformed, and throws [LeaderboardCredentialStoreUnavailable] when the
/// storage backend itself cannot be reached.
abstract interface class LeaderboardCredentialStore {
  Future<LeaderboardCredentials?> read();

  Future<void> save(LeaderboardCredentials credentials);

  Future<void> clear();
}
