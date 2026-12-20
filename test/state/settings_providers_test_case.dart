import 'dart:async';

import 'package:drift/drift.dart' show LazyDatabase, driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

import '../helpers/riverpod_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('the snapshot follows direct settings writes', () async {
    final settings = await _settings();
    final container = _container(settings);

    var emits = 0;
    container.listen(settingsStateProvider, (_, _) => emits++);

    settings.contestId = 'CQ-WW-SSB';
    expect(container.read(settingsStateProvider).contestId, 'CQ-WW-SSB');
    expect(container.read(effectiveContestProvider).id, 'CQ-WW-SSB');
    expect(emits, 1);

    await settings.saveDifficultySelection(
      settings.difficultySelection.selectPreset(TrainingDifficulty.advanced.id),
    );
    settings.contestDuration = 30;
    final snapshot = container.read(settingsStateProvider);
    expect(snapshot.difficultyId, TrainingDifficulty.advanced.id);
    expect(snapshot.contestDuration, 30);
    expect(container.read(trainingOptionsProvider).duration, 30);
    expect(emits, 3);

    settings.stationCallsign = 'BI1QJQ';
    expect(container.read(stationCallsignProvider), 'BI1QJQ');
    expect(emits, 4);

    // Station exchange values are written straight to storage, so the revision
    // is the only signal that keeps the derived previews in sync.
    settings.setStationExchangeValue('CQ-WW-SSB', 'cqZone', '5');
    expect(container.read(settingsStateProvider).revision, 5);
    expect(settings.stationExchangeConfig('CQ-WW-SSB')['cqZone'], '5');
  });

  test(
    'an armed replay projects effective values and locks every write path',
    () async {
      final settings = await _settings();
      settings
        ..contestId = 'CQ-WW-SSB'
        ..contestModeId = TrainingMode.run.id;
      await settings.saveDifficultySelection(
        settings.difficultySelection.selectPreset(
          TrainingDifficulty.advanced.id,
        ),
      );
      final container = _container(settings);
      final notifier = container.read(settingsStateProvider.notifier);

      settings.armReplay(
        PendingReplay(
          runId: 'wpx-run',
          session: TrainingSession(
            contestId: 'CQ-WPX',
            contestName: 'CQ WPX',
            modeId: TrainingMode.pileup.id,
            difficultyId: TrainingDifficulty.beginner.id,
          ),
          seeds: const TrainingSeeds(questionSeed: 42, audioSeed: 43),
          armedAtUtc: DateTime.utc(2026),
        ),
      );

      expect(container.read(effectiveContestProvider).id, 'CQ-WPX');
      expect(container.read(trainingOptionsProvider).mode, TrainingMode.pileup);
      expect(
        container
            .read(trainingOptionsProvider)
            .resolvedDifficulty
            .identity
            .presetId,
        'beginner',
      );
      expect(settings.contestId, 'CQ-WW-SSB');
      expect(settings.contestModeId, TrainingMode.run.id);
      expect(settings.difficulty, TrainingDifficulty.advanced);

      // The notifier writers are the first defence layer.
      notifier
        ..contestId = 'ARRL-DX'
        ..setMode(TrainingMode.run)
        ..setDifficulty(TrainingDifficulty.standard);

      // Direct settings writes are the second layer; the snapshot stays the
      // single source of what the next run will use.
      settings
        ..contestId = 'ARRL-DX'
        ..contestModeId = TrainingMode.run.id;
      await settings.saveDifficultySelection(
        settings.difficultySelection.selectPreset(
          TrainingDifficulty.standard.id,
        ),
      );

      expect(container.read(effectiveContestProvider).id, 'CQ-WPX');
      expect(container.read(trainingOptionsProvider).mode, TrainingMode.pileup);
      expect(
        container
            .read(trainingOptionsProvider)
            .resolvedDifficulty
            .identity
            .presetId,
        'beginner',
      );
      expect(settings.contestId, 'CQ-WW-SSB');
      expect(settings.contestModeId, TrainingMode.run.id);
      expect(settings.difficulty, TrainingDifficulty.advanced);

      notifier.clearPendingReplay();

      expect(container.read(effectiveContestProvider).id, 'CQ-WW-SSB');
      expect(container.read(trainingOptionsProvider).mode, TrainingMode.run);
      expect(
        container
            .read(trainingOptionsProvider)
            .resolvedDifficulty
            .identity
            .presetId,
        'advanced',
      );
    },
  );

  test(
    'challenge projection follows the live run and restores ordinary settings',
    () async {
      final settings = await _settings();
      settings
        ..contestId = 'CQ-WW-SSB'
        ..contestModeId = TrainingMode.run.id
        ..incomingAccent = IncomingAccent.auto
        ..contestDuration = 10;
      await settings.saveDifficultySelection(
        settings.difficultySelection.selectPreset(
          TrainingDifficulty.beginner.id,
        ),
      );
      final manager = _stubManager(settings);
      addTearDown(manager.close);
      final container = _container(settings, manager: manager);
      final notifier = container.read(settingsStateProvider.notifier);

      final challenge = _challenge();
      settings.armChallenge(challenge);

      // Armed phase: duration and accent come from the challenge too.
      expect(container.read(effectiveContestProvider).id, 'CQ-WPX');
      var options = container.read(trainingOptionsProvider);
      expect(options.mode, TrainingMode.pileup);
      expect(options.resolvedDifficulty.identity.presetId, 'advanced');
      expect(options.duration, 15);
      expect(options.incomingAccent, IncomingAccent.japan);

      notifier
        ..contestId = 'ARRL-DX'
        ..setMode(TrainingMode.run)
        ..setDifficulty(TrainingDifficulty.beginner);
      expect(settings.contestId, 'CQ-WW-SSB');
      expect(settings.contestModeId, TrainingMode.run.id);
      expect(settings.difficulty, TrainingDifficulty.beginner);

      // Start consumes the snapshot; the live run takes over the projection.
      manager.start(_runFromChallenge(challenge));
      notifier.clearPendingChallenge();
      await pumpEventQueue();
      expect(settings.pendingChallenge, isNull);
      expect(container.read(effectiveContestProvider).id, 'CQ-WPX');
      options = container.read(trainingOptionsProvider);
      expect(options.mode, TrainingMode.pileup);
      expect(options.resolvedDifficulty.identity.presetId, 'advanced');
      expect(options.duration, 15);
      expect(options.incomingAccent, IncomingAccent.japan);

      manager.stop();
      await pumpEventQueue();
      expect(settings.pendingChallenge, isNull);
      expect(settings.contestId, 'CQ-WW-SSB');
      expect(container.read(effectiveContestProvider).id, 'CQ-WW-SSB');
      options = container.read(trainingOptionsProvider);
      expect(options.mode, TrainingMode.run);
      expect(options.resolvedDifficulty.identity.presetId, 'beginner');
      expect(options.duration, 10);
      expect(options.incomingAccent, IncomingAccent.auto);
    },
  );

  test('the state notifier writes the language through', () async {
    final settings = await _settings();
    final container = _container(settings);
    addTearDown(container.dispose);

    container.read(settingsStateProvider.notifier).language =
        AppLanguage.japanese;

    expect(settings.language, AppLanguage.japanese);
    expect(settings.languageNotifier.value, AppLanguage.japanese);
  });
}

ProviderContainer _container(AppSettings settings, {ContestManager? manager}) {
  return createTestContainer(
    overrides: [
      appSettingsProvider.overrideWithValue(settings),
      contestManagerProvider.overrideWithValue(
        manager ?? _stubManager(settings),
      ),
    ],
  );
}

_StubContestManager _stubManager(AppSettings settings) {
  final database = AppDatabase(
    LazyDatabase(
      () async =>
          throw StateError('The providers must not touch the database.'),
    ),
  );
  final dataManager = ContestDataManager(
    audio: ContestAudioPorts(
      audioLoader: AudioLoader(),
      audioPlayer: AudioPlayer(),
      appSettings: settings,
    ),
    storage: ContestStoragePorts(
      appDatabase: database,
      callsignLoader: CallsignLoader(),
      dxccManager: DxccManager(database: database),
    ),
    inputHandler: ContestInputHandler(),
  );
  return _StubContestManager(contestDataManager: dataManager);
}

PendingChallenge _challenge() => PendingChallenge(
  session: TrainingSession(
    contestId: 'CQ-WPX',
    contestName: 'CQ WPX',
    modeId: TrainingMode.pileup.id,
    difficultyId: TrainingDifficulty.advanced.id,
  ),
  setup: TrainingSetup(
    seeds: const TrainingSeeds(questionSeed: 778899, audioSeed: 112233),
    durationMinutes: 15,
    accentId: IncomingAccent.japan.id,
  ),
  target: const ChallengeTarget(
    result: TrainingRunScore(score: 9870, qsoCount: 33, correctCount: 32),
    effectiveDurationSeconds: 900,
    challengerCallsign: 'BA4YYY',
  ),
  armedAtUtc: DateTime.utc(2026, 12, 13),
);

TrainingRunMetadata _runFromChallenge(PendingChallenge challenge) =>
    TrainingRunMetadata(
      session: TrainingSession(
        contestId: challenge.contestId,
        contestName: challenge.contestName,
        modeId: challenge.modeId,
        difficultyId: challenge.difficultyId,
      ),
      environment: TrainingRunEnvironment(
        seeds: TrainingSeeds(
          questionSeed: challenge.questionSeed,
          audioSeed: challenge.audioSeed,
        ),
        accentId: challenge.accentId,
        configuredDurationMinutes: challenge.durationMinutes,
      ),
      start: TrainingRunStart(
        runId: 'challenge-run',
        startedAt: DateTime.utc(2026, 12, 13),
      ),
      challengeTarget: challenge.target,
    );

/// Drives `activeRun` and the session phase the way `ContestManager` does, so
/// the derived providers see a real run lifecycle instead of a frozen field.
class _StubContestManager extends ContestManager {
  new({required super.contestDataManager});

  final _running = StreamController<bool>.broadcast();
  final _phases = StreamController<ContestSessionPhase>.broadcast();
  TrainingRunMetadata? _run;
  ContestSessionPhase _phase = ContestSessionPhase.idle;

  @override
  Stream<bool> get isContestRunningStream => _running.stream;

  @override
  Stream<ContestSessionPhase> get sessionPhaseStream => _phases.stream;

  @override
  ContestSessionPhase get sessionPhase => _phase;

  @override
  bool get isContestRunning => _run != null;

  @override
  TrainingRunMetadata? get activeRun => _run;

  void start(TrainingRunMetadata run) {
    _run = run;
    _running.add(true);
    _phase = ContestSessionPhase.running;
    _phases.add(ContestSessionPhase.running);
  }

  void stop() {
    _run = null;
    _running.add(false);
    _phase = ContestSessionPhase.idle;
    _phases.add(ContestSessionPhase.idle);
  }

  Future<void> close() async {
    await _running.close();
    await _phases.close();
  }
}

Future<AppSettings> _settings() async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  return AppSettings(prefs: prefs);
}
