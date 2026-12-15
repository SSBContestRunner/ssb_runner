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
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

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
        session: const TrainingSession(
          contestId: 'CQ-WPX',
          contestName: 'CQ WPX',
          modeId: 'pileup',
          difficultyId: 'advanced',
        ),
        environment: const TrainingRunEnvironment(
          seeds: TrainingSeeds(questionSeed: 42, audioSeed: 43),
          accentId: 'jp',
          configuredDurationMinutes: 15,
        ),
        start: TrainingRunStart(
          runId: 'challenge-1',
          startedAt: DateTime.utc(2026, 12, 10, 10),
          appVersion: '0.4.0',
        ),
        challengeTarget: const ChallengeTarget(
          result: TrainingRunScore(score: 9870, qsoCount: 33, correctCount: 32),
          effectiveDurationSeconds: 900,
          challengerCallsign: 'BA4YYY',
          sourceAppVersion: '0.4.0',
        ),
      ),
      tally: const TrainingRunTally(
        score: TrainingRunScore(score: 10200, qsoCount: 35, correctCount: 34),
        errors: TrainingRunErrors(callsignErrors: 1, exchangeErrors: 0),
      ),
      timing: TrainingRunTiming(endedAt: DateTime.utc(2026, 12, 10, 10, 15)),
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
      session: const TrainingSession(
        contestId: 'CQ-WPX',
        contestName: 'CQ WPX',
        modeId: 'pileup',
        difficultyId: 'advanced',
      ),
      setup: const TrainingSetup(
        seeds: TrainingSeeds(questionSeed: 42, audioSeed: 4242),
        durationMinutes: 0,
        accentId: 'xx',
      ),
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
    session: const ShareSession(
      contestId: 'CQ-WPX',
      modeId: 'pileup',
      difficultyId: 'advanced',
    ),
    setup: const TrainingSetup(
      seeds: TrainingSeeds(questionSeed: 42, audioSeed: 4242),
      accentId: 'jp',
      durationMinutes: 15,
    ),
    result: ShareResult(
      tally: const TrainingRunTally(
        score: TrainingRunScore(score: 9870, qsoCount: 33, correctCount: 32),
        errors: TrainingRunErrors(callsignErrors: 1, exchangeErrors: 0),
      ),
      effectiveDurationSeconds: 900,
      timing: ShareTiming(endedAtUtc: DateTime.utc(2026, 12, 10, 12)),
    ),
    origin: const ShareOrigin(
      presentation: SharePresentation(),
      callsign: 'BA4YYY',
      appVersion: '0.4.0',
    ),
  ),
  armedAtUtc: DateTime.utc(2026, 12, 10, 12, 5),
);

PendingReplay _replay() => PendingReplay(
  runId: 'run-1',
  session: const TrainingSession(
    contestId: 'CQ-WW-SSB',
    contestName: 'CQ WW',
    modeId: 'run',
    difficultyId: 'standard',
  ),
  seeds: const TrainingSeeds(questionSeed: 7, audioSeed: 8),
  armedAtUtc: DateTime.utc(2026, 12, 10),
);
