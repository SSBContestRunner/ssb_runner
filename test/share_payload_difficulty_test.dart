import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/difficulty/difficulty_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

String _encodeJson(Map<String, Object?> json) {
  final zlib = const ZLibEncoder().encodeBytes(
    utf8.encode(jsonEncode(json)),
    level: 6,
  );
  final raw = zlib.sublist(2, zlib.length - 4);
  return base64Url.encode(raw).replaceAll('=', '');
}

DifficultySnapshot _customSnapshot() {
  final custom = editSpeedPercent(DifficultyPresetRegistry.standardConfig, 122);
  return DifficultySnapshot.capture(
    resolveDifficulty(custom, modeId: 'run', custom: true),
  );
}

const TrainingSetup _setup = TrainingSetup(
  seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
  durationMinutes: 10,
);

ShareResult _result() => ShareResult(
  tally: const TrainingRunTally(
    score: TrainingRunScore(score: 100, qsoCount: 2, correctCount: 2),
    errors: TrainingRunErrors(callsignErrors: 0, exchangeErrors: 0),
  ),
  effectiveDurationSeconds: 600,
  timing: ShareTiming(
    endedAtUtc: DateTime.fromMillisecondsSinceEpoch(1796908800000, isUtc: true),
  ),
);

const ShareOrigin _origin = ShareOrigin(presentation: SharePresentation());

SharePayload _basePayload() => SharePayload(
  session: const ShareSession(
    contestId: 'CQ-WW-SSB',
    modeId: 'run',
    difficultyId: 'standard',
  ),
  setup: _setup,
  result: _result(),
  origin: _origin,
);

TrainingRunReview _review({
  required String difficultyId,
  DifficultySnapshot? snapshot,
}) => TrainingRunReview(
  metadata: TrainingRunMetadata(
    session: TrainingSession(
      contestId: 'CQ-WW-SSB',
      contestName: 'CQ WW',
      modeId: 'run',
      difficultyId: difficultyId,
    ).withSnapshot(snapshot),
    environment: const TrainingRunEnvironment(
      seeds: TrainingSeeds(questionSeed: 123, audioSeed: 456),
      accentId: 'jp',
      configuredDurationMinutes: 10,
    ),
    start: TrainingRunStart(
      runId: 'run-1',
      startedAt: DateTime.fromMillisecondsSinceEpoch(
        1796905200000,
        isUtc: true,
      ),
      appVersion: '0.4.0',
    ),
  ),
  tally: const TrainingRunTally(
    score: TrainingRunScore(score: 900, qsoCount: 12, correctCount: 10),
    errors: TrainingRunErrors(callsignErrors: 1, exchangeErrors: 1),
  ),
  timing: TrainingRunTiming(
    endedAt: DateTime.fromMillisecondsSinceEpoch(1796908800000, isUtc: true),
    endReason: 'duration_elapsed',
  ),
);

void main() {
  test('decodeToken strips v1/v2 and challenge prefixes', () {
    final base = _basePayload();
    expect(
      SharePayload.decodeToken('v1:${base.token}').questionSeed,
      base.questionSeed,
    );
    expect(
      SharePayload.decodeToken('SSB-CHALLENGE-v1:${base.token}').questionSeed,
      base.questionSeed,
    );
    final customPayload = SharePayload(
      session: ShareSession(
        contestId: 'CQ-WW-SSB',
        modeId: 'run',
        difficultyId: 'custom',
        difficultySnapshot: _customSnapshot(),
      ),
      setup: _setup,
      result: _result(),
      origin: _origin,
    );
    final decodedV2 = SharePayload.decodeToken(
      'SSB-CHALLENGE-v2:${customPayload.token}',
    );
    expect(decodedV2.difficultyId, 'custom');
    expect(decodedV2.difficultySnapshot, isNotNull);
  });

  test('an outer v2 marker rejects a v1 payload', () {
    final json = <String, Object?>{..._basePayload().toJson(), 'v': 1};
    final token = _encodeJson(json);
    expect(
      () => SharePayload.decodeToken('v2:$token'),
      throwsA(
        isA<SharePayloadException>().having(
          (error) => error.message,
          'message',
          'protocol marker mismatch',
        ),
      ),
    );
  });

  test('an official preset with a modified snapshot requires protocol v2', () {
    final payload = SharePayload(
      session: ShareSession(
        contestId: 'CQ-WW-SSB',
        modeId: 'run',
        difficultyId: 'standard',
        difficultySnapshot: _customSnapshot(),
      ),
      setup: _setup,
      result: _result(),
      origin: _origin,
    );
    expect(payload.protocolVersion, SharePayload.v2ProtocolVersion);
    expect(payload.version, SharePayload.v2ProtocolVersion);
  });

  test('fromReview keeps a valid custom snapshot and falls back otherwise', () {
    final snapshot = _customSnapshot();
    const preferences = SharePreferences(
      languageId: 'en',
      themeId: 'd',
      includeCallsign: true,
      includeChallengeTarget: true,
    );
    final custom = SharePayload.fromReview(
      _review(difficultyId: 'custom', snapshot: snapshot),
      preferences: preferences,
      stationCallsign: 'BG1XXX',
    );
    expect(custom.difficultyId, 'custom');
    expect(custom.difficultySnapshot, isNotNull);
    expect(custom.protocolVersion, SharePayload.v2ProtocolVersion);

    final preview = SharePayload.fromReview(
      _review(difficultyId: 'custom'),
      preferences: preferences,
    );
    expect(preview.difficultyId, 'standard');
    expect(preview.difficultySnapshot, isNull);
  });
}
