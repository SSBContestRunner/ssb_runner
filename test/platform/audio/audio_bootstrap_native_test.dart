import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/audio/audio_bootstrap_native.dart';

void main() {
  late AppLogger logger;

  setUp(() {
    logger = AppLogger.memoryBacked();
    installLogger(logger);
    resetAudioBootstrapForTesting();
  });

  tearDown(() {
    resetAudioBootstrapForTesting();
    installLogger(AppLogger.consoleOnly());
  });

  test('initializesAudioAtStartup is true natively', () {
    expect(initializesAudioAtStartup, isTrue);
  });

  test(
    'ensureAudioInitialized returns true immediately when already initialized',
    () async {
      var initCalls = 0;
      debugAudioBootstrapHooks = AudioBootstrapHooks(
        isInitialized: () => true,
        init: () async {
          initCalls++;
        },
        environment: const <String, String>{},
      );

      expect(await ensureAudioInitialized(), isTrue);
      expect(initCalls, 0);
    },
  );

  test(
    'ensureAudioInitialized skips when SSB_RUNNER_DISABLE_AUDIO=1',
    () async {
      var initCalls = 0;
      debugAudioBootstrapHooks = AudioBootstrapHooks(
        isInitialized: () => false,
        init: () async {
          initCalls++;
        },
        environment: const <String, String>{'SSB_RUNNER_DISABLE_AUDIO': '1'},
      );

      expect(await ensureAudioInitialized(), isFalse);
      expect(initCalls, 0);
      expect(
        logger.diagnosticLines.any(
          (line) => line.contains('SoLoud init skipped by environment'),
        ),
        isTrue,
      );
    },
  );

  test(
    'ensureAudioInitialized initializes once and shares in-flight future',
    () async {
      var initCalls = 0;
      final gate = Completer<void>();
      debugAudioBootstrapHooks = AudioBootstrapHooks(
        isInitialized: () => false,
        init: () {
          initCalls++;
          return gate.future;
        },
        environment: const <String, String>{},
      );

      final first = ensureAudioInitialized();
      final second = ensureAudioInitialized();
      gate.complete();

      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(initCalls, 1);
      expect(
        logger.diagnosticLines.any(
          (line) => line.contains('SoLoud initialized'),
        ),
        isTrue,
      );
    },
  );

  test(
    'ensureAudioInitialized catches init failure and returns false',
    () async {
      debugAudioBootstrapHooks = AudioBootstrapHooks(
        isInitialized: () => false,
        init: () => Future<void>.error(StateError('no audio device')),
        environment: const <String, String>{},
      );

      expect(await ensureAudioInitialized(), isFalse);
      expect(
        logger.diagnosticLines.any(
          (line) => line.contains('SoLoud init failed, audio disabled'),
        ),
        isTrue,
      );
    },
  );

  test('deinitializeAudioForExit delegates to deinit hook', () async {
    var deinitCalls = 0;
    debugAudioBootstrapHooks = AudioBootstrapHooks(
      deinitAsync: () async {
        deinitCalls++;
      },
    );

    await deinitializeAudioForExit();
    expect(deinitCalls, 1);
  });
}
