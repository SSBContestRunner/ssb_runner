import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/audio/qso_voice_replay_service.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer_base.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Renderer that only finishes when the test completes it.
class _ManualRenderer implements NoiseBedRenderer {
  final List<Completer<NoiseBedRenderResult>> pending =
      <Completer<NoiseBedRenderResult>>[];

  @override
  bool get rendersOffMainThread => true;

  @override
  Future<NoiseBedRenderResult> render(
    SsbSimConfig config,
    Duration duration, {
    bool Function()? isAudioActive,
  }) {
    final completer = Completer<NoiseBedRenderResult>();
    pending.add(completer);
    return completer.future;
  }

  void complete() => pending.last.complete(
    NoiseBedRenderResult(
      pcm: Uint8List(480),
      rms: noiseBedReferenceRms,
      offMainThread: true,
    ),
  );
}

class _FakeEngine implements AudioEngine {
  final List<_FakeSegment> segments = <_FakeSegment>[];

  @override
  bool get isInitialized => true;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    final segment = _FakeSegment();
    segments.add(segment);
    return segment;
  }

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async => false;

  @override
  Future<void> discardPreloadedNoiseBed() async {}

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async =>
      false;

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

class _FakeSegment implements AudioSegment {
  final StreamController<void> _finished = StreamController<void>.broadcast();

  bool stopped = false;

  @override
  Stream<void> get finished => _finished.stream;

  @override
  bool get hasVoice => true;

  @override
  void start() {}

  @override
  void pause() {}

  @override
  void resume() {}

  @override
  Future<void> stop() async => stopped = true;

  @override
  Future<void> dispose() async {}
}

class _RecordingPlayer extends AudioPlayer {
  new() : super(engine: _FakeEngine());

  final List<AudioTrainingProfile?> profiles = <AudioTrainingProfile?>[];
  int stopPlayCalls = 0;
  int resetStreamCalls = 0;

  @override
  void setTrainingProfile(AudioTrainingProfile? profile) {
    profiles.add(profile);
    super.setTrainingProfile(profile);
  }

  @override
  void stopPlay() {
    stopPlayCalls++;
    super.stopPlay();
  }

  @override
  void resetStream() {
    resetStreamCalls++;
    super.resetStream();
  }
}

class _FakeLoader extends AudioLoader {
  @override
  Future<Uint8List> loadCallsignWithDirs(
    String accentDir,
    String callsign,
    List<String> dirs,
  ) async => Uint8List(0);

  @override
  Future<Uint8List> loadReplayRstAudio(String accentDir) async => Uint8List(0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('NoiseBedPrewarmer state', () {
    test(
      'reports its renderer, the in-flight render and the prepared slot',
      () async {
        final renderer = _ManualRenderer();
        final prewarmer = NoiseBedPrewarmer(renderer: renderer);

        expect(prewarmer.renderer, same(renderer));
        expect(prewarmer.prepared, isNull);
        expect(prewarmer.isPreparing, isFalse);

        final standard = TrainingDifficulty.standard.resolve(TrainingMode.run);
        final pending = prewarmer.prepare(difficulty: standard, audioSeed: 11);
        expect(prewarmer.isPreparing, isTrue);
        expect(renderer.pending, hasLength(1));

        renderer.complete();
        await pending;

        expect(prewarmer.isPreparing, isFalse);
        final prepared = prewarmer.prepared;
        expect(prepared, isNotNull);
        expect(prepared!.audioSeed, 11);
        expect(prepared.difficulty, standard);
        expect(prepared.offMainThread, isTrue);
        expect(prewarmer.preparedForDifficulty(standard), same(prepared));
        expect(
          prewarmer.preparedForDifficulty(
            TrainingDifficulty.beginner.resolve(TrainingMode.run),
          ),
          isNull,
        );
      },
    );
  });

  group('QsoVoiceReplayService transport', () {
    late _RecordingPlayer player;
    late QsoVoiceReplayService service;

    setUp(() async {
      final prefs = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      );
      player = _RecordingPlayer();
      service = QsoVoiceReplayService(
        audioLoader: _FakeLoader(),
        audioPlayer: player,
        appSettings: AppSettings(prefs: prefs),
      );
    });

    test('interrupt drops whatever the replay was playing', () {
      service
        ..prepare()
        ..play(Uint8List(16));
      expect(player.isPlaying(), isTrue);

      service.interrupt();

      expect(player.resetStreamCalls, 1);
      expect(player.isPlaying(), isFalse);
      service.finish();
    });

    test('abandon leaves the player to the contest that took it over', () {
      service.prepare();
      expect(player.profiles, hasLength(1));

      service
        ..abandon()
        ..finish();

      // Nothing is torn down: the contest owns the installed profile now.
      expect(player.stopPlayCalls, 0);
      expect(player.profiles, hasLength(1));

      // A later replay prepares its own environment again.
      service.prepare();
      expect(player.profiles, hasLength(2));
      service.finish();
      expect(player.stopPlayCalls, 1);
      expect(player.profiles.last, isNull);
    });

    test('finish is safe to call twice', () {
      service
        ..prepare()
        ..finish()
        ..finish();

      expect(player.stopPlayCalls, 1);
    });
  });
}
