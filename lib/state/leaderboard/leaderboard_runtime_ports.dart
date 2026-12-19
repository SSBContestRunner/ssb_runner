import 'dart:math';

import 'package:leaderboard_core/leaderboard_core.dart';

/// Audio playback seam of a ranked run.
abstract interface class RankedAudioPort {
  /// Plays the audio for one served question.
  Future<void> playQuestion({
    required String callsign,
    required String exchange,
  });

  /// Stops any playing audio immediately.
  Future<void> stop();
}

/// Default no-op audio port used until a production adapter is injected.
class SilentRankedAudioPort implements RankedAudioPort {
  new();

  @override
  Future<void> playQuestion({
    required String callsign,
    required String exchange,
  }) async {}

  @override
  Future<void> stop() async {}
}

/// Cryptographically strong random source for client-generated identifiers.
abstract interface class LeaderboardRandomPort {
  /// Returns [byteCount] random bytes encoded as lowercase hex.
  String hexBytes(int byteCount);
}

/// Production random source backed by [Random.secure].
class SecureLeaderboardRandomPort implements LeaderboardRandomPort {
  final Random _random = Random.secure();

  @override
  String hexBytes(int byteCount) {
    final buffer = StringBuffer();
    for (var index = 0; index < byteCount; index++) {
      buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}

/// Durable-or-memory markers needed to resume submit/query flows safely.
abstract interface class LeaderboardPendingStore {
  Future<String?> readIssueAttemptId();

  Future<void> writeIssueAttemptId(String? value);

  Future<String?> readPendingRunId();

  Future<void> writePendingRunId(String? value);
}

/// In-memory pending store used as the default and by tests.
class MemoryLeaderboardPendingStore implements LeaderboardPendingStore {
  String? _issueAttemptId;
  String? _pendingRunId;

  @override
  Future<String?> readIssueAttemptId() async => _issueAttemptId;

  @override
  Future<void> writeIssueAttemptId(String? value) async {
    _issueAttemptId = value;
  }

  @override
  Future<String?> readPendingRunId() async => _pendingRunId;

  @override
  Future<void> writePendingRunId(String? value) async {
    _pendingRunId = value;
  }
}

/// Loads the versioned offline content latency manifest.
abstract interface class LeaderboardLatencyLoader {
  Future<ContentLatencyManifest> load();
}

/// Fails loudly until the composition root injects a real manifest loader.
class UnconfiguredLeaderboardLatencyLoader implements LeaderboardLatencyLoader {
  new();

  @override
  Future<ContentLatencyManifest> load() async {
    throw StateError('leaderboard latency manifest loader is not configured');
  }
}

/// Builds the ranked pool used by the local precheck.
abstract interface class LeaderboardPoolLoader {
  Future<List<PoolEntry>> load();
}
