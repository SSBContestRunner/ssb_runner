import 'dart:async';

import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer_base.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/qso_result_mapping.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';

import '../helpers/riverpod_test_harness.dart';
import '../ui/qso_voice_replay_fakes.dart';

QsoResult _row({required int id, required String call}) {
  return qsoResultsFromRecords([
    replayableRecord(id: id, callsignCorrect: call),
  ]).single;
}

Future<void> _waitUntil(bool Function() condition, {String? reason}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for ${reason ?? 'condition'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    stubReplayAudioReady(ready: true);
  });

  tearDown(resetReplayAudioStub);

  test('natural end returns straight to the replay icon', () async {
    final player = FakeReplayAudioPlayer();
    final (_, container) = await _open(
      loader: FakeReplayAudioLoader(),
      player: player,
    );
    _notifier(container).play(_row(id: 1, call: 'K1ABC'));
    expect(_state(container).playingId, 1);

    await _waitUntil(
      () => player.played.isNotEmpty,
      reason: 'playback to start',
    );
    player.endPlayback();

    await _waitUntil(
      () => _state(container).playingId == null,
      reason: 'natural end',
    );
    expect(_state(container).notice, isNull);
    expect(player.finishCalls, greaterThanOrEqualTo(1));
  });

  test('taking over another row ends on the replay icon', () async {
    final player = FakeReplayAudioPlayer();
    final (_, container) = await _open(
      loader: FakeReplayAudioLoader(),
      player: player,
    );
    _notifier(container).play(_row(id: 1, call: 'K1ABC'));
    await _waitUntil(
      () => player.played.isNotEmpty,
      reason: 'first playback to start',
    );

    _notifier(container).play(_row(id: 2, call: 'K2DEF'));
    expect(_state(container).playingId, 2);
    expect(
      _state(container).notice?.kind,
      QsoVoiceReplayNoticeKind.interrupted,
    );
    expect(_state(container).notice?.fromCall, 'K1ABC');
    expect(_state(container).notice?.toCall, 'K2DEF');
    expect(player.interruptCalls, 1);

    await _waitUntil(
      () => player.played.length >= 2,
      reason: 'second playback to start',
    );
    player.endPlayback();
    await _waitUntil(
      () => _state(container).playingId == null,
      reason: 'new playback to end',
    );
  });

  test('stopping the playing row returns to the replay icon', () async {
    final player = FakeReplayAudioPlayer();
    final (_, container) = await _open(
      loader: FakeReplayAudioLoader(),
      player: player,
    );
    _notifier(container).play(_row(id: 1, call: 'K1ABC'));
    await _waitUntil(
      () => player.played.isNotEmpty,
      reason: 'playback to start',
    );

    _notifier(container).stop();
    expect(_state(container).playingId, isNull);
    expect(_state(container).notice?.kind, QsoVoiceReplayNoticeKind.stopped);
    expect(_state(container).notice?.fromCall, 'K1ABC');
    expect(player.finishCalls, greaterThanOrEqualTo(1));

    // Nothing re-enters a transient state afterwards.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(_state(container).playingId, isNull);
  });

  test('a replay waiting on the bed gate is not treated as finished', () async {
    final engine = _RecordingEngine();
    final renderer = _SlowBedRenderer();
    final player = AudioPlayer(
      engine: engine,
      bed: AudioBedSetup(renderer: renderer, gateFirstSegmentOnBed: true),
    );
    addTearDown(player.stopPlay);

    final loader = FakeReplayAudioLoader()..callPcm = const <int>[1, 2, 3, 4];
    final (_, container) = await _open(loader: loader, player: player);

    container
        .read(qsoVoiceReplayProvider.notifier)
        .play(_row(id: 1, call: 'K1ABC'));
    await Future<void>.delayed(const Duration(milliseconds: 60));

    // The gate holds the segment instead of dropping it: the row stays in the
    // playing state and nothing has started yet.
    expect(_state(container).playingId, 1);
    expect(engine.createdPcm, isEmpty);

    renderer.complete();
    await pumpEventQueue();

    expect(engine.createdPcm, hasLength(1));

    engine.finishLast();
    await _waitUntil(
      () => _state(container).playingId == null,
      reason: 'gated replay to finish',
    );
  });
}

QsoVoiceReplayState _state(ProviderContainer container) =>
    container.read(qsoVoiceReplayProvider);

QsoVoiceReplayNotifier _notifier(ProviderContainer container) =>
    container.read(qsoVoiceReplayProvider.notifier);

/// Builds the replay graph on top of [loader] and [player] and returns the
/// container that owns it.
Future<(ReplayTestManager, ProviderContainer)> _open({
  required AudioLoader loader,
  required AudioPlayer player,
}) async {
  final settings = await createTestSettings();
  final manager = ReplayTestManager(
    contestDataManager: buildTestDataManager(
      settings,
      audioLoader: loader,
      audioPlayer: player,
    ),
  )..contestType = FakeContestType();
  addTearDown(manager.dispose);

  // Reading the phase first: a notifier can only take a new state once it was
  // built.
  final container = createTestContainer(
    overrides: [
      contestManagerProvider.overrideWithValue(manager),
      sessionPhaseProvider.overrideWith(
        () => FakeSessionPhaseNotifier(ContestSessionPhase.idle),
      ),
    ],
  )..read(sessionPhaseProvider);
  return (manager, container);
}

class _SlowBedRenderer implements NoiseBedRenderer {
  final List<Completer<NoiseBedRenderResult>> _pending =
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
    _pending.add(completer);
    return completer.future;
  }

  void complete() {
    for (final completer in _pending) {
      if (!completer.isCompleted) {
        completer.complete(
          NoiseBedRenderResult(
            pcm: Uint8List(4800),
            rms: noiseBedReferenceRms,
            offMainThread: false,
          ),
        );
      }
    }
    _pending.clear();
  }
}

class _RecordingEngine implements AudioEngine {
  final List<Uint8List> createdPcm = <Uint8List>[];
  final List<_RecordingSegment> segments = <_RecordingSegment>[];

  void finishLast() {
    if (segments.isEmpty) {
      return;
    }
    segments.last.finish();
  }

  @override
  bool get isInitialized => true;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    createdPcm.add(pcm);
    final segment = _RecordingSegment();
    segments.add(segment);
    return segment;
  }

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async => true;

  @override
  Future<void> discardPreloadedNoiseBed() async {}

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async =>
      true;

  @override
  Future<bool> upgradeNoiseBed(
    Uint8List pcm, {
    required double volume,
    Duration crossfade = const Duration(milliseconds: 150),
  }) async => true;

  @override
  void setNoiseBedVolume(double volume) {}

  @override
  void setNoiseBedPaused({required bool paused}) {}

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {}

  @override
  Future<void> stopNoiseBed() async {}
}

class _RecordingSegment implements AudioSegment {
  final StreamController<void> _finished = StreamController<void>.broadcast();

  void finish() {
    if (!_finished.isClosed) {
      _finished.add(null);
    }
  }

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
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {
    if (!_finished.isClosed) {
      await _finished.close();
    }
  }
}
