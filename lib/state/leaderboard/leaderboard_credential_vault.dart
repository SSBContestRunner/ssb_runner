import 'package:ssb_runner/platform/leaderboard/leaderboard_credential_store.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_credentials.dart';

/// Session holder that keeps desktop bearer credentials in memory and mirrors
/// every mutation to the OS secure store.
///
/// [save] is fail-closed: when secure storage is unavailable the exception
/// propagates and the cached credentials stay unchanged so callers can refuse
/// to continue as signed in.
class LeaderboardCredentialVault {
  new({required this.store});

  final LeaderboardCredentialStore store;
  LeaderboardCredentials? _credentials;

  LeaderboardCredentials? get credentials => _credentials;
  String? get token => _credentials?.token;
  String? get playerId => _credentials?.playerId;
  String? get publicId => _credentials?.publicId;

  /// Reads the stored credentials, replacing the cached copy.
  Future<LeaderboardCredentials?> load() async {
    final loaded = await store.read();
    _credentials = loaded;
    return loaded;
  }

  /// Persists [credentials] and only then updates the cache.
  Future<void> save(LeaderboardCredentials credentials) async {
    await store.save(credentials);
    _credentials = credentials;
  }

  /// Removes both stored and cached credentials.
  Future<void> clear() async {
    await store.clear();
    _credentials = null;
  }
}
