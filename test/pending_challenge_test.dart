import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/training/training_profile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('PendingChallenge json roundtrip preserves all fields', () {
    final pending = _challenge();
    final decoded = PendingChallenge.fromJson(
      jsonDecode(pending.encode()) as Map<String, dynamic>,
    );

    expect(decoded.contestId, pending.contestId);
    expect(decoded.contestName, pending.contestName);
    expect(decoded.modeId, pending.modeId);
    expect(decoded.difficultyId, pending.difficultyId);
    expect(decoded.accentId, pending.accentId);
    expect(decoded.durationMinutes, pending.durationMinutes);
    expect(decoded.questionSeed, pending.questionSeed);
    expect(decoded.audioSeed, pending.audioSeed);
    expect(decoded.target.challengerCallsign, 'BA4YYY');
    expect(decoded.target.score, 9870);
    expect(decoded.target.qsoCount, 33);
    expect(decoded.target.correctCount, 32);
    expect(decoded.target.effectiveDurationSeconds, 900);
    expect(decoded.target.sourceAppVersion, '0.4.0');
    expect(decoded.armedAtUtc, pending.armedAtUtc);
  });

  test('armChallenge keeps ordinary settings untouched and updates effective values', () async {
    final settings = await _settings();
    settings
      ..contestId = 'CQ-WW-SSB'
      ..contestModeId = TrainingMode.run.id
      ..difficulty = TrainingDifficulty.beginner
      ..incomingAccent = IncomingAccent.auto
      ..contestDuration = 10
      ..armChallenge(_challenge());

    expect(settings.pendingChallenge, isNotNull);
    expect(settings.effectiveContestId, 'CQ-WPX');
    expect(settings.effectiveModeId, TrainingMode.pileup.id);
    expect(settings.effectiveDifficultyId, TrainingDifficulty.advanced.id);
    // Ordinary settings remain unchanged.
    expect(settings.contestId, 'CQ-WW-SSB');
    expect(settings.contestModeId, TrainingMode.run.id);
    expect(settings.difficulty, TrainingDifficulty.beginner);
    expect(settings.incomingAccent, IncomingAccent.auto);
    expect(settings.contestDuration, 10);
  });

  test('armChallenge and armReplay are mutually exclusive', () async {
    final settings = await _settings();

    settings.armReplay(_replay());
    expect(settings.pendingReplay, isNotNull);
    expect(settings.pendingChallenge, isNull);

    settings.armChallenge(_challenge());
    expect(settings.pendingChallenge, isNotNull);
    expect(settings.pendingReplay, isNull);

    settings.armReplay(_replay());
    expect(settings.pendingReplay, isNotNull);
    expect(settings.pendingChallenge, isNull);
  });

  test('armChallenge is refused while a contest is running', () async {
    final settings = await _settings();
    var running = true;
    settings
      ..contestRunningCheck = (() => running)
      ..armChallenge(_challenge());
    expect(settings.pendingChallenge, isNull);

    running = false;
    settings.armChallenge(_challenge());
    expect(settings.pendingChallenge, isNotNull);
  });

  test('TrainingRunReview json roundtrip stays backwards compatible', () {
    final legacyJson = jsonEncode({
      'runId': 'legacy-1',
      'contestId': 'CQ-WW-SSB',
      'contestName': 'CQ WW',
      'modeId': 'run',
      'difficultyId': 'standard',
      'questionSeed': 10,
      'audioSeed': 20,
      'startedAt': DateTime.utc(2026).toIso8601String(),
      'endedAt': DateTime.utc(2026, 1, 1, 0, 10).toIso8601String(),
      'qsoCount': 5,
      'correctCount': 5,
      'callsignErrors': 0,
      'exchangeErrors': 0,
      'score': 500,
    });
    final legacy = TrainingRunReview.decode(legacyJson);
    expect(legacy, isNotNull);
    expect(legacy.metadata.configuredDurationMinutes, isNull);
    expect(legacy.metadata.challengeTarget, isNull);

    final modern = TrainingRunReview(
      metadata: TrainingRunMetadata(
        runId: 'challenge-1',
        contestId: 'CQ-WPX',
        contestName: 'CQ WPX',
        modeId: 'pileup',
        difficultyId: 'advanced',
        questionSeed: 42,
        audioSeed: 43,
        startedAt: DateTime.utc(2026, 12, 10, 10),
        appVersion: '0.4.0',
        accentId: 'jp',
        configuredDurationMinutes: 15,
        challengeTarget: const ChallengeTarget(
          challengerCallsign: 'BA4YYY',
          score: 9870,
          qsoCount: 33,
          correctCount: 32,
          effectiveDurationSeconds: 900,
          sourceAppVersion: '0.4.0',
        ),
      ),
      endedAt: DateTime.utc(2026, 12, 10, 10, 15),
      qsoCount: 35,
      correctCount: 34,
      callsignErrors: 1,
      exchangeErrors: 0,
      score: 10200,
    );

    final roundtrip = TrainingRunReview.decode(modern.encode());
    expect(roundtrip, isNotNull);
    expect(roundtrip.metadata.configuredDurationMinutes, 15);
    expect(roundtrip.metadata.challengeTarget?.challengerCallsign, 'BA4YYY');
    expect(roundtrip.metadata.challengeTarget?.score, 9870);
  });

  test('validates accent, duration and fallback armedAtUtc', () {
    final valid = _challenge();
    expect(valid.hasKnownAccent, isTrue);
    expect(valid.hasValidDuration, isTrue);

    final fromBadJson = PendingChallenge.fromJson({
      ...valid.toJson(),
      'accentId': 'xx',
      'armedAtUtc': 'not-a-date',
    });
    expect(fromBadJson.hasKnownAccent, isFalse);
    expect(
      fromBadJson.armedAtUtc,
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );

    final outOfRange = PendingChallenge(
      contestId: 'CQ-WPX',
      contestName: 'CQ WPX',
      modeId: 'pileup',
      difficultyId: 'advanced',
      accentId: 'xx',
      durationMinutes: 0,
      questionSeed: 42,
      audioSeed: 4242,
      target: valid.target,
      armedAtUtc: valid.armedAtUtc,
    );
    expect(outOfRange.hasKnownAccent, isFalse);
    expect(outOfRange.hasValidDuration, isFalse);
  });
}

Future<AppSettings> _settings() async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  return AppSettings(prefs: prefs);
}

PendingChallenge _challenge() => PendingChallenge.fromPayload(
  SharePayload(
    contestId: 'CQ-WPX',
    modeId: 'pileup',
    difficultyId: 'advanced',
    accentId: 'jp',
    questionSeed: 42,
    audioSeed: 4242,
    durationMinutes: 15,
    score: 9870,
    qsoCount: 33,
    correctCount: 32,
    callsignErrors: 1,
    exchangeErrors: 0,
    effectiveDurationSeconds: 900,
    endedAtUtc: DateTime.utc(2026, 12, 10, 12),
    callsign: 'BA4YYY',
    appVersion: '0.4.0',
  ),
  armedAtUtc: DateTime.utc(2026, 12, 10, 12, 5),
);

PendingReplay _replay() => PendingReplay(
  runId: 'run-1',
  contestId: 'CQ-WW-SSB',
  contestName: 'CQ WW',
  modeId: 'run',
  difficultyId: 'standard',
  questionSeed: 7,
  audioSeed: 8,
  armedAtUtc: DateTime.utc(2026, 12, 10),
);
