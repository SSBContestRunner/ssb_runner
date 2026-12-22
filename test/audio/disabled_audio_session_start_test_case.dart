import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/platform/compute/compute_pool.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/training_profile.dart';

class _DisabledAudioEngine implements AudioEngine {
  @override
  bool get isInitialized => false;

  @override
  AudioSegment? createSegment(Uint8List pcm) => null;

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async =>
      false;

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
  void setNoiseBedVolume(double volume) {}

  @override
  void setNoiseBedPaused({required bool paused}) {}

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {}

  @override
  Future<void> stopNoiseBed() async {}
}

/// Records the background warm-up Future that [ContestManager.startContest]
/// fires without awaiting so the test can wait for that exact operation.
class _TrackingAudioLoader extends AudioLoader {
  Future<void>? warmUpFuture;

  @override
  Future<void> warmUp(AudioWarmUpRequest request) {
    final future = super.warmUp(request);
    warmUpFuture = future;
    return future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  tearDownAll(computePool.dispose);

  test(
    'starts CQ-WPX pile-up advanced cleanly when audio engine is disabled',
    () async {
      await computePool.dispose();
      // Mirrors a 4-logical-core host (e.g. i5-7300U) alongside warm-up and
      // 3-caller pile-up MP3 decoding.
      await computePool.init(maxWorkers: 3);

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      final settings = AppSettings(prefs: prefs)
        ..stationCallsign = 'BG9CHE'
        ..contestId = 'CQ-WPX'
        ..contestModeId = TrainingMode.pileup.id
        ..difficulty = TrainingDifficulty.advanced
        ..phonicType = PhonicType.mixed
        ..contestDuration = 10;

      final callsignLoader = CallsignLoader()
        ..callSigns.addAll(const <String>[
          'JA1ABC',
          'K1XYZ',
          'W6ZZZ',
          'G3AAA',
          'DL1BBB',
        ]);
      final dxccManager = DxccManager(database: db);
      final audioLoader = _TrackingAudioLoader();
      addTearDown(() async {
        await audioLoader.warmUpFuture;
      });
      final audioPlayer = AudioPlayer(engine: _DisabledAudioEngine());
      addTearDown(audioPlayer.stopPlay);

      final dataManager = ContestDataManager(
        audio: ContestAudioPorts(
          audioLoader: audioLoader,
          audioPlayer: audioPlayer,
          appSettings: settings,
        ),
        storage: ContestStoragePorts(
          appDatabase: db,
          callsignLoader: callsignLoader,
          dxccManager: dxccManager,
        ),
        inputHandler: ContestInputHandler(),
      );
      final contestManager = ContestManager(contestDataManager: dataManager);
      addTearDown(() async {
        audioLoader.dispose();
        await audioLoader.waitForWarmUp();
        contestManager.dispose();
      });

      final result = await contestManager.startContest().timeout(
        const Duration(seconds: 15),
      );
      expect(result.started, isTrue);
      expect(contestManager.isContestRunning, isTrue);

      final running = contestManager.contestRunningManager;
      expect(running, isNotNull);
      expect(running!.currentState, isA<WaitingCallCopy>());
      final state = running.currentState as WaitingCallCopy;
      expect(state.pileupCallsigns.length, greaterThanOrEqualTo(3));

      // Await the warm-up Future that startContest() fired without awaiting
      // instead of polling a flag that can still be false before the manifest
      // await yields. The tear-down above also settles it on an early failure.
      final warmUp = audioLoader.warmUpFuture;
      expect(
        warmUp,
        isNotNull,
        reason: 'startContest must start the background audio warm-up',
      );
      await warmUp!.timeout(const Duration(seconds: 15));
      expect(audioLoader.warmingUp.value, isFalse);
      expect(AudioLoader.debugActiveWarmUpCount, 0);

      final reviewFuture = contestManager.reviewStream.first;
      contestManager.stopContest();
      await reviewFuture.timeout(const Duration(seconds: 10));
      expect(contestManager.isContestRunning, isFalse);
      contestManager.dispose();
    },
  );
}
