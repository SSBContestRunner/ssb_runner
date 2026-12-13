import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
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
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/main_page/settings_cubits.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test(
    'cubits follow direct settings writes and ignore unchanged values',
    () async {
      final settings = await _settings();
      final contestCubit = ContestSettingCubit(appSettings: settings);
      final optionsCubit = TrainingOptionsCubit(settings);
      final callsignCubit = StationCallsignCubit(appSettings: settings);
      addTearDown(() async {
        await contestCubit.close();
        await optionsCubit.close();
        await callsignCubit.close();
      });

      var contestEmits = 0;
      var optionEmits = 0;
      var callsignEmits = 0;
      contestCubit.stream.listen((_) => contestEmits++);
      optionsCubit.stream.listen((_) => optionEmits++);
      callsignCubit.stream.listen((_) => callsignEmits++);

      settings.contestId = 'CQ-WW-SSB';
      expect(contestCubit.state.id, 'CQ-WW-SSB');
      await pumpEventQueue();
      expect(contestEmits, 1);

      settings
        ..difficulty = TrainingDifficulty.advanced
        ..contestDuration = 30;
      expect(optionsCubit.state.difficulty, TrainingDifficulty.advanced);
      expect(optionsCubit.state.duration, 30);
      expect(optionsCubit.durationController.text, '30');
      await pumpEventQueue();
      expect(optionEmits, 2);

      settings.stationCallsign = 'BI1QJQ';
      expect(callsignCubit.state, 'BI1QJQ');
      await pumpEventQueue();
      expect(callsignEmits, 1);

      // A revision bump with an identical value must not stream a duplicate.
      settings
        ..contestId = 'CQ-WW-SSB'
        ..difficulty = TrainingDifficulty.advanced;
      await pumpEventQueue();
      expect(contestEmits, 1);
      expect(optionEmits, 2);
    },
  );

  test(
    'armed replays project effective values and lock every write path',
    () async {
      final settings = await _settings();
      settings
        ..contestId = 'CQ-WW-SSB'
        ..contestModeId = TrainingMode.run.id
        ..difficulty = TrainingDifficulty.advanced;
      final contestCubit = ContestSettingCubit(appSettings: settings);
      final optionsCubit = TrainingOptionsCubit(settings);
      addTearDown(() async {
        await contestCubit.close();
        await optionsCubit.close();
      });

      settings.armReplay(
        PendingReplay(
          runId: 'wpx-run',
          contestId: 'CQ-WPX',
          contestName: 'CQ WPX',
          modeId: TrainingMode.pileup.id,
          difficultyId: TrainingDifficulty.beginner.id,
          questionSeed: 42,
          audioSeed: 43,
          armedAtUtc: DateTime.utc(2026),
        ),
      );

      expect(contestCubit.state.id, 'CQ-WPX');
      expect(optionsCubit.state.mode, TrainingMode.pileup);
      expect(optionsCubit.state.difficulty, TrainingDifficulty.beginner);
      expect(settings.contestId, 'CQ-WW-SSB');
      expect(settings.contestModeId, TrainingMode.run.id);
      expect(settings.difficulty, TrainingDifficulty.advanced);

      // Cubit writers are the first defence layer.
      contestCubit.changeContest('ARRL-DX');
      optionsCubit
        ..setMode(TrainingMode.run)
        ..setDifficulty(TrainingDifficulty.standard);

      // Direct settings writes are the second layer; the snapshot stays the
      // single source of what the next run will use.
      settings
        ..contestId = 'ARRL-DX'
        ..contestModeId = TrainingMode.run.id
        ..difficulty = TrainingDifficulty.standard;

      expect(contestCubit.state.id, 'CQ-WPX');
      expect(optionsCubit.state.mode, TrainingMode.pileup);
      expect(optionsCubit.state.difficulty, TrainingDifficulty.beginner);
      expect(settings.contestId, 'CQ-WW-SSB');
      expect(settings.contestModeId, TrainingMode.run.id);
      expect(settings.difficulty, TrainingDifficulty.advanced);

      settings.clearPendingReplay();

      expect(contestCubit.state.id, 'CQ-WW-SSB');
      expect(optionsCubit.state.mode, TrainingMode.run);
      expect(optionsCubit.state.difficulty, TrainingDifficulty.advanced);
    },
  );

  test(
    'challenge projection follows the live run and restores ordinary settings',
    () async {
      final settings = await _settings();
      settings
        ..contestId = 'CQ-WW-SSB'
        ..contestModeId = TrainingMode.run.id
        ..difficulty = TrainingDifficulty.beginner
        ..incomingAccent = IncomingAccent.auto
        ..contestDuration = 10;
      final manager = _stubManager(settings);
      final contestCubit = ContestSettingCubit(
        appSettings: settings,
        contestManager: manager,
      );
      final optionsCubit = TrainingOptionsCubit(
        settings,
        contestManager: manager,
      );
      addTearDown(() async {
        await contestCubit.close();
        await optionsCubit.close();
        await manager.dispose();
      });

      final challenge = _challenge();
      settings.armChallenge(challenge);

      // Armed phase: duration and accent come from the challenge too.
      expect(contestCubit.state.id, 'CQ-WPX');
      expect(optionsCubit.state.mode, TrainingMode.pileup);
      expect(optionsCubit.state.difficulty, TrainingDifficulty.advanced);
      expect(optionsCubit.state.duration, 15);
      expect(optionsCubit.state.incomingAccent, IncomingAccent.japan);

      contestCubit.changeContest('ARRL-DX');
      optionsCubit
        ..setMode(TrainingMode.run)
        ..setDifficulty(TrainingDifficulty.beginner);
      expect(settings.contestId, 'CQ-WW-SSB');
      expect(settings.contestModeId, TrainingMode.run.id);
      expect(settings.difficulty, TrainingDifficulty.beginner);

      // Start consumes the snapshot; the live run takes over the projection.
      manager.start(_runFromChallenge(challenge));
      settings.clearPendingChallenge();
      await pumpEventQueue();
      expect(settings.pendingChallenge, isNull);
      expect(contestCubit.state.id, 'CQ-WPX');
      expect(optionsCubit.state.mode, TrainingMode.pileup);
      expect(optionsCubit.state.difficulty, TrainingDifficulty.advanced);
      expect(optionsCubit.state.duration, 15);
      expect(optionsCubit.state.incomingAccent, IncomingAccent.japan);

      manager.stop();
      await pumpEventQueue();
      expect(settings.pendingChallenge, isNull);
      expect(settings.contestId, 'CQ-WW-SSB');
      expect(contestCubit.state.id, 'CQ-WW-SSB');
      expect(optionsCubit.state.mode, TrainingMode.run);
      expect(optionsCubit.state.difficulty, TrainingDifficulty.beginner);
      expect(optionsCubit.state.duration, 10);
      expect(optionsCubit.state.incomingAccent, IncomingAccent.auto);
    },
  );
}

_StubContestManager _stubManager(AppSettings settings) {
  final database = AppDatabase(
    LazyDatabase(
      () async => throw StateError('The cubits must not touch the database.'),
    ),
  );
  final dataManager = ContestDataManager(
    audioLoader: AudioLoader(),
    audioPlayer: AudioPlayer(),
    appSettings: settings,
    appDatabase: database,
    callsignLoader: CallsignLoader(),
    dxccManager: DxccManager(database: database),
    inputHandler: ContestInputHandler(),
  );
  return _StubContestManager(contestDataManager: dataManager);
}

PendingChallenge _challenge() => PendingChallenge(
  contestId: 'CQ-WPX',
  contestName: 'CQ WPX',
  modeId: TrainingMode.pileup.id,
  difficultyId: TrainingDifficulty.advanced.id,
  accentId: IncomingAccent.japan.id,
  durationMinutes: 15,
  questionSeed: 778899,
  audioSeed: 112233,
  target: const ChallengeTarget(
    challengerCallsign: 'BA4YYY',
    score: 9870,
    qsoCount: 33,
    correctCount: 32,
    effectiveDurationSeconds: 900,
  ),
  armedAtUtc: DateTime.utc(2026, 12, 13),
);

TrainingRunMetadata _runFromChallenge(PendingChallenge challenge) =>
    TrainingRunMetadata(
      runId: 'challenge-run',
      contestId: challenge.contestId,
      contestName: challenge.contestName,
      modeId: challenge.modeId,
      difficultyId: challenge.difficultyId,
      questionSeed: challenge.questionSeed,
      audioSeed: challenge.audioSeed,
      accentId: challenge.accentId,
      configuredDurationMinutes: challenge.durationMinutes,
      challengeTarget: challenge.target,
      startedAt: DateTime.utc(2026, 12, 13),
    );

class _StubContestManager extends ContestManager {
  new({required super.contestDataManager});

  final _running = StreamController<bool>.broadcast();
  TrainingRunMetadata? _run;

  @override
  Stream<bool> get isContestRunningStream => _running.stream;

  @override
  bool get isContestRunning => _run != null;

  @override
  TrainingRunMetadata? get activeRun => _run;

  void start(TrainingRunMetadata run) {
    _run = run;
    _running.add(true);
  }

  void stop() {
    _run = null;
    _running.add(false);
  }

  Future<void> dispose() => _running.close();
}

Future<AppSettings> _settings() async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  return AppSettings(prefs: prefs);
}
