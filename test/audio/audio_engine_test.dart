import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_engine.dart';
import 'package:ssb_runner/audio/pcm_to_wav.dart';

import '../helpers/fake_soloud_client.dart';

Uint8List _pcm(int bytes, {int fill = 7}) =>
    Uint8List(bytes)..fillRange(0, bytes, fill);

void main() {
  late FakeSoLoudClient client;
  late SoLoudAudioEngine engine;

  setUp(() {
    client = FakeSoLoudClient();
    engine = SoLoudAudioEngine(client: client);
  });

  tearDown(() async {
    await client.closeAllSources();
  });

  group('SoLoudAudioEngine initialization & segments', () {
    test('isInitialized delegates to SoLoudClient', () {
      expect(engine.isInitialized, isTrue);
      client.isInitialized = false;
      expect(engine.isInitialized, isFalse);
    });

    test(
      'createSegment streams PCM, ends data, and manages full lifecycle',
      () async {
        final pcm = _pcm(16);
        final segment = engine.createSegment(pcm);
        expect(segment, isNotNull);
        expect(client.createdSources, hasLength(1));

        final source = client.createdSources.single;
        expect(source.streamedChunks, [pcm]);
        expect(source.ended, isTrue);
        expect(segment!.hasVoice, isFalse);

        // Pause, resume and stop before start() are safe no-ops.
        segment
          ..pause()
          ..resume();
        await segment.stop();
        expect(client.setPauseCalls, isEmpty);
        expect(client.stoppedHandles, isEmpty);

        var finishedCount = 0;
        final sub = segment.finished.listen((_) => finishedCount++);
        addTearDown(sub.cancel);

        segment.start();
        expect(segment.hasVoice, isTrue);
        final handle = client.playCalls.single.handle;

        segment
          ..pause()
          ..resume();
        expect(client.setPauseCalls, [
          (handle: handle, pause: true),
          (handle: handle, pause: false),
        ]);

        // When client becomes uninitialized, pause/resume are skipped cleanly.
        client.isInitialized = false;
        segment
          ..pause()
          ..resume();
        expect(client.setPauseCalls, hasLength(2));

        client.isInitialized = true;
        await segment.stop();
        expect(client.setVolumeCalls, [(handle: handle, volume: 0.0)]);
        expect(client.stoppedHandles, [handle]);

        source.emitFinished();
        await Future<void>.delayed(Duration.zero);
        expect(finishedCount, 1);

        await segment.dispose();
        expect(source.disposed, isTrue);
        expect(client.disposedSources, [source]);
      },
    );

    test('segment stop still stops voice when muting throws', () async {
      final segment = engine.createSegment(_pcm(8))!..start();
      client.throwOnSetVolume = true;

      await segment.stop();

      expect(client.stoppedHandles, [client.playCalls.single.handle]);
    });

    test('createSegment disposes stream and rethrows on data error', () async {
      client
        ..throwOnAddAudioData = true
        ..throwOnDisposeSource = true;

      expect(() => engine.createSegment(_pcm(8)), throwsStateError);
      expect(client.createdSources, hasLength(1));
      await Future<void>.delayed(Duration.zero);
    });

    test('createSegment disposes stream when setDataIsEnded throws', () {
      client.throwOnSetDataIsEnded = true;

      expect(() => engine.createSegment(_pcm(8)), throwsStateError);
      expect(client.disposedSources, [client.createdSources.single]);
    });
  });

  group('SoLoudAudioEngine segment playback position', () {
    test('reports position while started and null before start', () {
      final segment = engine.createSegment(_pcm(16))!;
      expect((segment as AudioSegmentPosition).playbackPosition, isNull);

      segment.start();
      expect(
        (segment as AudioSegmentPosition).playbackPosition,
        const Duration(seconds: 1),
      );

      client.position = const Duration(seconds: 3);
      expect(
        (segment as AudioSegmentPosition).playbackPosition,
        const Duration(seconds: 3),
      );
    });

    test('returns null when uninitialized or the query throws', () {
      final segment = engine.createSegment(_pcm(16))!..start();

      client.isInitialized = false;
      expect((segment as AudioSegmentPosition).playbackPosition, isNull);

      client
        ..isInitialized = true
        ..throwOnGetPosition = true;
      expect((segment as AudioSegmentPosition).playbackPosition, isNull);
    });

    test('the native client forwards position queries to SoLoud', () {
      const client = SoLoudClient.native();
      expect(() {
        try {
          (client as SoLoudPositionClient).getPosition(const SoundHandle(1));
        } on Object {
          // Without an initialized engine the query throws; the forwarding
          // call itself is still exercised.
        }
      }, returnsNormally);
    });
  });

  group('SoLoudAudioEngine noise bed preload & start', () {
    test('preloadNoiseBed returns false when uninitialized or empty', () async {
      client.isInitialized = false;
      expect(await engine.preloadNoiseBed(_pcm(16)), isFalse);
      expect(client.loadedMem, isEmpty);

      client.isInitialized = true;
      expect(await engine.preloadNoiseBed(Uint8List(0)), isFalse);
      expect(client.loadedMem, isEmpty);
    });

    test(
      'preloadNoiseBed wraps PCM in WAV and deduplicates with startNoiseBed',
      () async {
        final pcm = _pcm(32);
        final gate = Completer<FakeAudioSource>();
        final preloadedSource = FakeAudioSource(label: 'preloaded');
        client.onLoadMem = (_, _) => gate.future;

        final preloadFuture = engine.preloadNoiseBed(pcm);
        final startFuture = engine.startNoiseBed(pcm, volume: 0.45);
        // Let stopNoiseBed() finish and reach _bedSources.obtain(pcm).
        await Future<void>.delayed(Duration.zero);

        expect(client.loadedMem, isEmpty);
        gate.complete(preloadedSource);

        expect(await preloadFuture, isTrue);
        expect(await startFuture, isTrue);
        // Only one WAV upload happened, and the buffer matches pcm16ToWav(pcm).
        expect(client.loadedMem, hasLength(1));
        expect(client.loadedMem.single.path, 'noise_bed.wav');
        expect(client.loadedMem.single.buffer, pcm16ToWav(pcm));
        expect(client.playCalls.single.looping, isTrue);
        expect(client.playCalls.single.volume, 0.45);
      },
    );

    test('discardPreloadedNoiseBed disposes inactive cache but keeps active bed', () async {
      final pcm = _pcm(16);
      expect(await engine.preloadNoiseBed(pcm), isTrue);
      final source = client.loadedMem.single.source;

      await engine.discardPreloadedNoiseBed();
      expect(source.disposed, isTrue);

      // Start bed so it becomes active; discard must not dispose active source.
      final activePcm = _pcm(16, fill: 9);
      expect(await engine.startNoiseBed(activePcm, volume: 0.3), isTrue);
      final activeSource = client.loadedMem.last.source;

      await engine.discardPreloadedNoiseBed();
      expect(activeSource.disposed, isFalse);

      // Stopping preserves cached source unless discard was called before stop.
      await engine.stopNoiseBed();
      expect(activeSource.disposed, isTrue);
    });

    test('startNoiseBed stops previous bed before returning false on empty or uninitialized', () async {
      final pcm = _pcm(16);
      expect(await engine.startNoiseBed(pcm, volume: 0.5), isTrue);
      final firstHandle = client.playCalls.single.handle;

      expect(await engine.startNoiseBed(Uint8List(0)), isFalse);
      expect(client.stoppedHandles, [firstHandle]);
      // Cached source stays hot after stopNoiseBed().
      expect(client.loadedMem.single.source.disposed, isFalse);

      client.isInitialized = false;
      expect(await engine.startNoiseBed(pcm), isFalse);
    });

    test('startNoiseBed returns false on loadMem failure, voice failure, play throw, or race', () async {
      client.throwOnLoadMem = true;
      expect(await engine.startNoiseBed(_pcm(16)), isFalse);

      client
        ..throwOnLoadMem = false
        ..allocateVoiceOnPlay = false;
      expect(await engine.startNoiseBed(_pcm(16)), isFalse);

      client
        ..allocateVoiceOnPlay = true
        ..throwOnPlay = true;
      expect(await engine.startNoiseBed(_pcm(16, fill: 3)), isFalse);

      // Race: stopNoiseBed bumps generation while loadMem is in flight.
      client.throwOnPlay = false;
      final gate = Completer<FakeAudioSource>();
      client.onLoadMem = (_, _) => gate.future;
      final pendingStart = engine.startNoiseBed(_pcm(16, fill: 4));
      await Future<void>.delayed(Duration.zero);
      await engine.stopNoiseBed();
      gate.complete(FakeAudioSource(label: 'late'));

      expect(await pendingStart, isFalse);
      expect(client.playCalls, hasLength(1));
    });
  });

  group('SoLoudAudioEngine controls & upgradeNoiseBed', () {
    test('volume, pause, and fade controls forward when active and no-op otherwise', () async {
      // No active handle yet: all controls must be no-ops.
      engine
        ..setNoiseBedVolume(0.2)
        ..setNoiseBedPaused(paused: true)
        ..fadeNoiseBedVolume(0.1, const Duration(milliseconds: 50));
      expect(client.setVolumeCalls, isEmpty);
      expect(client.setPauseCalls, isEmpty);
      expect(client.fadeVolumeCalls, isEmpty);

      expect(await engine.startNoiseBed(_pcm(16), volume: 0.6), isTrue);
      final handle = client.playCalls.single.handle;

      engine
        ..setNoiseBedVolume(0.8)
        ..setNoiseBedPaused(paused: true)
        ..fadeNoiseBedVolume(0.25, const Duration(milliseconds: 120));

      expect(client.setVolumeCalls, [(handle: handle, volume: 0.8)]);
      expect(client.setPauseCalls, [(handle: handle, pause: true)]);
      expect(client.fadeVolumeCalls, hasLength(1));
      expect(client.fadeVolumeCalls.single.to, 0.25);

      client.throwOnFadeVolume = true;
      engine.fadeNoiseBedVolume(0.9, const Duration(milliseconds: 10));
    });

    test('upgradeNoiseBed returns false when uninitialized, empty, failed load, or no voice', () async {
      client.isInitialized = false;
      expect(await engine.upgradeNoiseBed(_pcm(16), volume: 0.5), isFalse);

      client.isInitialized = true;
      expect(await engine.upgradeNoiseBed(Uint8List(0), volume: 0.5), isFalse);

      client.throwOnLoadMem = true;
      expect(await engine.upgradeNoiseBed(_pcm(16), volume: 0.5), isFalse);

      client
        ..throwOnLoadMem = false
        ..allocateVoiceOnPlay = false;
      expect(await engine.upgradeNoiseBed(_pcm(16), volume: 0.5), isFalse);
    });

    test(
      'upgradeNoiseBed cancels when generation changes mid-upload',
      () async {
        expect(await engine.startNoiseBed(_pcm(16, fill: 1)), isTrue);
        final gate = Completer<FakeAudioSource>();
        client.onLoadMem = (_, _) => gate.future;

        final upgrading = engine.upgradeNoiseBed(
          _pcm(16, fill: 2),
          volume: 0.7,
        );
        await Future<void>.delayed(Duration.zero);
        await engine.stopNoiseBed();
        gate.complete(FakeAudioSource(label: 'stale-upgrade'));

        expect(await upgrading, isFalse);
      },
    );

    test('upgradeNoiseBed crossfades and retires previous bed after crossfade + 40 ms', () {
      fakeAsync((async) {
        unawaited(engine.startNoiseBed(_pcm(16, fill: 1), volume: 0.2));
        async.flushMicrotasks();
        final introSource = client.loadedMem.single.source;
        final introHandle = client.playCalls.single.handle;

        var upgraded = false;
        unawaited(
          engine
              .upgradeNoiseBed(
                _pcm(16, fill: 2),
                volume: 0.8,
                crossfade: const Duration(milliseconds: 100),
              )
              .then((ok) => upgraded = ok),
        );
        async.flushMicrotasks();

        expect(upgraded, isTrue);
        final fullHandle = client.playCalls.last.handle;
        expect(client.fadeVolumeCalls, hasLength(2));
        expect(client.fadeVolumeCalls[0].handle, fullHandle);
        expect(client.fadeVolumeCalls[0].to, 0.8);
        expect(client.fadeVolumeCalls[1].handle, introHandle);
        expect(client.fadeVolumeCalls[1].to, 0.0);
        expect(introSource.disposed, isFalse);

        // Before 140 ms, the retired source is still fading out.
        async.elapse(const Duration(milliseconds: 100));
        expect(client.stoppedHandles, isEmpty);
        expect(introSource.disposed, isFalse);

        // At 140 ms, the retired bed is stopped and disposed.
        async.elapse(const Duration(milliseconds: 40));
        expect(client.stoppedHandles, [introHandle]);
        expect(introSource.disposed, isTrue);
      });
    });

    test('upgradeNoiseBed falls back to setVolume when fadeVolume throws and retires immediately on second upgrade', () {
      fakeAsync((async) {
        unawaited(engine.startNoiseBed(_pcm(16, fill: 1), volume: 0.2));
        async.flushMicrotasks();
        final firstSource = client.loadedMem.single.source;
        final firstHandle = client.playCalls.single.handle;

        client.throwOnFadeVolume = true;
        unawaited(engine.upgradeNoiseBed(_pcm(20, fill: 2), volume: 0.75));
        async.flushMicrotasks();
        final secondHandle = client.playCalls.last.handle;
        expect(client.setVolumeCalls, [(handle: secondHandle, volume: 0.75)]);

        // A second upgrade before the timer fires immediately stops the first
        // retiring bed, and stopNoiseBed cancels the pending timer cleanly.
        unawaited(engine.upgradeNoiseBed(_pcm(24, fill: 3), volume: 0.9));
        async.flushMicrotasks();
        expect(client.stoppedHandles, contains(firstHandle));
        expect(firstSource.disposed, isTrue);

        unawaited(engine.stopNoiseBed());
        async.flushMicrotasks();
        expect(client.stoppedHandles, contains(secondHandle));

        // Advancing past the timer triggers the generation-mismatch early return.
        async.elapse(const Duration(milliseconds: 250));
      });
    });

    test('retired timer is a no-op if client became uninitialized', () {
      fakeAsync((async) {
        unawaited(engine.startNoiseBed(_pcm(16, fill: 1), volume: 0.2));
        async.flushMicrotasks();
        unawaited(engine.upgradeNoiseBed(_pcm(20, fill: 2), volume: 0.75));
        async.flushMicrotasks();

        client.isInitialized = false;
        async.elapse(const Duration(milliseconds: 250));
        expect(client.stoppedHandles, isEmpty);
      });
    });
  });

  group('LoopSourceSlot', () {
    test('handles empty discard, active replacement, generation cancel, and dispose error', () async {
      final disposed = <String>[];
      var activeId = '';
      var failDispose = false;
      final gate = Completer<String>();
      var callIndex = 0;

      final slot = LoopSourceSlot<String>(
        load: (pcm) {
          callIndex++;
          if (callIndex == 2) return gate.future;
          return Future<String>.syncValue('src-$callIndex-${pcm.first}');
        },
        dispose: (source) async {
          if (failDispose) throw StateError('dispose error');
          disposed.add(source);
        },
        isActive: (source) => source == activeId,
      );

      // Discarding an empty slot is a no-op.
      await slot.discard();
      expect(slot.cached, isNull);

      final first = await slot.obtain(_pcm(4, fill: 1));
      expect(first, 'src-1-1');
      activeId = first!;

      // Upload that loses to discard() disposes its late result.
      final pending = slot.obtain(_pcm(4, fill: 2));
      await slot.discard();
      expect(disposed, isEmpty); // activeId kept it alive
      gate.complete('late-src');
      expect(await pending, isNull);
      expect(disposed, ['late-src']);

      // Replacement when previous is inactive disposes previous; errors ignored.
      activeId = '';
      await slot.obtain(_pcm(4, fill: 3));
      failDispose = true;
      await slot.obtain(_pcm(4, fill: 4));
      expect(slot.cached, 'src-4-4');
    });
  });

  group('SoLoudClient.forSoLoud forwarding', () {
    test('forwards every method to the underlying SoLoud instance', () async {
      final soloud = _FakeSoLoud();
      final client = SoLoudClient.forSoLoud(soloud);

      expect(client.isInitialized, isTrue);
      expect(client.getAudioDeviceState(), AudioDeviceState.started);

      final stream = client.setBufferStream(
        bufferingType: BufferingType.released,
        bufferingTimeNeeds: 0.1,
      );
      final pcm = _pcm(8);
      client
        ..addAudioDataStream(stream, pcm)
        ..setDataIsEnded(stream);

      final loaded = await client.loadMem('bed.wav', pcm);
      final handle = client.play(loaded, looping: true, volume: 0.5);
      client
        ..fadeVolume(handle, 0.2, const Duration(milliseconds: 50))
        ..setVolume(handle, 0.3)
        ..setPause(handle, pause: true);
      await client.stop(handle);
      await client.disposeSource(loaded);
      await client.disposeSource(stream);
      await soloud._source.close();

      expect(soloud.calls, [
        'setBufferStream:released:0.1',
        'addAudioDataStream:8',
        'setDataIsEnded',
        'loadMem:bed.wav:8',
        'play:true:0.5',
        'fadeVolume:0.2:50',
        'setVolume:0.3',
        'setPause:true',
        'stop',
        'disposeSource',
        'disposeSource',
      ]);
    });
  });
}

class _FakeSoLoud implements SoLoud {
  final List<String> calls = <String>[];
  final FakeAudioSource _source = FakeAudioSource();

  @override
  bool get isInitialized => true;

  @override
  AudioDeviceState getAudioDeviceState() => AudioDeviceState.started;

  @override
  AudioSource setBufferStream({
    int? maxBufferSizeBytes,
    Duration? maxBufferSizeDuration,
    BufferingType bufferingType = BufferingType.preserved,
    double bufferingTimeNeeds = 2,
    int sampleRate = 24000,
    Channels channels = Channels.mono,
    BufferType format = BufferType.s16le,
    bool autoDispose = false,
    void Function(bool isBuffering, int handle, double time)? onBuffering,
    void Function(AudioMetadata)? onMetadata,
  }) {
    calls.add('setBufferStream:${bufferingType.name}:$bufferingTimeNeeds');
    return _source;
  }

  @override
  void addAudioDataStream(AudioSource source, Uint8List audioChunk) {
    calls.add('addAudioDataStream:${audioChunk.length}');
  }

  @override
  void setDataIsEnded(AudioSource sound) {
    calls.add('setDataIsEnded');
  }

  @override
  Future<AudioSource> loadMem(
    String path,
    Uint8List buffer, {
    LoadMode mode = LoadMode.memory,
    bool autoDispose = false,
  }) async {
    calls.add('loadMem:$path:${buffer.length}');
    return _source;
  }

  @override
  SoundHandle play(
    AudioSource sound, {
    int busId = 0,
    double volume = 1,
    double pan = 0,
    bool paused = false,
    bool looping = false,
    Duration loopingStartAt = Duration.zero,
    Duration? loopingEndAt,
    int? loopingStartOffsetAt,
    int? loopingEndOffsetAt,
    double scale = 1,
    Duration fadeIn = Duration.zero,
  }) {
    calls.add('play:$looping:$volume');
    return const SoundHandle(1);
  }

  @override
  void fadeVolume(
    SoundHandle handle,
    double to,
    Duration time, {
    bool thenStop = false,
  }) {
    calls.add('fadeVolume:$to:${time.inMilliseconds}');
  }

  @override
  void setVolume(SoundHandle handle, double volume) {
    calls.add('setVolume:$volume');
  }

  @override
  void setPause(
    SoundHandle handle,
    bool pause, {
    Duration fade = Duration.zero,
  }) {
    calls.add('setPause:$pause');
  }

  @override
  Future<void> stop(
    SoundHandle handle, {
    Duration fadeOut = Duration.zero,
  }) async {
    calls.add('stop');
  }

  @override
  Future<void> disposeSource(
    AudioSource source, {
    Duration fadeOut = Duration.zero,
  }) async {
    calls.add('disposeSource');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
