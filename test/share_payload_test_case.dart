import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

Map<String, dynamic> _fixtures() => jsonDecode(
  File('test/fixtures/share_payload_vectors.json').readAsStringSync(),
) as Map<String, dynamic>;

/// Encodes arbitrary JSON with the same layout the codec uses, so tests can
/// feed malformed payloads through a real deflate stream.
String _encodeJson(Map<String, Object?> json) {
  final zlib = const ZLibEncoder().encodeBytes(
    utf8.encode(jsonEncode(json)),
    level: 6,
  );
  final raw = zlib.sublist(2, zlib.length - 4);
  return base64Url.encode(raw).replaceAll('=', '');
}

SharePayload _basePayload() => SharePayload(
  session: const ShareSession(
    contestId: 'CQ-WW-SSB',
    modeId: 'run',
    difficultyId: 'standard',
  ),
  setup: const TrainingSetup(
    seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
    durationMinutes: 10,
  ),
  result: ShareResult(
    tally: const TrainingRunTally(
      score: TrainingRunScore(score: 100, qsoCount: 2, correctCount: 2),
      errors: TrainingRunErrors(callsignErrors: 0, exchangeErrors: 0),
    ),
    effectiveDurationSeconds: 600,
    timing: ShareTiming(
      endedAtUtc: DateTime.fromMillisecondsSinceEpoch(
        1796908800000,
        isUtc: true,
      ),
    ),
  ),
  origin: const ShareOrigin(presentation: SharePresentation()),
);

TrainingRunReview _review({
  int? configuredDurationMinutes,
  ChallengeTarget? challengeTarget,
  String endReason = 'duration_elapsed',
}) => TrainingRunReview(
  metadata: TrainingRunMetadata(
    session: const TrainingSession(
      contestId: 'CQ-WW-SSB',
      contestName: 'CQ WW',
      modeId: 'run',
      difficultyId: 'standard',
    ),
    environment: TrainingRunEnvironment(
      seeds: const TrainingSeeds(questionSeed: 123, audioSeed: 456),
      accentId: 'jp',
      configuredDurationMinutes: configuredDurationMinutes,
    ),
    start: TrainingRunStart(
      runId: 'run-1',
      startedAt: DateTime.fromMillisecondsSinceEpoch(
        1796905200000,
        isUtc: true,
      ),
      appVersion: '0.4.0',
    ),
    challengeTarget: challengeTarget,
  ),
  tally: const TrainingRunTally(
    score: TrainingRunScore(score: 900, qsoCount: 12, correctCount: 10),
    errors: TrainingRunErrors(callsignErrors: 1, exchangeErrors: 1),
    duplicateCount: 1,
  ),
  timing: TrainingRunTiming(
    endedAt: DateTime.fromMillisecondsSinceEpoch(1796908800000, isUtc: true),
    endReason: endReason,
    pauseCount: 2,
    pausedDuration: const Duration(seconds: 30),
  ),
);

void main() {
  group('golden vectors', () {
    test('decode every shared vector to the exact JSON', () {
      final vectors = _fixtures()['vectors'] as List<dynamic>;
      expect(vectors, isNotEmpty);
      for (final raw in vectors) {
        final vector = raw as Map<String, dynamic>;
        final decoded = SharePayload.decodeToken(vector['token'] as String);
        expect(
          decoded.toJson(),
          vector['json'],
          reason: 'vector ${vector['name']}',
        );
        // Encoding is deterministic, so the same input reproduces the token.
        expect(
          decoded.token,
          vector['token'],
          reason: vector['name'] as String,
        );
      }
    });

    test('every vector stays inside the QR density budget', () {
      for (final raw in _fixtures()['vectors'] as List<dynamic>) {
        final token = (raw as Map<String, dynamic>)['token'] as String;
        expect(token.length, lessThanOrEqualTo(SharePayload.maxTokenLength));
      }
    });
  });

  test('Chinese challenges round-trip the cn string id', () {
    final token = _encodeJson({..._basePayload().toJson(), 'a': 'cn'});
    final payload = SharePayload.decodeToken(token);

    expect(payload.accentId, 'cn');
    expect(SharePayload.decodeToken(payload.token).accentId, 'cn');
  });

  group('tolerant extraction', () {
    test('accepts a plain token, a share link and a web challenge link', () {
      final token = _basePayload().token;
      for (final text in [
        token,
        'https://s.ssbrunner.com/#v1=$token',
        'https://s.ssbrunner.com/#v1=$token&m=save',
        'https://app.ssbrunner.com/?challenge=v1:$token',
        'SSB-CHALLENGE-v1:$token',
        '战报正文\n来挑战同一套题：https://s.ssbrunner.com/#v1=$token\n结束',
      ]) {
        final parsed = SharePayload.tryExtract(text);
        expect(parsed, isNotNull, reason: text);
        expect(parsed!.contestId, 'CQ-WW-SSB');
      }
    });

    test('returns null when nothing decodable is present', () {
      expect(SharePayload.tryExtract('no token here'), isNull);
      expect(SharePayload.tryExtract(''), isNull);
      expect(SharePayload.tryExtract('v1:not-a-token'), isNull);
    });
  });

  group('strict validation', () {
    test('rejects empty, oversized and non-base64 tokens', () {
      expect(
        () => SharePayload.decodeToken(''),
        throwsA(isA<SharePayloadException>()),
      );
      expect(
        () => SharePayload.decodeToken('a' * (SharePayload.maxTokenLength + 1)),
        throwsA(isA<SharePayloadException>()),
      );
      expect(
        () => SharePayload.decodeToken('abc%def'),
        throwsA(isA<SharePayloadException>()),
      );
    });

    test('rejects a corrupt deflate stream', () {
      expect(
        () => SharePayload.decodeToken(
          base64Url.encode(utf8.encode('not deflate')).replaceAll('=', ''),
        ),
        throwsA(isA<SharePayloadException>()),
      );
    });

    test('rejects unknown contests and out-of-range values', () {
      final base = _basePayload().toJson();
      expect(
        () => SharePayload.decodeToken(
          _encodeJson({...base, 'c': 'FUTURE-CONTEST'}),
        ),
        throwsA(isA<SharePayloadException>()),
      );
      expect(
        () => SharePayload.decodeToken(_encodeJson({...base, 'q': 0})),
        throwsA(isA<SharePayloadException>()),
      );
      final qsoCount = base['q']! as int;
      expect(
        () => SharePayload.decodeToken(
          _encodeJson({...base, 'ok': qsoCount + 1}),
        ),
        throwsA(isA<SharePayloadException>()),
      );
      expect(
        () => SharePayload.decodeToken(_encodeJson({...base, 'dm': 0})),
        throwsA(isA<SharePayloadException>()),
      );
      expect(
        () =>
            SharePayload.decodeToken(_encodeJson({...base, 'cs': 'lowercase'})),
        throwsA(isA<SharePayloadException>()),
      );
      expect(
        () => SharePayload.decodeToken(_encodeJson({...base, 'v': 2})),
        throwsA(isA<SharePayloadException>()),
      );
    });

    test('rejects an inflated payload above the hard limit', () {
      final huge = {
        'v': 1,
        'c': 'CQ-WW-SSB',
        'm': 'run',
        'd': 'standard',
        'a': 'auto',
        'qs': 1,
        'as': 2,
        'dm': 10,
        'sc': 0,
        'q': 1,
        'ok': 1,
        'ce': 0,
        'ee': 0,
        'es': 1,
        'ts': 0,
        'av': 'x' * 1300,
      };
      expect(
        () => SharePayload.decodeToken(_encodeJson(huge)),
        throwsA(isA<SharePayloadException>()),
      );
    });
  });

  group('fromReview', () {
    test('locks the configured duration and maps the end reason', () {
      final payload = SharePayload.fromReview(
        _review(configuredDurationMinutes: 10),
        preferences: const SharePreferences(
          languageId: 'zh-Hans',
          themeId: 'd',
          includeCallsign: true,
          includeChallengeTarget: true,
        ),
        stationCallsign: 'bg1xxx',
      );
      expect(payload.durationMinutes, 10);
      expect(payload.callsign, 'BG1XXX');
      expect(payload.endReason, ShareEndReason.timer);
      expect(payload.questionSeed, 123);
      expect(payload.effectiveDurationSeconds, 3570);
    });

    test('falls back to the rounded duration for legacy reviews', () {
      final payload = SharePayload.fromReview(
        _review(),
        preferences: const SharePreferences(
          languageId: 'en',
          themeId: 'l',
          includeCallsign: false,
          includeChallengeTarget: true,
        ),
      );
      // 12 QSOs in 3600s -> one hour.
      expect(payload.durationMinutes, 60);
      expect(payload.callsign, isNull);
      expect(payload.toJson().containsKey('cs'), isFalse);
    });

    test('omits the opponent snapshot when the VS strip is turned off', () {
      const target = ChallengeTarget(
        result: TrainingRunScore(score: 1200, qsoCount: 14, correctCount: 13),
        effectiveDurationSeconds: 3300,
        challengerCallsign: 'BA4YYY',
        sourceAppVersion: '0.4.0',
      );
      final withVs = SharePayload.fromReview(
        _review(challengeTarget: target),
        preferences: const SharePreferences(
          languageId: 'en',
          themeId: 'd',
          includeCallsign: true,
          includeChallengeTarget: true,
        ),
        stationCallsign: 'BG1XXX',
      );
      final withoutVs = SharePayload.fromReview(
        _review(challengeTarget: target),
        preferences: const SharePreferences(
          languageId: 'en',
          themeId: 'd',
          includeCallsign: true,
          includeChallengeTarget: false,
        ),
        stationCallsign: 'BG1XXX',
      );
      expect(withVs.challengeTarget, isNotNull);
      expect(withoutVs.challengeTarget, isNull);
      expect(withoutVs.toJson().containsKey('vs'), isFalse);
    });
  });

  group('links', () {
    test('builds share, save, web and text forms from the same token', () {
      final payload = _basePayload();
      expect(
        payload.shareUrl(baseUrl: 'https://s.ssbrunner.com'),
        'https://s.ssbrunner.com/#v1=${payload.token}',
      );
      expect(
        payload.saveUrl(baseUrl: 'https://s.ssbrunner.com/'),
        'https://s.ssbrunner.com/#v1=${payload.token}&m=save',
      );
      expect(
        payload.webChallengeUrl(appBaseUrl: 'https://nightly.ssbrunner.com'),
        'https://nightly.ssbrunner.com/?challenge=v1:${payload.token}',
      );
      expect(payload.challengeToken, 'SSB-CHALLENGE-v1:${payload.token}');
      expect(payload.version, SharePayload.v1ProtocolVersion);
    });

    test('uses canonical s.ssbrunner.com even on nightly release channel', () {
      AppInfo.debugOverrideBuildInfo(releaseChannel: 'nightly');
      addTearDown(AppInfo.debugResetBuildInfo);

      final payload = _basePayload();
      expect(AppInfo.shareBaseUri, 'https://s.ssbrunner.com');
      expect(
        payload.shareUrl(),
        'https://s.ssbrunner.com/#v1=${payload.token}',
      );
      expect(
        payload.saveUrl(),
        'https://s.ssbrunner.com/#v1=${payload.token}&m=save',
      );
      expect(
        payload.webChallengeUrl(),
        'https://nightly.ssbrunner.com/?challenge=v1:${payload.token}',
      );
    });
  });

  group('edge cases and error formatting', () {
    test('formats exception and maps all review end reasons', () {
      const err = SharePayloadException('bad token');
      expect(err.toString(), 'SharePayloadException: bad token');
      expect(
        ShareEndReason.fromReviewReason('callsign_pool_exhausted'),
        ShareEndReason.callsignPoolExhausted,
      );
      expect(
        ShareEndReason.fromReviewReason('replay_completed'),
        ShareEndReason.replayCompleted,
      );
    });

    test('tryExtract skips invalid prefixed tokens and rejects invalid bare tokens', () {
      final valid = _basePayload().token;
      expect(
        SharePayload.tryExtract(
          'prefix v1:AAAAAAAAAAAAAAAAAAAA_invalid_token_chars and v1:$valid',
        )?.questionSeed,
        _basePayload().questionSeed,
      );
      expect(SharePayload.tryExtract('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'), isNull);
    });

    test('rejects non-int required numeric field', () {
      final json = {
        'v': 1,
        'c': 'CQ-WPX',
        'm': 'run',
        'd': 'standard',
        'a': 'auto',
        'qs': 'not-an-int',
        'as': 1,
        'dm': 5,
        'sc': 0,
        'q': 1,
        'ok': 1,
        'ce': 0,
        'ee': 0,
        'es': 1,
        'ts': 0,
      };
      expect(
        () => SharePayload.decodeToken(_encodeJson(json)),
        throwsA(isA<SharePayloadException>()),
      );
    });
  });
}
