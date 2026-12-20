import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('PendingReplay json roundtrip keeps every field', () {
    final pending = _pending(
      runId: 'run-1',
      modeId: TrainingMode.pileup.id,
      difficultyId: TrainingDifficulty.advanced.id,
    );

    final decoded = PendingReplay.fromJson(
      jsonDecode(pending.encode()) as Map<String, dynamic>,
    );

    expect(decoded.runId, pending.runId);
    expect(decoded.contestId, pending.contestId);
    expect(decoded.contestName, pending.contestName);
    expect(decoded.modeId, pending.modeId);
    expect(decoded.difficultyId, pending.difficultyId);
    expect(decoded.questionSeed, pending.questionSeed);
    expect(decoded.audioSeed, pending.audioSeed);
    expect(decoded.armedAtUtc, pending.armedAtUtc);
  });

  test('PendingReplay tolerates unknown json fields and missing values', () {
    final decoded = PendingReplay.fromJson({
      'runId': 'run-1',
      'futureField': 'ignored',
    });

    expect(decoded.contestId, unknownReplayField);
    expect(decoded.modeId, unknownReplayField);
    expect(decoded.difficultyId, unknownReplayField);
    expect(decoded.hasKnownContest, isFalse);
    expect(decoded.questionSeed, 0);
  });

  test('the legacy run id is assembled from session history', () async {
    final settings = await _settings();
    await settings.saveSessionReview(
      TrainingRunReview(
        metadata: _metadata(
          runId: 'legacy-run',
          contestId: 'CQ-WW-SSB',
          contestName: 'CQ WW',
        ),
        tally: const TrainingRunTally(
          score: TrainingRunScore(score: 1, qsoCount: 1, correctCount: 1),
          errors: TrainingRunErrors(callsignErrors: 0, exchangeErrors: 0),
        ),
        timing: TrainingRunTiming(endedAt: DateTime.utc(2026, 1, 1, 1)),
      ),
    );
    await _writeLegacyRunId('legacy-run');

    final pending = settings.pendingReplay;
    expect(pending, isNotNull);
    expect(pending!.contestId, 'CQ-WW-SSB');
    expect(pending.modeId, TrainingMode.run.id);
    expect(pending.difficultyId, TrainingDifficulty.standard.id);
    expect(pending.questionSeed, 7);
    expect(pending.audioSeed, 8);
    expect(pending.armedAtUtc, DateTime.utc(2026, 1, 1, 1));
  });

  test('a legacy run id without history stays explicitly unknown', () async {
    final settings = await _settings();
    await _writeLegacyRunId('missing-run');

    final pending = settings.pendingReplay;
    expect(pending, isNotNull);
    expect(pending!.contestId, unknownReplayField);
    expect(pending.hasKnownContest, isFalse);
    expect(settings.effectiveContestId, settings.contestId);
  });

  test(
    'arming a replay does not touch ordinary settings and bumps once',
    () async {
      final settings = await _settings();
      settings
        ..contestId = 'CQ-WW-SSB'
        ..contestModeId = TrainingMode.run.id
        ..difficulty = TrainingDifficulty.advanced;
      final before = settings.settingsRevision.value;

      settings.armReplay(_pending(runId: 'wpx-run'));

      expect(settings.pendingReplay, isNotNull);
      expect(settings.pendingReplay!.runId, 'wpx-run');
      expect(settings.contestId, 'CQ-WW-SSB');
      expect(settings.contestModeId, TrainingMode.run.id);
      expect(settings.difficulty, TrainingDifficulty.advanced);
      expect(settings.settingsRevision.value, before + 1);
    },
  );

  test('effective values prefer the armed snapshot', () async {
    final settings = await _settings();
    settings
      ..contestId = 'CQ-WW-SSB'
      ..contestModeId = TrainingMode.run.id
      ..difficulty = TrainingDifficulty.standard
      ..armReplay(
        _pending(
          runId: 'wpx-run',
          modeId: TrainingMode.pileup.id,
          difficultyId: TrainingDifficulty.beginner.id,
        ),
      );

    expect(settings.effectiveContestId, 'CQ-WPX');
    expect(settings.effectiveModeId, TrainingMode.pileup.id);
    expect(settings.effectiveDifficultyId, TrainingDifficulty.beginner.id);
  });

  test('cancelling a replay clears it and keeps ordinary settings', () async {
    final settings = await _settings();
    settings
      ..contestId = 'CQ-WW-SSB'
      ..contestModeId = TrainingMode.run.id
      ..difficulty = TrainingDifficulty.advanced
      ..armReplay(_pending(runId: 'wpx-run'));
    final before = settings.settingsRevision.value;

    settings.clearPendingReplay();

    expect(settings.pendingReplay, isNull);
    expect(settings.contestId, 'CQ-WW-SSB');
    expect(settings.contestModeId, TrainingMode.run.id);
    expect(settings.difficulty, TrainingDifficulty.advanced);
    expect(settings.settingsRevision.value, before + 1);
  });

  test('commitRunSpec writes the plan once and clears the snapshot', () async {
    final settings = await _settings();
    settings
      ..contestId = 'CQ-WW-SSB'
      ..contestModeId = TrainingMode.run.id
      ..difficulty = TrainingDifficulty.standard
      ..armReplay(_pending(runId: 'wpx-run'));
    final before = settings.settingsRevision.value;

    settings.commitRunSpec(
      RunPlan(
        definition: ContestRegistry.byId('CQ-WPX'),
        session: RunPlanSession(
          modeId: TrainingMode.pileup.id,
          difficultyId: TrainingDifficulty.beginner.id,
        ),
        setup: const TrainingSetup(
          seeds: TrainingSeeds(questionSeed: 42, audioSeed: 43),
          durationMinutes: 0,
        ),
        origin: const RunPlanOrigin(
          source: RunPlanSource.pending,
          replay: RunPlanReplay(runId: 'wpx-run'),
        ),
      ),
    );

    expect(settings.contestId, 'CQ-WPX');
    expect(settings.contestModeId, TrainingMode.pileup.id);
    expect(settings.difficulty, TrainingDifficulty.beginner);
    expect(settings.pendingReplay, isNull);
    expect(settings.settingsRevision.value, before + 1);
  });

  test('arming a replay is refused while a session runs', () async {
    final settings = await _settings();
    var running = false;
    settings
      ..contestRunningCheck = (() => running)
      ..armReplay(_pending(runId: 'wpx-run'));
    expect(settings.pendingReplay, isNotNull);

    settings.clearPendingReplay();
    running = true;
    settings.armReplay(_pending(runId: 'second-run'));

    expect(settings.pendingReplay, isNull);
  });

  test('difficulty and audio options bump the settings revision', () async {
    final settings = await _settings();
    final before = settings.settingsRevision.value;

    await settings.saveDifficultySelection(
      settings.difficultySelection.selectPreset(TrainingDifficulty.advanced.id),
    );
    final accent = settings.incomingAccent;
    final phonicType = settings.phonicType;
    // Writing an unchanged value still counts as a revision bump.
    settings
      ..incomingAccent = accent
      ..phonicType = phonicType;

    expect(settings.settingsRevision.value, before + 3);
  });

  test('an unreadable pending challenge snapshot is ignored', () async {
    await SharedPreferencesAsync().setString(
      'setting_pending_challenge_v1',
      '{not json',
    );
    final settings = await _settings();

    expect(settings.pendingChallenge, isNull);
  });

  test('an unknown challenge contest falls back to the ordinary one', () async {
    final settings = await _settings();
    settings.armChallenge(
      PendingChallenge(
        session: const TrainingSession(
          contestId: 'X-UNKNOWN',
          contestName: 'Unknown contest',
          modeId: 'run',
          difficultyId: 'standard',
        ),
        setup: const TrainingSetup(
          seeds: TrainingSeeds(questionSeed: 11, audioSeed: 12),
          accentId: 'us',
          durationMinutes: 30,
        ),
        target: const ChallengeTarget(
          result: TrainingRunScore(score: 10, qsoCount: 2, correctCount: 2),
          effectiveDurationSeconds: 600,
        ),
        armedAtUtc: DateTime.utc(2026, 3),
      ),
    );

    expect(settings.effectiveContestId, settings.contestId);
  });
}

PendingReplay _pending({
  required String runId,
  String contestId = 'CQ-WPX',
  String contestName = 'CQ WPX',
  String modeId = 'run',
  String difficultyId = 'standard',
  int questionSeed = 42,
  int audioSeed = 43,
}) => PendingReplay(
  runId: runId,
  session: TrainingSession(
    contestId: contestId,
    contestName: contestName,
    modeId: modeId,
    difficultyId: difficultyId,
  ),
  seeds: TrainingSeeds(questionSeed: questionSeed, audioSeed: audioSeed),
  armedAtUtc: DateTime.utc(2026, 1, 1, 1),
);

TrainingRunMetadata _metadata({
  required String runId,
  required String contestId,
  required String contestName,
}) => TrainingRunMetadata(
  session: TrainingSession(
    contestId: contestId,
    contestName: contestName,
    modeId: TrainingMode.run.id,
    difficultyId: TrainingDifficulty.standard.id,
  ),
  environment: const TrainingRunEnvironment(
    seeds: TrainingSeeds(questionSeed: 7, audioSeed: 8),
  ),
  start: TrainingRunStart(runId: runId, startedAt: DateTime.utc(2026)),
);

Future<AppSettings> _settings() async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  _prefs = prefs;
  return AppSettings(prefs: prefs);
}

SharedPreferencesWithCache? _prefs;

/// The legacy key is private on purpose; tests write the persisted name to
/// exercise the read-only migration path.
Future<void> _writeLegacyRunId(String runId) async {
  await _prefs!.setString('setting_pending_replay_run_id', runId);
}
