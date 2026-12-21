import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart' show PhonicType;
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/settings/training_options.dart';
import 'package:ssb_runner/training/difficulty/difficulty_codec.dart';
import 'package:ssb_runner/training/difficulty/difficulty_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_planning.dart';
import 'package:ssb_runner/training/difficulty/difficulty_record.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/difficulty/difficulty_types.dart';
import 'package:ssb_runner/training/difficulty/difficulty_validation.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

final class _FailingWritePreferences extends InMemorySharedPreferencesAsync {
  new() : super.empty();

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) => Future<bool>.error(StateError('disk full'));
}

/// Fails the cache reload that follows a rejected write, after the initial
/// cache load has already succeeded.
final class _FailingReloadPreferences extends InMemorySharedPreferencesAsync {
  new() : super.empty();

  int _loads = 0;

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) => Future<bool>.error(StateError('disk full'));

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) {
    if (_loads++ > 0) {
      return Future<Map<String, Object>>.error(StateError('reload failed'));
    }
    return super.getPreferences(parameters, options);
  }
}

DifficultySnapshot _customSnapshot() {
  final custom = editSpeedPercent(DifficultyPresetRegistry.standardConfig, 125);
  final resolved = resolveDifficulty(custom, modeId: 'run', custom: true);
  return DifficultySnapshot.capture(resolved);
}

PendingChallenge _customChallenge() => PendingChallenge(
  session: const TrainingSession(
    contestId: 'CQ-WPX',
    contestName: 'CQ WPX',
    modeId: 'run',
    difficultyId: 'custom',
  ).withSnapshot(_customSnapshot()),
  setup: const TrainingSetup(
    seeds: TrainingSeeds(questionSeed: 11, audioSeed: 22),
    durationMinutes: 15,
  ),
  target: const ChallengeTarget(
    result: TrainingRunScore(score: 500, qsoCount: 5, correctCount: 4),
    effectiveDurationSeconds: 900,
    challengerCallsign: 'BA4YYY',
  ),
  armedAtUtc: DateTime.utc(2026),
);

TrainingRunMetadata _metadata({
  DifficultySnapshot? snapshot,
  ChallengeTarget? target,
}) => TrainingRunMetadata(
  session: TrainingSession(
    contestId: 'CQ-WW-SSB',
    contestName: 'CQ WW',
    modeId: 'pileup',
    difficultyId: snapshot == null ? 'standard' : 'custom',
  ).withSnapshot(snapshot),
  environment: const TrainingRunEnvironment(
    seeds: TrainingSeeds(questionSeed: 7, audioSeed: 8),
    accentId: 'jp',
    configuredDurationMinutes: 10,
    generation: TrainingGeneration(generatorVersion: 2, profile: 'practice'),
  ),
  start: TrainingRunStart(
    runId: 'run-9',
    startedAt: DateTime.utc(2026, 1, 2),
    appVersion: '0.5.0',
  ),
  challengeTarget: target,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test(
    'a corrupt stored difficulty record reports an issue and fallback',
    () async {
      final platform = InMemorySharedPreferencesAsync.empty();
      SharedPreferencesAsyncPlatform.instance = platform;
      await platform.setString(
        'setting_difficulty_record_v1',
        '{broken',
        const SharedPreferencesOptions(),
      );
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs);

      expect(settings.difficultyRecordIssue, DifficultyRecordIssue.corrupt);
      expect(settings.difficultySelection.presetId, 'standard');
    },
  );

  test(
    'a rejected difficulty write preserves the previous selection',
    () async {
      SharedPreferencesAsyncPlatform.instance = _FailingWritePreferences();
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs);
      final custom = DifficultySelection.custom(
        editSpeedPercent(DifficultyPresetRegistry.standardConfig, 120),
      );

      expect(await settings.saveDifficultySelection(custom), isFalse);
      expect(settings.difficultySelection.presetId, 'standard');
      expect(settings.difficultyRecordIssue, DifficultyRecordIssue.none);
    },
  );

  test(
    'a failed cache reload after a rejected write keeps the previous selection',
    () async {
      SharedPreferencesAsyncPlatform.instance = _FailingReloadPreferences();
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs);
      final custom = DifficultySelection.custom(
        editSpeedPercent(DifficultyPresetRegistry.standardConfig, 120),
      );

      expect(await settings.saveDifficultySelection(custom), isFalse);
      expect(settings.difficultySelection.presetId, 'standard');
    },
  );

  test('pending challenge and replay persist their difficulty snapshot', () {
    final challenge = _customChallenge();
    expect(challenge.hasKnownDifficulty, isTrue);
    final challengeJson = challenge.toJson();
    expect(challengeJson['difficultySnapshot'], isA<Map<String, Object?>>());
    final decodedChallenge = PendingChallenge.fromJson(challengeJson);
    expect(decodedChallenge.difficultySnapshot, isNotNull);
    expect(decodedChallenge.hasKnownDifficulty, isTrue);

    final replay = PendingReplay(
      runId: 'replay-1',
      session: const TrainingSession(
        contestId: 'CQ-WPX',
        contestName: 'CQ WPX',
        modeId: 'run',
        difficultyId: 'custom',
      ).withSnapshot(_customSnapshot()),
      seeds: const TrainingSeeds(questionSeed: 3, audioSeed: 4),
      armedAtUtc: DateTime.utc(2026),
    );
    final replayJson = replay.toJson();
    expect(replayJson['difficultySnapshot'], isA<Map<String, Object?>>());
    expect(replayJson.containsKey('difficultySnapshot'), isTrue);
  });

  test('attaching a snapshot preserves legacy metadata when one exists', () {
    final legacy = _metadata();
    final first = _customSnapshot();
    final attached = legacy.withDifficultySnapshot(first);
    expect(attached.difficultySnapshot, first);
    expect(attached.challengeTarget, isNull);
    expect(attached.configuredDurationMinutes, 10);
    expect(attached.generation?.generatorVersion, 2);

    final newer = DifficultySnapshot.capture(
      resolveDifficulty(
        editSpeedPercent(DifficultyPresetRegistry.standardConfig, 130),
        modeId: 'pileup',
        custom: true,
      ),
    );
    final kept = attached.withDifficultySnapshot(newer);
    expect(kept.difficultySnapshot, first);

    const target = ChallengeTarget(
      result: TrainingRunScore(score: 1, qsoCount: 1, correctCount: 1),
      effectiveDurationSeconds: 60,
    );
    expect(
      _metadata(
        snapshot: first,
        target: target,
      ).withDifficultySnapshot(newer).challengeTarget,
      target,
    );
  });

  test('training presets expose configs and audio interference getters', () {
    expect(
      TrainingDifficulty.standard.config,
      DifficultyPresetRegistry.standardConfig,
    );
    final resolved = TrainingDifficulty.standard.resolve(TrainingMode.run);
    final profile = AudioTrainingProfile.resolved(
      resolved: resolved,
      seeds: const TrainingSeeds(questionSeed: 1, audioSeed: 2),
      volume: 1,
    );
    expect(
      profile.interference,
      containsAll(<NoiseInterference>[
        NoiseInterference.heterodyneWhistle,
        NoiseInterference.mainsHum,
        NoiseInterference.adjacentChannelBabble,
      ]),
    );
    expect(profile.adjacentBabbleDb, isNotNull);

    final clearedConfig = clearInterference(
      DifficultyPresetRegistry.advancedConfig,
    );
    final cleared = resolveDifficulty(clearedConfig, modeId: 'run');
    final quietProfile = AudioTrainingProfile.resolved(
      resolved: cleared,
      seeds: const TrainingSeeds(questionSeed: 1, audioSeed: 2),
      volume: 1,
    );
    expect(quietProfile.interference, isEmpty);
    expect(quietProfile.adjacentBabbleDb, isNull);
    expect(quietProfile.hasEnvironmentBed, isFalse);
  });

  test(
    'training options expose the legacy difficulty and resolved identity',
    () {
      final resolved = resolveDifficulty(
        editSpeedPercent(DifficultyPresetRegistry.standardConfig, 120),
        modeId: 'run',
        custom: true,
      );
      const audio = TrainingAudioOptions(
        phonicType: PhonicType.standard,
        incomingAccent: IncomingAccent.auto,
        volume: 1,
      );
      final options = TrainingOptions(
        run: TrainingRunOptions(
          mode: TrainingMode.run,
          duration: 10,
          difficulty: resolved,
        ),
        audio: audio,
      );
      expect(options.difficulty, TrainingDifficulty.standard);
      expect(options.difficultyId, 'custom');
      expect(options.resolvedDifficulty, same(resolved));
    },
  );

  test('planned difficulty exposes identity, fingerprint and custom flag', () {
    final planned = planNextDifficulty(
      selection: const DifficultySelection.preset('standard'),
      modeId: 'run',
      challenge: _customChallenge(),
    );
    expect(planned.identityId, 'custom');
    expect(planned.isCustom, isTrue);
    expect(planned.fingerprint, isNotEmpty);
    expect(planned.source, DifficultyPlanSource.challenge);
  });

  test('editing helpers remain importable with the barrel types', () {
    // Keeps the public edit API covered alongside the storage path.
    const config = DifficultyPresetRegistry.standardConfig;
    expect(effectOf(config, DifficultyEffectId.qsb).enabled, isTrue);
    expect(
      encodeDifficultySelection(
        const DifficultySelection.preset('standard'),
      )['v'],
      1,
    );
    expect(isValidDifficultyConfig(config), isTrue);
  });
}
