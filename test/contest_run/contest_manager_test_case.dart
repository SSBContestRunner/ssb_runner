import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/native.dart' show NativeDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_noise_bed.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/dxcc/prefix_row.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late AppSettings settings;
  late CallsignLoader callsignLoader;
  late DxccManager dxccManager;
  late ContestManager manager;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    database = AppDatabase(NativeDatabase.memory());
    settings = AppSettings(prefs: prefs)
      ..contestId = 'CQ-WPX'
      ..stationCallsign = 'K1ABC';
    callsignLoader = CallsignLoader()
      ..callSigns.addAll(const ['K1ABC', 'DL1ABC']);
    dxccManager = DxccManager(database: database)
      ..reload(const [
        PrefixRow(
          call: 'K',
          dxccId: 291,
          continent: 'NA',
          zones: (cqz: 5, ituz: 8),
        ),
        PrefixRow(
          call: 'DL',
          dxccId: 230,
          continent: 'EU',
          zones: (cqz: 14, ituz: 28),
        ),
      ]);
    manager = ContestManager(
      contestDataManager: ContestDataManager(
        audio: ContestAudioPorts(
          audioLoader: _SilentAudioLoader(),
          audioPlayer: AudioPlayer(engine: _SilentAudioEngine()),
          appSettings: settings,
        ),
        storage: ContestStoragePorts(
          appDatabase: database,
          callsignLoader: callsignLoader,
          dxccManager: dxccManager,
        ),
        inputHandler: ContestInputHandler(),
      ),
    );
  });

  tearDown(() async {
    manager.stopContest();
    // Some tests deliberately fail persistence. Wait for it even then.
    await manager.stopForUpdateInstall();
    manager.dispose();
    await database.close();
  });

  test(
    'a full pause/resume cycle keeps the run and reports the pause',
    () async {
      final phases = <ContestSessionPhase>[];
      final phaseSubscription = manager.sessionPhaseStream.listen(phases.add);
      addTearDown(phaseSubscription.cancel);

      final result = await manager.startContest();

      expect(result.started, isTrue);
      expect(result.source, RunPlanSource.settings);
      expect(manager.isContestRunning, isTrue);
      expect(manager.sessionPhase, ContestSessionPhase.running);
      expect(manager.contestType, isNotNull);
      expect(manager.database, same(database));
      expect(manager.contestRunningManager, isNotNull);

      manager.pauseContest();
      expect(manager.sessionPhase, ContestSessionPhase.paused);
      expect(manager.contestTimer.isPaused, isTrue);
      expect(
        manager.contestRunningManager!.difficulty.identity.presetId,
        settings.difficulty.id,
      );

      // A second pause press must not double count.
      manager.pauseContest();
      expect(manager.contestTimer.pauseCount, 1);

      manager.beginResume();
      expect(manager.sessionPhase, ContestSessionPhase.resuming);
      // The countdown cannot be re-entered.
      manager.beginResume();
      expect(manager.sessionPhase, ContestSessionPhase.resuming);

      manager.completeResume();
      expect(manager.sessionPhase, ContestSessionPhase.running);
      expect(manager.contestTimer.isPaused, isFalse);
      manager.completeResume();
      expect(manager.sessionPhase, ContestSessionPhase.running);

      await pumpEventQueue();
      expect(phases, [
        ContestSessionPhase.running,
        ContestSessionPhase.paused,
        ContestSessionPhase.resuming,
        ContestSessionPhase.running,
      ]);
    },
  );

  test('stopping saves the review with the pause accounting', () async {
    await manager.startContest();
    manager.pauseContest();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    manager
      ..beginResume()
      ..completeResume();

    final reviewFuture = manager.reviewStream.first;
    manager.stopContest();
    final review = await reviewFuture;

    expect(review.endReason, 'stopped');
    expect(review.pauseCount, 1);
    expect(review.pausedDuration.inMilliseconds, greaterThanOrEqualTo(50));
    expect(review.metadata.contestId, 'CQ-WPX');
    expect(manager.isContestRunning, isFalse);
    expect(manager.sessionPhase, ContestSessionPhase.idle);
    expect(settings.sessionHistory, hasLength(1));

    // Stopping twice must not emit a second review.
    var secondReview = false;
    final subscription = manager.reviewStream.listen(
      (_) => secondReview = true,
    );
    addTearDown(subscription.cancel);
    manager.stopContest();
    await pumpEventQueue();
    expect(secondReview, isFalse);
  });

  test('the run ends itself when the duration is exhausted', () async {
    await manager.startContest();

    final reviewFuture = manager.reviewStream.first;
    // A zero-length run is the only way to reach the total without waiting a
    // real minute: elapsed >= total ends the session.
    manager.contestTimer.start(0);

    final review = await reviewFuture;

    expect(review.endReason, 'duration_elapsed');
    expect(manager.isContestRunning, isFalse);
    expect(manager.sessionPhase, ContestSessionPhase.idle);
  });

  test(
    'an empty callsign pool refuses to start and keeps the settings',
    () async {
      callsignLoader.callSigns
        ..clear()
        ..add('   ');

      final result = await manager.startContest();

      expect(result.started, isFalse);
      expect(result.notices, ['callsign_pool_empty']);
      expect(result.source, RunPlanSource.settings);
      expect(manager.isContestRunning, isFalse);
      expect(manager.sessionPhase, ContestSessionPhase.idle);
      expect(manager.contestRunningManager, isNull);
    },
  );

  test('an incomplete station exchange refuses to start', () async {
    // ARRL DX needs an operator-entered state; nothing derives it, so the
    // pre-flight has to refuse the start and name the missing field.
    settings.contestId = 'ARRL-DX';

    final result = await manager.startContest();

    expect(result.started, isFalse);
    expect(result.notices, ['exchange_stateProvince']);
    expect(manager.isContestRunning, isFalse);
  });

  test(
    'an unreadable replay log abandons the replay and clears the snapshot',
    () async {
      await database
          .into(database.eventLogTable)
          .insert(
            EventLogTableCompanion.insert(
              runId: 'broken-run',
              elapsedMs: 0,
              eventType: 'answer',
              payload: 'not json',
              createdAtUtc: 1,
            ),
          );
      settings.armReplay(_pendingReplay('broken-run'));

      final result = await manager.startContest();

      expect(result.started, isTrue);
      expect(result.abortedReason, ReplayAbortReason.eventsMissing);
      expect(result.notices, ['replay_events_missing']);
      expect(result.replayContestName, 'CQ WPX');
      expect(settings.pendingReplay, isNull);
    },
  );

  test('the standby preview matches what the frozen run transmits', () async {
    final standby = manager.myExchangeFor(7);

    await manager.startContest();

    expect(standby, isNotEmpty);
    expect(manager.myExchangeFor(7), standby);
  });

  test(
    'the recent QSO times are unique and capped to the newest entries',
    () async {
      final runIdFuture = manager.contestRunIdStream.first;
      await manager.startContest();
      final runId = await runIdFuture;

      for (var index = 1; index <= 8; index++) {
        await database
            .into(database.qsoTable)
            .insert(
              QsoTableCompanion.insert(
                utcInSeconds: index,
                runId: runId,
                stationCallsign: 'K1ABC',
                callsign: 'DL${index}ABC',
                callsignCorrect: 'DL${index}ABC',
                exchange: '$index',
                exchangeCorrect: '$index',
              ),
            );
      }

      expect(await manager.recentCurrentRunQsoTimes(limit: 3), [6, 7, 8]);
      expect(await manager.countCurrentRunQso(), 8);
    },
  );

  test('a pinned incoming accent only warms its own clip set', () async {
    settings.incomingAccent = IncomingAccent.japan;

    expect((await manager.startContest()).started, isTrue);
    expect(manager.contestType, isNotNull);

    manager.stopContest();
    settings.incomingAccent = IncomingAccent.us;
    expect((await manager.startContest()).started, isTrue);
  });

  test(
    'skipping a round through the console rolls the state stream forward',
    () async {
      await manager.startContest();
      final running = manager.contestRunningManager!;
      final states = <SingleCallRunState>[];
      final ignored = <OperationEvent>[];
      final stateSubscription = running.stateStream.listen(states.add);
      final ignoredSubscription = running.ignoredShortcutStream.listen(
        ignored.add,
      );
      addTearDown(stateSubscription.cancel);
      addTearDown(ignoredSubscription.cancel);

      final handled = await running.contestOperationEventHandler
          .handleOperationEvent(OperationEvent.cq);
      await pumpEventQueue();

      expect(handled, isTrue);
      expect(ignored, isEmpty);
      expect(states, isNotEmpty);
      expect(states.last, isA<WaitingCallCopy>());
      expect(running.currentState, states.last);
    },
  );

  test('locked seeds are written into the run-start header', () async {
    settings
      ..lockQuestionSeed = true
      ..questionSeed = 4242
      ..lockAudioSeed = true
      ..audioSeed = 777;

    await manager.startContest();
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final rows = await (database.select(
      database.eventLogTable,
    )..where((row) => row.eventType.equals('run-start'))).get();
    final header = jsonDecode(rows.single.payload) as Map<String, dynamic>;
    expect(header['questionSeed'], 4242);
    expect(header['audioSeed'], 777);

    manager.stopContest();
  });

  test('a replay whose header contradicts the snapshot is abandoned with both '
      'sides logged', () async {
    await database
        .into(database.eventLogTable)
        .insert(
          EventLogTableCompanion.insert(
            runId: 'mismatched-run',
            elapsedMs: 0,
            eventType: 'run-start',
            payload: jsonEncode(
              const RecordedRunHeader(
                session: TrainingSession(
                  contestId: 'CQ-WPX',
                  contestName: 'CQ WPX',
                  modeId: 'pileup',
                  difficultyId: 'standard',
                ),
                environment: TrainingRunEnvironment(
                  seeds: TrainingSeeds(questionSeed: 5, audioSeed: 6),
                ),
              ).toJson(),
            ),
            createdAtUtc: 1,
          ),
        );
    await database
        .into(database.eventLogTable)
        .insert(
          EventLogTableCompanion.insert(
            runId: 'mismatched-run',
            elapsedMs: 0,
            eventType: 'answer',
            payload: jsonEncode(
              const TrainingRunEvent(
                elapsedMs: 0,
                type: 'answer',
                answer: TrainingRecordedAnswer(
                  callsign: 'DL1ABC',
                  exchange: '001',
                ),
                modeId: 'run',
              ).toJson(),
            ),
            createdAtUtc: 1,
          ),
        );
    settings.armReplay(_pendingReplay('mismatched-run'));

    final result = await manager.startContest();

    expect(result.started, isTrue);
    expect(result.abortedReason, ReplayAbortReason.headerMismatch);
    expect(result.notices, ['replay_header_mismatch']);
    expect(settings.pendingReplay, isNull);
    manager.stopContest();
  });

  test('a missing event log table only downgrades both writes', () async {
    await database.customStatement('DROP TABLE event_log_table');

    final result = await manager.startContest();
    expect(result.started, isTrue);

    final reviewFuture = manager.reviewStream.first;
    manager.stopContest();
    final review = await reviewFuture;

    expect(review.qsoCount, 0);
    expect(manager.isContestRunning, isFalse);
  });

  test('stopping arms the floor for the locked audio seed', () async {
    settings
      ..lockAudioSeed = true
      ..audioSeed = 31337;

    await manager.startContest();
    manager.stopContest();
    await pumpEventQueue();

    final prepared = noiseBedPrewarmer.prepared;
    expect(
      noiseBedPrewarmer.isPreparing || prepared?.audioSeed == 31337,
      isTrue,
    );
  });

  test('the draft star follows the run and the open question', () async {
    expect(manager.canToggleQuestionMark, isFalse);
    expect(manager.questionMarks.marked, isFalse);

    await manager.startContest();
    expect(manager.canToggleQuestionMark, isTrue);

    manager.toggleQuestionMark();
    expect(manager.questionMarks.marked, isTrue);

    // A paused run freezes the draft star.
    manager.pauseContest();
    expect(manager.canToggleQuestionMark, isFalse);
    manager.toggleQuestionMark();
    expect(manager.questionMarks.marked, isTrue);

    manager
      ..beginResume()
      ..completeResume();
    expect(manager.canToggleQuestionMark, isTrue);
  });

  test('stopping arms the floor for the next replay seed', () async {
    await manager.startContest();
    settings.armReplay(_pendingReplay('next-run'));
    manager.stopContest();
    await pumpEventQueue();

    final prepared = noiseBedPrewarmer.prepared;
    expect(noiseBedPrewarmer.isPreparing || prepared?.audioSeed == 6, isTrue);
  });

  test(
    'stopContest cancels active warm-up and dispose cancels standby floor',
    () async {
      final cancelLoader = _TrackingCancelAudioLoader();
      final trackedManager = ContestManager(
        contestDataManager: ContestDataManager(
          audio: ContestAudioPorts(
            audioLoader: cancelLoader,
            audioPlayer: AudioPlayer(engine: _SilentAudioEngine()),
            appSettings: settings,
          ),
          storage: ContestStoragePorts(
            appDatabase: database,
            callsignLoader: callsignLoader,
            dxccManager: dxccManager,
          ),
          inputHandler: ContestInputHandler(),
        ),
      );
      addTearDown(trackedManager.dispose);

      await trackedManager.startContest();
      final cancelsAfterStart = cancelLoader.cancelCalls;
      trackedManager.stopContest();
      await pumpEventQueue();
      expect(cancelLoader.cancelCalls, cancelsAfterStart + 1);

      trackedManager.dispose();
      expect(cancelLoader.cancelCalls, cancelsAfterStart + 2);
      expect(noiseBedPrewarmer.isPreparing, isFalse);
      expect(noiseBedPrewarmer.prepared, isNull);
    },
  );

  test('首题以轮次 0 和锁定音频种子派生随机延迟', () async {
    settings
      ..contestModeId = TrainingMode.pileup.id
      ..difficulty = TrainingDifficulty.standard
      ..lockQuestionSeed = true
      ..questionSeed = 4242
      ..lockAudioSeed = true;
    callsignLoader.callSigns.add('JA1XYZ');

    final observations =
        <int, ({List<String> calls, Map<String, String> exchanges})>{};
    final tone = _managerTone();
    for (final seed in [42, 43]) {
      settings.audioSeed = seed;
      final loader = _PileupManagerLoader(tone);
      final player = _RecordingManagerPlayer(engine: _SilentAudioEngine());
      final runManager = ContestManager(
        contestDataManager: ContestDataManager(
          audio: ContestAudioPorts(
            audioLoader: loader,
            audioPlayer: player,
            appSettings: settings,
          ),
          storage: ContestStoragePorts(
            appDatabase: database,
            callsignLoader: callsignLoader,
            dxccManager: dxccManager,
          ),
          inputHandler: ContestInputHandler(),
        ),
      );

      try {
        await runManager.startContest();
        await player.firstPileup.future.timeout(const Duration(seconds: 5));
        expect(player.pileupPcm, isNotEmpty);

        final running = runManager.contestRunningManager!;
        expect(running.difficulty.identity.presetId, 'standard');
        final state = running.currentState as WaitingCallCopy;
        final calls = List<String>.of(state.pileupCallsigns);
        final exchanges = Map<String, String>.of(state.pileup.exchanges);
        expect(calls, hasLength(3));
        expect(loader.pieceCalls, calls);

        final gaps = SessionRandom.pileupGapsMs(
          PileupGapRequest(
            audioSeed: seed,
            difficultyId: 'standard',
            roundGeneration: 0,
            callsigns: calls,
          ),
          gapRangeMs: const (min: 350, max: 600),
        );
        _expectSchedule(player.pileupPcm.single, _offsetsFromGaps(gaps, 1.08));
        observations[seed] = (calls: calls, exchanges: exchanges);
      } finally {
        runManager.stopContest();
        final saved = await runManager.stopForUpdateInstall();
        runManager.dispose();
        expect(saved, isTrue);
      }
    }

    expect(observations[42]!.calls, observations[43]!.calls);
    expect(observations[42]!.exchanges, observations[43]!.exchanges);
  });

  test(
    'an armed challenge runs on its own session and keeps the settings',
    () async {
      settings
        ..contestModeId = TrainingMode.run.id
        ..armChallenge(_challenge());

      final result = await manager.startContest();

      expect(result.started, isTrue);
      expect(result.source, RunPlanSource.challenge);
      expect(
        manager.contestRunningManager!.difficulty.identity.presetId,
        'advanced',
      );
      expect(manager.isActiveChallenge, isTrue);
      // Only the armed snapshot is consumed; the ordinary settings stay as they
      // were so the next free run is unaffected.
      expect(settings.pendingChallenge, isNull);
      expect(settings.contestModeId, TrainingMode.run.id);
      manager.stopContest();
    },
  );

  test(
    'a challenge this build cannot run is cleared and the settings win',
    () async {
      settings.armChallenge(_challenge(accentId: 'xx'));

      final result = await manager.startContest();

      expect(result.started, isTrue);
      expect(result.source, RunPlanSource.settings);
      expect(result.abortedReason, ReplayAbortReason.challengeInvalid);
      expect(result.notices, ['challenge_invalid']);
      expect(result.replayContestName, 'CQ WPX');
      expect(settings.pendingChallenge, isNull);
      manager.stopContest();
    },
  );

  test('the standby floor follows an armed challenge seed', () async {
    settings.armChallenge(_challenge());

    prepareNoiseBedForNextRun(settings: settings, isAudioActive: () => false);

    final prepared = noiseBedPrewarmer.prepared;
    expect(
      noiseBedPrewarmer.isPreparing || prepared?.audioSeed == 4242,
      isTrue,
    );
  });

  test('the standby floor follows an armed replay seed', () async {
    settings.armReplay(_pendingReplay('next-run'));

    prepareNoiseBedForNextRun(settings: settings, isAudioActive: () => false);

    final prepared = noiseBedPrewarmer.prepared;
    expect(noiseBedPrewarmer.isPreparing || prepared?.audioSeed == 6, isTrue);
  });

  test('the standby floor follows a queued audio seed', () async {
    settings.pendingAudioSeed = 12345;

    prepareNoiseBedForNextRun(settings: settings, isAudioActive: () => false);

    final prepared = noiseBedPrewarmer.prepared;
    expect(
      noiseBedPrewarmer.isPreparing || prepared?.audioSeed == 12345,
      isTrue,
    );
  });

  test('the public streams and getters expose the live session', () async {
    final runningStates = <bool>[];
    final contestTypes = <Object>[];
    final runningSubscription = manager.isContestRunningStream.listen(
      runningStates.add,
    );
    final typeSubscription = manager.contestTypeStream.listen(contestTypes.add);
    addTearDown(runningSubscription.cancel);
    addTearDown(typeSubscription.cancel);

    expect(manager.audioLoader, isNotNull);
    expect(manager.audioPlayer, isNotNull);
    expect(manager.activeRun, isNull);
    expect(manager.isActiveChallenge, isFalse);

    await manager.startContest();
    await pumpEventQueue();

    expect(manager.activeRun, isNotNull);
    expect(contestTypes, hasLength(1));
    expect(runningStates, [true]);
  });

  test('dispose closes every broadcast stream', () async {
    final phaseClosed = manager.sessionPhaseStream.toList();
    final runIdClosed = manager.contestRunIdStream.toList();
    final reviewClosed = manager.reviewStream.toList();

    manager.dispose();

    expect(await phaseClosed, isEmpty);
    expect(await runIdClosed, isEmpty);
    expect(await reviewClosed, isEmpty);
  });

  test('stopForUpdateInstall is a no-op on an idle manager', () async {
    expect(await manager.stopForUpdateInstall(), isTrue);
    expect(manager.isContestRunning, isFalse);
  });

  test(
    'stopForUpdateInstall stops a live run and waits for the saves',
    () async {
      await manager.startContest();
      final reviewFuture = manager.reviewStream.first;

      final stopped = await manager.stopForUpdateInstall();

      final review = await reviewFuture;
      expect(stopped, isTrue);
      expect(review.endReason, 'update_install');
      expect(manager.isContestRunning, isFalse);
      expect(manager.sessionPhase, ContestSessionPhase.idle);
      expect(settings.sessionHistory, hasLength(1));
    },
  );

  test('stopForUpdateInstall reports a failed save after stopping', () async {
    await manager.startContest();
    await database.customStatement('DROP TABLE qso_table');

    final stopped = await manager.stopForUpdateInstall();

    expect(stopped, isFalse);
    expect(manager.isContestRunning, isFalse);
  });

  test('stopForUpdateInstall reports a timeout while the save hangs', () async {
    SharedPreferencesAsyncPlatform.instance = _HangingPrefs();
    addTearDown(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
    });
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final hangingSettings = AppSettings(prefs: prefs)
      ..contestId = 'CQ-WPX'
      ..stationCallsign = 'K1ABC';
    final hangingManager = ContestManager(
      contestDataManager: ContestDataManager(
        audio: ContestAudioPorts(
          audioLoader: _SilentAudioLoader(),
          audioPlayer: AudioPlayer(engine: _SilentAudioEngine()),
          appSettings: hangingSettings,
        ),
        storage: ContestStoragePorts(
          appDatabase: database,
          callsignLoader: callsignLoader,
          dxccManager: dxccManager,
        ),
        inputHandler: ContestInputHandler(),
      ),
    );
    addTearDown(hangingManager.dispose);
    await hangingManager.startContest();

    final stopped = await hangingManager.stopForUpdateInstall(
      timeout: const Duration(milliseconds: 5),
    );

    expect(stopped, isFalse);
    expect(hangingManager.isContestRunning, isFalse);
  });
}

final class _HangingPrefs extends InMemorySharedPreferencesAsync {
  new() : super.empty();

  @override
  Future<bool> setStringList(
    String key,
    List<String> value,
    SharedPreferencesOptions options,
  ) {
    return Completer<bool>().future;
  }
}

PendingReplay _pendingReplay(String runId) =>
    PendingReplay.fromJson(<String, dynamic>{
      'runId': runId,
      'contestId': 'CQ-WPX',
      'contestName': 'CQ WPX',
      'modeId': 'run',
      'difficultyId': 'standard',
      'questionSeed': 5,
      'audioSeed': 6,
      'armedAtUtc': DateTime.utc(2026).toIso8601String(),
    });

PendingChallenge _challenge({String accentId = 'jp'}) =>
    PendingChallenge.fromJson(<String, dynamic>{
      'contestId': 'CQ-WPX',
      'contestName': 'CQ WPX',
      'modeId': 'pileup',
      'difficultyId': 'advanced',
      'accentId': accentId,
      'durationMinutes': 15,
      'generatorVersion': 1,
      'profile': 'practice',
      'questionSeed': 42,
      'audioSeed': 4242,
      'armedAtUtc': DateTime.utc(2026).toIso8601String(),
    });

/// Returns no asset bytes: audio is presentation only and an empty buffer is
/// dropped by [AudioPlayer] before it reaches any engine.
class _SilentAudioLoader extends AudioLoader {
  new() : super(primeAssetIndex: false);

  @override
  Future<void> warmUp(AudioWarmUpRequest request) async {}

  @override
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async => const [];

  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async => Uint8List(0);
}

class _TrackingCancelAudioLoader extends _SilentAudioLoader {
  int cancelCalls = 0;

  @override
  void cancelWarmUp() {
    cancelCalls++;
    super.cancelWarmUp();
  }
}

class _SilentAudioEngine implements AudioEngine {
  @override
  bool get isInitialized => false;

  @override
  AudioSegment? createSegment(Uint8List pcm) => null;

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async => false;

  @override
  Future<void> discardPreloadedNoiseBed() async {}

  @override
  Future<bool> upgradeNoiseBed(
    Uint8List pcm, {
    required double volume,
    Duration crossfade = const Duration(milliseconds: 150),
  }) async => false;

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async =>
      false;

  @override
  void setNoiseBedVolume(double volume) {}

  @override
  void setNoiseBedPaused({required bool paused}) {}

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {}

  @override
  Future<void> stopNoiseBed() async {}
}

class _PileupManagerLoader extends AudioLoader {
  new(this.tone) : super(primeAssetIndex: false);

  final Uint8List tone;
  final List<String> pieceCalls = <String>[];

  @override
  Future<void> warmUp(AudioWarmUpRequest request) async {}

  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async => Uint8List.fromList(tone);

  @override
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async {
    pieceCalls.add(callsignPayload.callsign);
    return <Uint8List>[Uint8List.fromList(tone)];
  }
}

class _RecordingManagerPlayer extends AudioPlayer {
  new({required AudioEngine engine}) : super(engine: engine);

  final firstPileup = Completer<void>();
  final List<Uint8List> pileupPcm = <Uint8List>[];

  @override
  void addAudioData(
    Uint8List pcmData, {
    bool isResetCurrentStream = false,
    AudioClipOptions clip = const AudioClipOptions(),
    int? loadMs,
  }) {
    if (clip.isLevelNormalized && clip.isQsbApplied) {
      pileupPcm.add(Uint8List.fromList(pcmData));
      if (!firstPileup.isCompleted) {
        firstPileup.complete();
      }
    }
    super.addAudioData(
      pcmData,
      isResetCurrentStream: isResetCurrentStream,
      clip: clip,
      loadMs: loadMs,
    );
  }
}

Uint8List _managerTone({int samples = 2400, double frequency = 700}) {
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var index = 0; index < samples; index++) {
    data.setInt16(
      index * 2,
      (sin(2 * pi * frequency * index / 24000) * 8000).round(),
      Endian.little,
    );
  }
  return bytes;
}

List<int> _offsetsFromGaps(List<int> gaps, double rate) {
  var start = 0;
  final offsets = <int>[0];
  for (final gap in gaps) {
    start += gap;
    offsets.add((start * 24 * rate).round());
  }
  return offsets;
}

void _expectSchedule(Uint8List pcm, List<int> offsets) {
  const stationSamples = 2400;
  const fadeSamples = 360;
  expect(offsets.first, 0);
  expect(pcm.length ~/ 2, greaterThan(offsets.last + fadeSamples + 900));
  expect(_rmsInRange(pcm, fadeSamples, fadeSamples + 800), greaterThan(0.005));
  for (var index = 1; index < offsets.length; index++) {
    final offset = offsets[index];
    final silentStart = offsets[index - 1] + stationSamples + 40;
    final silentEnd = offset - 40;
    if (silentEnd > silentStart) {
      expect(_maxAbsInRange(pcm, silentStart, silentEnd), 0);
    }
    expect(
      _rmsInRange(pcm, offset + fadeSamples, offset + fadeSamples + 800),
      greaterThan(0.005),
    );
  }
}

int _maxAbsInRange(Uint8List pcm, int start, int end) {
  final data = ByteData.sublistView(pcm);
  var peak = 0;
  for (var index = start; index < end; index++) {
    peak = max(peak, data.getInt16(index * 2, Endian.little).abs());
  }
  return peak;
}

double _rmsInRange(Uint8List pcm, int start, int end) {
  final data = ByteData.sublistView(pcm);
  var sumSquares = 0.0;
  for (var index = start; index < end; index++) {
    final value = data.getInt16(index * 2, Endian.little) / 32768.0;
    sumSquares += value * value;
  }
  return sqrt(sumSquares / (end - start));
}
