import 'package:shared_preferences/shared_preferences.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_runtime_ports.dart';

const String _issueAttemptKey = 'leaderboard.pendingIssueAttemptId';
const String _pendingRunKey = 'leaderboard.pendingRunId';

/// Durable pending markers stored in the platform preferences store.
///
/// Only opaque attempt/run identifiers are persisted here; the recovery code,
/// token and run payload stay outside the business preferences. A restart
/// therefore still lets the client retry the same ticket attempt or query a
/// pending result without re-issuing or re-submitting anything.
class PreferencesLeaderboardPendingStore implements LeaderboardPendingStore {
  new({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _preferences;

  @override
  Future<String?> readIssueAttemptId() =>
      _preferences.getString(_issueAttemptKey);

  @override
  Future<void> writeIssueAttemptId(String? value) =>
      _write(_issueAttemptKey, value);

  @override
  Future<String?> readPendingRunId() => _preferences.getString(_pendingRunKey);

  @override
  Future<void> writePendingRunId(String? value) =>
      _write(_pendingRunKey, value);

  Future<void> _write(String key, String? value) async {
    if (value == null || value.isEmpty) {
      await _preferences.remove(key);
      return;
    }
    await _preferences.setString(key, value);
  }
}
