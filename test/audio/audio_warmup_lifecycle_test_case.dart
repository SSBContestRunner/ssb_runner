import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/logging/app_logger.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    resetAudioCachesForTest();
    rootBundle.clear();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
    resetAudioCachesForTest();
    expect(AudioLoader.debugActiveWarmUpCount, 0);
  });

  ByteData manifestBytes(List<String> keys) => ByteData.sublistView(
    const StandardMessageCodec().encodeMessage(<String, Object?>{
      for (final key in keys) key: const <Object?>[],
    })!,
  );

  void mockAssets(
    Future<ByteData?> Function(String key, ByteData? message) handler,
  ) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
          final key = utf8.decode(
            message!.buffer.asUint8List(
              message.offsetInBytes,
              message.lengthInBytes,
            ),
          );
          return await handler(key, message);
        });
  }

  test(
    'warmingUp stays true until clips are cached and active count resets',
    () async {
      final loader = AudioLoader();
      addTearDown(loader.dispose);
      var cachedWhenCleared = false;
      var activeCountWhenCleared = -1;
      loader.warmingUp.addListener(() {
        if (!loader.warmingUp.value) {
          cachedWhenCleared = isPcmCached('Global/Common/CQ.mp3');
          activeCountWhenCleared = AudioLoader.debugActiveWarmUpCount;
        }
      });

      final warmUp = loader.warmUp(
        const AudioWarmUpRequest(
          accentDirs: <String>['Global'],
          phonicType: PhonicType.standard,
        ),
      );
      expect(loader.warmingUp.value, isTrue);
      expect(AudioLoader.debugActiveWarmUpCount, 1);

      await warmUp;

      expect(loader.warmingUp.value, isFalse);
      expect(cachedWhenCleared, isTrue);
      expect(activeCountWhenCleared, 0);
      expect(AudioLoader.debugActiveWarmUpCount, 0);
    },
  );

  test(
    'cancelWarmUp aborts before manifest resolves without loading clips',
    () async {
      final manifestGate = Completer<ByteData?>();
      final requestedClips = <String>[];
      mockAssets((key, _) async {
        if (key.contains('AssetManifest')) {
          return await manifestGate.future;
        }
        requestedClips.add(key);
        return null;
      });
      final loader = AudioLoader(primeAssetIndex: false);
      addTearDown(loader.dispose);

      final warmUp = loader.warmUp(
        const AudioWarmUpRequest(
          accentDirs: <String>['Global'],
          phonicType: PhonicType.standard,
        ),
      );
      expect(loader.warmingUp.value, isTrue);
      expect(AudioLoader.debugActiveWarmUpCount, 1);

      loader.cancelWarmUp();
      expect(loader.warmingUp.value, isFalse);

      manifestGate.complete(
        manifestBytes(const ['assets/voice/Global/Common/CQ.mp3']),
      );
      await loader.waitForWarmUp();
      await warmUp;

      expect(loader.warmingUp.value, isFalse);
      expect(AudioLoader.debugActiveWarmUpCount, 0);
      expect(requestedClips, isEmpty);
      expect(isPcmCached('Global/Common/CQ.mp3'), isFalse);
    },
  );

  test(
    'cancelWarmUp aborts mid-clip-loop before requesting remaining clips',
    () async {
      final firstClipGate = Completer<ByteData?>();
      final startedFirstClip = Completer<void>();
      final requestedClips = <String>[];
      final garbage = Uint8List.fromList(List<int>.generate(64, (i) => i));
      mockAssets((key, _) async {
        if (key.contains('AssetManifest')) {
          return manifestBytes(const <String>[
            'assets/voice/Global/Common/CQ.mp3',
            'assets/voice/Global/Common/NR.mp3',
            'assets/voice/Global/Common/AGN.mp3',
          ]);
        }
        requestedClips.add(key);
        if (!startedFirstClip.isCompleted) {
          startedFirstClip.complete();
          return await firstClipGate.future;
        }
        return ByteData.sublistView(garbage);
      });
      final loader = AudioLoader(primeAssetIndex: false);
      addTearDown(loader.dispose);

      final warmUp = loader.warmUp(
        AudioWarmUpRequest(
          accentDirs: const <String>['Global'],
          phonicType: PhonicType.standard,
          concurrency: 1,
          progress: AudioWarmUpProgress(isPlaying: () => true),
        ),
      );
      await startedFirstClip.future;

      loader.cancelWarmUp();
      firstClipGate.complete(ByteData.sublistView(garbage));
      await loader.waitForWarmUp();
      await warmUp;

      expect(loader.warmingUp.value, isFalse);
      expect(AudioLoader.debugActiveWarmUpCount, 0);
      expect(requestedClips, hasLength(1));
      expect(isPcmCached('Global/Common/NR.mp3'), isFalse);
    },
  );

  test(
    'overlapping warmUp supersedes the previous generation cleanly',
    () async {
      final loader = AudioLoader(primeAssetIndex: false);
      addTearDown(loader.dispose);

      final transitions = <bool>[];
      loader.warmingUp.addListener(() {
        transitions.add(loader.warmingUp.value);
      });

      final first = loader.warmUp(
        const AudioWarmUpRequest(
          accentDirs: <String>['Global'],
          phonicType: PhonicType.standard,
        ),
      );
      final second = loader.warmUp(
        const AudioWarmUpRequest(
          accentDirs: <String>['Global'],
          phonicType: PhonicType.standard,
        ),
      );
      await loader.waitForWarmUp();
      await Future.wait(<Future<void>>[first, second]);

      expect(loader.warmingUp.value, isFalse);
      expect(AudioLoader.debugActiveWarmUpCount, 0);
      expect(transitions.last, isFalse);
      expect(isPcmCached('Global/Common/CQ.mp3'), isTrue);
    },
  );

  test('dispose cancels active warm-up, suppresses late index priming, and ignores new warm-ups', () async {
    final manifestGate = Completer<ByteData?>();
    final requestedClips = <String>[];
    mockAssets((key, _) async {
      if (key.contains('AssetManifest')) {
        return await manifestGate.future;
      }
      requestedClips.add(key);
      return null;
    });
    final loader = AudioLoader();

    final active = loader.warmUp(
      const AudioWarmUpRequest(
        accentDirs: <String>['Global'],
        phonicType: PhonicType.standard,
      ),
    );
    loader.dispose();
    manifestGate.complete(
      manifestBytes(const <String>['assets/voice/US/Alphabet/A.mp3']),
    );
    await loader.waitForWarmUp();
    await active;

    // Calling warmUp after dispose is a synchronous no-op.
    await loader.warmUp(
      const AudioWarmUpRequest(
        accentDirs: <String>['Global'],
        phonicType: PhonicType.standard,
      ),
    );
    expect(loader.warmingUp.value, isFalse);
    expect(AudioLoader.debugActiveWarmUpCount, 0);
    expect(requestedClips, isEmpty);
  });

  test(
    'warmUp returns cleanly when manifest reports no clips to preload',
    () async {
      mockAssets((key, _) async {
        if (key.contains('AssetManifest')) {
          return manifestBytes(const <String>[]);
        }
        return null;
      });
      final loader = AudioLoader(primeAssetIndex: false);
      addTearDown(loader.dispose);

      await loader.warmUp(
        const AudioWarmUpRequest(
          accentDirs: <String>['XX'],
          phonicType: PhonicType.standard,
        ),
      );

      expect(loader.warmingUp.value, isFalse);
      expect(AudioLoader.debugActiveWarmUpCount, 0);
      expect(audioLoadStats().loads, 0);
    },
  );

  test('resetAudioCachesForTest discards stale in-flight loads without polluting new epoch', () async {
    final manifestGate = Completer<ByteData?>();
    final clipGate = Completer<ByteData?>();
    final realClip = await rootBundle.load('assets/voice/Global/Common/CQ.mp3');
    rootBundle.clear();
    mockAssets((key, _) async {
      if (key.contains('AssetManifest')) {
        return await manifestGate.future;
      }
      if (key.contains('CQ.mp3')) {
        return await clipGate.future;
      }
      return realClip;
    });

    final staleAssets = loadAssetsPcmData('Global/Common/CQ.mp3');
    final staleExact = loadExactAssetsPcmData('Global/Common/NR.mp3');

    resetAudioCachesForTest();
    manifestGate.complete(
      manifestBytes(const <String>[
        'assets/voice/Global/Common/CQ.mp3',
        'assets/voice/Global/Common/NR.mp3',
      ]),
    );
    clipGate.complete(realClip);

    expect(await staleAssets, isEmpty);
    expect(await staleExact, isEmpty);
    expect(isPcmCached('Global/Common/CQ.mp3'), isFalse);
    expect(audioLoadStats().requests, 0);
    expect(audioLoadStats().loads, 0);
  });

  test('resetAudioCachesForTest discards stale fetch, error, and decode completions', () async {
    final fetchGate = Completer<ByteData?>();
    final errorGate = Completer<ByteData?>();
    final realClip = await rootBundle.load('assets/voice/Global/Common/CQ.mp3');
    final startedFetch = Completer<void>();
    final startedError = Completer<void>();
    rootBundle.clear();
    mockAssets((key, _) async {
      if (key.contains('AssetManifest')) {
        return manifestBytes(const <String>[
          'assets/voice/Global/Common/CQ.mp3',
          'assets/voice/Global/Common/NR.mp3',
          'assets/voice/Global/Common/AGN.mp3',
        ]);
      }
      if (key.contains('CQ.mp3')) {
        if (!startedFetch.isCompleted) {
          startedFetch.complete();
          return await fetchGate.future;
        }
        return realClip;
      }
      if (key.contains('NR.mp3')) {
        if (!startedError.isCompleted) {
          startedError.complete();
          return await errorGate.future;
        }
        return null;
      }
      return realClip;
    });

    final staleFetch = loadAssetsPcmData('Global/Common/CQ.mp3');
    final staleError = loadAssetsPcmData('Global/Common/NR.mp3');
    await Future.wait(<Future<void>>[startedFetch.future, startedError.future]);

    resetAudioCachesForTest();
    final freshDecode = loadAssetsPcmData('Global/Common/AGN.mp3');

    fetchGate.complete(realClip);
    errorGate.complete(null);

    expect(await staleFetch, isEmpty);
    expect(await staleError, isEmpty);
    expect(await freshDecode, isNotEmpty);
    expect(isPcmCached('Global/Common/CQ.mp3'), isFalse);
    expect(isPcmCached('Global/Common/AGN.mp3'), isTrue);
    expect(audioLoadStats().loads, 1);
  });

  test('resetAudioCachesForTest discards a stale completion that finished decoding', () async {
    final realClip = await rootBundle.load('assets/voice/Global/Common/CQ.mp3');
    final clipReturned = Completer<void>();
    rootBundle.clear();
    mockAssets((key, _) async {
      if (key.contains('AssetManifest')) {
        return manifestBytes(const <String>[
          'assets/voice/Global/Common/CQ.mp3',
        ]);
      }
      if (!clipReturned.isCompleted) {
        clipReturned.complete();
      }
      return realClip;
    });

    final staleDecode = loadAssetsPcmData('Global/Common/CQ.mp3');
    // Wait until the asset handler returned so reset lands while mp3ToPcm runs.
    await clipReturned.future;
    await Future<void>.delayed(Duration.zero);
    resetAudioCachesForTest();

    await staleDecode;
    expect(isPcmCached('Global/Common/CQ.mp3'), isFalse);
    expect(audioLoadStats().loads, 0);
    expect(audioLoadStats().requests, 0);
  });

  test(
    'warmingUp is true until after the warm-up finished log is emitted',
    () async {
      resetAudioCachesForTest();
      final loggerRecorder = AppLogger.memoryBacked();
      installLogger(loggerRecorder);
      addTearDown(() {
        installLogger(AppLogger.consoleOnly());
        resetAudioCachesForTest();
      });

      final loader = AudioLoader();
      addTearDown(loader.dispose);
      var finishedWhenCleared = false;
      loader.warmingUp.addListener(() {
        if (!loader.warmingUp.value) {
          finishedWhenCleared = loggerRecorder.diagnosticLines.any(
            (line) => line.contains('audio warm-up finished'),
          );
        }
      });

      final warmUp = loader.warmUp(
        const AudioWarmUpRequest(
          accentDirs: <String>['Global'],
          phonicType: PhonicType.standard,
        ),
      );
      expect(loader.warmingUp.value, isTrue);
      await warmUp;

      expect(loader.warmingUp.value, isFalse);
      expect(finishedWhenCleared, isTrue);
    },
  );
}
