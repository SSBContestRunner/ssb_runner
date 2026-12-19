import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

SharePayload _payload({TrainingGeneration? generation}) => SharePayload(
  session: const ShareSession(
    contestId: 'CQ-WPX',
    modeId: 'run',
    difficultyId: 'standard',
  ),
  setup: TrainingSetup(
    seeds: const TrainingSeeds(questionSeed: 7, audioSeed: 8),
    durationMinutes: 30,
    generation: generation,
  ),
  result: ShareResult(
    tally: const TrainingRunTally(
      score: TrainingRunScore(score: 120, qsoCount: 3, correctCount: 3),
      errors: TrainingRunErrors(callsignErrors: 0, exchangeErrors: 0),
    ),
    effectiveDurationSeconds: 1800,
    timing: ShareTiming(endedAtUtc: DateTime.utc(2026, 12, 19, 12)),
  ),
  origin: const ShareOrigin(presentation: SharePresentation()),
);

String _encodeJson(Map<String, Object?> json) {
  final zlib = const ZLibEncoder().encodeBytes(
    utf8.encode(jsonEncode(json)),
    level: 6,
  );
  final raw = zlib.sublist(2, zlib.length - 4);
  return base64Url.encode(raw).replaceAll('=', '');
}

void main() {
  test('share payload round-trips the generator identity', () {
    final payload = _payload(generation: TrainingGeneration.current);
    final decoded = SharePayload.decodeToken(payload.token);

    expect(decoded.generatorVersion, 1);
    expect(decoded.profile, 'practice');
    expect(decoded.toJson()['gv'], 1);
    expect(decoded.toJson()['pf'], 'practice');
  });

  test('legacy share payload omits generation and decodes as null', () {
    final payload = _payload();
    final decoded = SharePayload.decodeToken(payload.token);

    expect(payload.generatorVersion, isNull);
    expect(payload.profile, isNull);
    expect(payload.toJson().containsKey('gv'), isFalse);
    expect(decoded.generatorVersion, isNull);
    expect(decoded.profile, isNull);
  });

  test('malformed generation fields are rejected on decode', () {
    final json = _payload(generation: TrainingGeneration.current)
        .toJson()
        .cast<String, Object?>();

    expect(
      () => SharePayload.decodeToken(_encodeJson({...json, 'gv': 0})),
      throwsA(isA<SharePayloadException>()),
    );
    expect(
      () => SharePayload.decodeToken(_encodeJson({...json, 'gv': '1'})),
      throwsA(isA<SharePayloadException>()),
    );
    expect(
      () => SharePayload.decodeToken(_encodeJson({...json, 'pf': ''})),
      throwsA(isA<SharePayloadException>()),
    );
    expect(
      () => SharePayload.decodeToken(_encodeJson({...json, 'pf': 3})),
      throwsA(isA<SharePayloadException>()),
    );
  });

  test('pending challenge from a current payload keeps its generation', () {
    final payload = _payload(generation: TrainingGeneration.current);
    final pending = PendingChallenge.fromPayload(payload);
    final roundtrip = PendingChallenge.fromJson(
      jsonDecode(pending.encode()) as Map<String, Object?>,
    );

    expect(pending.generation.isCurrent, isTrue);
    expect(roundtrip.generation.isCurrent, isTrue);
    expect(pending.toJson()['generatorVersion'], 1);
    expect(pending.toJson()['profile'], 'practice');
  });

  test('legacy payloads and stored snapshots are marked incompatible', () {
    final legacyPayload = _payload();
    final pending = PendingChallenge.fromPayload(legacyPayload);
    final legacyJson = PendingChallenge.fromJson(<String, Object?>{
      ...pending.toJson(),
      'generatorVersion': null,
      'profile': null,
    });

    expect(pending.generation.isLegacy, isTrue);
    expect(pending.generation.isCurrent, isFalse);
    expect(pending.toJson().containsKey('generatorVersion'), isFalse);
    expect(legacyJson.generation.isLegacy, isTrue);
  });

  test('direct pending challenge construction defaults to current build', () {
    final pending = PendingChallenge(
      session: const TrainingSession(
        contestId: 'CQ-WPX',
        contestName: 'CQ WPX',
        modeId: 'run',
        difficultyId: 'standard',
      ),
      setup: const TrainingSetup(
        seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
        durationMinutes: 30,
      ),
      target: const ChallengeTarget(
        result: TrainingRunScore(score: 0, qsoCount: 0, correctCount: 0),
        effectiveDurationSeconds: 1800,
      ),
      armedAtUtc: DateTime.utc(2026),
    );

    expect(pending.generation, same(TrainingGeneration.current));
    expect(pending.generation.isCurrent, isTrue);
  });
}
