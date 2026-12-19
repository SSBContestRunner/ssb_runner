import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_asset_latency_loader.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_preferences_pending_store.dart';

Map<String, Object?> _manifestJson() {
  final segments = <String, int>{
    for (final token in kContentLatencySegments.split('')) token: 120,
  };
  return {
    'format': kContentLatencyFormat,
    'contentVersion': kContentVersion,
    'unit': 'ms',
    'allowedAccents': ['US'],
    'allowedSpeeds': [1],
    'maxSpeed': 1,
    'sourceAssets': {
      'digest':
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      'fileCount': 1,
      'byAccent': {
        'US':
            'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      },
    },
    'segments': segments,
    'formula': {
      'answerFloorMs': 100,
      'serveFloorMs': 500,
      'exchangeAudioWidths': {kContestId: 3},
    },
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('asset latency loader parses the bundled manifest JSON', () async {
    String? requested;
    final loader = LeaderboardAssetLatencyLoader(
      readAsset: (key) async {
        requested = key;
        return jsonEncode(_manifestJson());
      },
    );

    final manifest = await loader.load();

    expect(requested, endsWith('content_latency_v1.json'));
    expect(manifest.contentVersion, kContentVersion);
    expect(manifest.segments['A'], 120);
    expect(
      manifest.resolve(callsign: 'JA1ABC', exchange: '001').minServeMs,
      greaterThan(0),
    );
  });

  test('bundled latency manifest asset parses with the core model', () async {
    final manifest = await LeaderboardAssetLatencyLoader().load();

    expect(manifest.contentVersion, kContentVersion);
    expect(manifest.segments.length, greaterThanOrEqualTo(37));
    final resolution = manifest.resolve(callsign: 'K1ABC', exchange: '001');
    expect(resolution.minAnswerMs, greaterThan(0));
    expect(resolution.minAnswerMs, lessThan(resolution.minServeMs));
  });

  test('asset latency loader rejects non-object documents', () async {
    final loader = LeaderboardAssetLatencyLoader(readAsset: (_) async => '[]');

    await expectLater(loader.load(), throwsFormatException);
  });

  test('asset latency loader surfaces missing asset failures', () async {
    final loader = LeaderboardAssetLatencyLoader(
      readAsset: (_) => Future<String>.error(StateError('missing')),
    );

    await expectLater(loader.load(), throwsStateError);
  });

  test('preferences pending store persists and clears both markers', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final store = PreferencesLeaderboardPendingStore();

    expect(await store.readIssueAttemptId(), isNull);
    expect(await store.readPendingRunId(), isNull);
    await store.writeIssueAttemptId('a' * 32);
    await store.writePendingRunId('run_1');
    expect(await store.readIssueAttemptId(), 'a' * 32);
    expect(await store.readPendingRunId(), 'run_1');
    await store.writeIssueAttemptId(null);
    await store.writePendingRunId('');
    expect(await store.readIssueAttemptId(), isNull);
    expect(await store.readPendingRunId(), isNull);
  });

  test('preferences pending store accepts an injected backend', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = SharedPreferencesAsync();
    final store = PreferencesLeaderboardPendingStore(preferences: preferences);

    await store.writePendingRunId('run_2');

    expect(await preferences.getString('leaderboard.pendingRunId'), 'run_2');
    expect(await store.readPendingRunId(), 'run_2');
  });
}
