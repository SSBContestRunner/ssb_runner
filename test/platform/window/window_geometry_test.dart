import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nativeapi/nativeapi.dart' as na;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:window_manager/window_manager.dart';

import '../../helpers/fake_window.dart';

void main() {
  late AppLogger previous;
  late AppLogger logger;
  late SharedPreferencesWithCache prefs;

  setUp(() async {
    previous = log;
    logger = AppLogger.memoryBacked();
    installLogger(logger);
    resetWindowGeometryForTesting();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
  });

  tearDown(() {
    resetWindowGeometryForTesting();
    installLogger(previous);
  });

  group('resolveAppWindow', () {
    test('returns the window the current-window seam reports', () {
      final window = FakeWindow();
      debugGetCurrentWindow = () => window;

      expect(resolveAppWindow(), same(window));
    });

    test('falls back to the only window enumerated by the getAll seam', () {
      final window = FakeWindow();
      debugGetCurrentWindow = () => null;
      debugGetAllWindows = () => <Window>[window];

      expect(resolveAppWindow(), same(window));
    });

    test('warns and returns null when several candidates are enumerated', () {
      debugGetCurrentWindow = () => null;
      debugGetAllWindows = () => <Window>[FakeWindow(), FakeWindow()];

      expect(resolveAppWindow(), isNull);
      expect(
        logger.diagnosticLines.any(
          (line) => line.contains('window not resolved'),
        ),
        isTrue,
      );
    });

    test('logs a throwing window manager only once', () {
      debugGetCurrentWindow = () =>
          throw StateError('cnativeapi could not be loaded');

      expect(resolveAppWindow(), isNull);
      expect(resolveAppWindow(), isNull);
      expect(
        logger.diagnosticLines
            .where((line) => line.contains('window manager unavailable'))
            .length,
        1,
      );
    });

    test(
      'resetWindowGeometryForTesting restores natives and the log latch',
      () {
        debugGetCurrentWindow = () => throw StateError('first failure');
        expect(resolveAppWindow(), isNull);

        debugGetCurrentWindow = () => null;
        debugGetAllWindows = () => const <Window>[];
        debugPrimaryWorkArea = () => const Size(1920, 1080);
        resetWindowGeometryForTesting();

        expect(debugGetCurrentWindow, isNull);
        expect(debugGetAllWindows, isNull);
        expect(debugPrimaryWorkArea, isNull);

        // No seam is installed any more, so the native path runs and finds no
        // window under the test binding.
        expect(resolveAppWindow(), isNull);

        // The latch was reset too: the next failure is reported again.
        debugGetCurrentWindow = () => throw StateError('second failure');
        expect(resolveAppWindow(), isNull);
        expect(
          logger.diagnosticLines
              .where((line) => line.contains('window manager unavailable'))
              .length,
          2,
        );
      },
    );
  });

  group('applyWindowGeometry', () {
    test('derives the frame minimum from the measured chrome', () {
      final window = FakeWindow(
        frameSize: const na.Size(width: 1124, height: 811),
        contentSize: const na.Size(width: 1108, height: 772),
      );

      applyWindowGeometry(window);

      expect(window.contentSizeWrites, <Size>[kMinWindowContentSize]);
      expect(window.minimumSizeWrites, <Size>[const Size(1124, 811)]);
      expect(window.calls, <String>['center']);
    });
  });

  group('WindowGeometryController.attach', () {
    test('only starts tracking when nothing was saved', () {
      final settings = _RecordingSettings(prefs);
      final window = FakeWindow();
      final controller = WindowGeometryController();
      addTearDown(controller.dispose);

      expect(
        controller.attach(
          settings,
          resolve: () => window,
          primaryWorkArea: () => null,
        ),
        isTrue,
      );

      expect(window.contentSizeWrites, isEmpty);
      expect(window.calls, isEmpty);
      expect(window.listenerCount, 1);
    });

    test('restores the saved size clamped to the work area', () {
      final settings = _RecordingSettings(prefs, saved: const Size(2400, 1400));
      final window = FakeWindow();
      final controller = WindowGeometryController();
      addTearDown(controller.dispose);

      expect(
        controller.attach(
          settings,
          resolve: () => window,
          primaryWorkArea: () => const Size(1920, 1080),
        ),
        isTrue,
      );

      expect(window.contentSizeWrites, <Size>[const Size(1920, 1080)]);
      expect(window.calls, <String>['center']);
      expect(
        logger.diagnosticLines.any(
          (line) => line.contains('window size restored'),
        ),
        isTrue,
      );
    });

    test('skips the resize when the saved size is already the target', () {
      final settings = _RecordingSettings(prefs, saved: kMinWindowContentSize);
      final window = FakeWindow();
      final controller = WindowGeometryController();
      addTearDown(controller.dispose);

      expect(
        controller.attach(
          settings,
          resolve: () => window,
          primaryWorkArea: () => null,
        ),
        isTrue,
      );

      expect(window.contentSizeWrites, isEmpty);
      expect(window.calls, isEmpty);
      expect(window.listenerCount, 1);
    });

    test('returns false when the window cannot be resolved', () {
      final settings = _RecordingSettings(prefs);
      final controller = WindowGeometryController();
      addTearDown(controller.dispose);

      expect(controller.attach(settings, resolve: () => null), isFalse);
    });

    test('returns false when resolution throws', () {
      final settings = _RecordingSettings(prefs);
      final controller = WindowGeometryController();
      addTearDown(controller.dispose);

      expect(
        controller.attach(
          settings,
          resolve: () => throw StateError('cnativeapi is unavailable'),
        ),
        isFalse,
      );
      expect(
        logger.diagnosticLines.any(
          (line) => line.contains('window geometry unavailable'),
        ),
        isTrue,
      );
    });
  });

  group('WindowGeometryController resize tracking', () {
    test('ignores events that are not resizes', () {
      fakeAsync((async) {
        final settings = _RecordingSettings(prefs);
        final window = FakeWindow();
        final controller = _attach(settings, window);

        window.emitFocused();

        expect(async.pendingTimers, isEmpty);
        controller.dispose();
      });
    });

    test('ignores a resize while the window is maximized', () {
      fakeAsync((async) {
        final settings = _RecordingSettings(prefs);
        final window = FakeWindow();
        final controller = _attach(settings, window);

        window
          ..maximized = true
          ..resizeTo(const Size(1400, 900));
        async.elapse(const Duration(seconds: 1));

        expect(settings.saves, isEmpty);
        controller.dispose();
      });
    });

    test('ignores a resize while the window is full screen', () {
      fakeAsync((async) {
        final settings = _RecordingSettings(prefs);
        final window = FakeWindow();
        final controller = _attach(settings, window);

        window
          ..fullScreen = true
          ..resizeTo(const Size(1400, 900));
        async.elapse(const Duration(seconds: 1));

        expect(settings.saves, isEmpty);
        controller.dispose();
      });
    });

    test('ignores a resize while the window is minimized', () {
      fakeAsync((async) {
        final settings = _RecordingSettings(prefs);
        final window = FakeWindow();
        final controller = _attach(settings, window);

        window
          ..minimized = true
          ..resizeTo(const Size(1400, 900));
        async.elapse(const Duration(seconds: 1));

        expect(settings.saves, isEmpty);
        controller.dispose();
      });
    });

    test('ignores a resize below the minimum content size', () {
      fakeAsync((async) {
        final settings = _RecordingSettings(prefs);
        final window = FakeWindow();
        final controller = _attach(settings, window);

        window.resizeTo(const Size(800, 600));
        async.elapse(const Duration(seconds: 1));

        expect(settings.saves, isEmpty);
        controller.dispose();
      });
    });

    test('saves one coalesced size after the debounce', () {
      fakeAsync((async) {
        final settings = _RecordingSettings(prefs);
        final window = FakeWindow();
        final controller = _attach(settings, window);

        window
          ..resizeTo(const Size(1300, 850))
          ..resizeTo(const Size(1400, 900));
        async.elapse(const Duration(milliseconds: 499));
        expect(settings.saves, isEmpty);

        async.elapse(const Duration(milliseconds: 1));
        expect(settings.saves, <Size>[const Size(1400, 900)]);

        controller.dispose();
      });
    });

    test('flush writes a still-debounced size exactly once', () {
      fakeAsync((async) {
        final settings = _RecordingSettings(prefs);
        final window = FakeWindow();
        final controller = _attach(settings, window);

        window.resizeTo(const Size(1400, 900));
        controller.flush();

        expect(settings.saves, <Size>[const Size(1400, 900)]);

        async.elapse(const Duration(seconds: 1));
        expect(settings.saves, <Size>[const Size(1400, 900)]);

        controller.dispose();
      });
    });

    test('skips a size that was already saved', () {
      fakeAsync((async) {
        final settings = _RecordingSettings(
          prefs,
          saved: kMinWindowContentSize,
        );
        final window = FakeWindow();
        final controller = _attach(settings, window);

        window.resizeTo(kMinWindowContentSize);
        controller.flush();

        expect(settings.saves, isEmpty);
        controller.dispose();
      });
    });

    test('dispose drops the listener and the pending save', () {
      fakeAsync((async) {
        final settings = _RecordingSettings(prefs);
        final window = FakeWindow();
        final controller = _attach(settings, window);

        window.resizeTo(const Size(1400, 900));
        expect(async.pendingTimers, hasLength(1));

        controller.dispose();

        expect(window.listenerCount, 0);
        expect(window.removedListenerIds, hasLength(1));
        expect(async.pendingTimers, isEmpty);

        async.elapse(const Duration(seconds: 1));
        expect(settings.saves, isEmpty);
      });
    });

    test('flush after dispose writes nothing', () {
      fakeAsync((async) {
        final settings = _RecordingSettings(prefs);
        final window = FakeWindow();
        final controller = _attach(settings, window);

        window.resizeTo(const Size(1400, 900));
        controller
          ..dispose()
          ..flush();

        async.elapse(const Duration(seconds: 1));
        expect(settings.saves, isEmpty);
      });
    });
  });
}

WindowGeometryController _attach(
  AppSettings settings,
  FakeWindow window, {
  Duration saveDebounce = const Duration(milliseconds: 500),
}) {
  final controller = WindowGeometryController(saveDebounce: saveDebounce);
  final attached = controller.attach(
    settings,
    resolve: () => window,
    primaryWorkArea: () => null,
  );
  if (!attached) {
    throw StateError('attach failed in test setup');
  }
  return controller;
}

/// [AppSettings] that keeps the window size in memory and records every write,
/// so the assertions can see the difference between "same value again" and
/// "not written at all".
class _RecordingSettings extends AppSettings {
  new(SharedPreferencesWithCache prefs, {this.saved}) : super(prefs: prefs);

  Size? saved;
  final List<Size> saves = <Size>[];

  @override
  Size? get windowContentSize => saved;

  @override
  void saveWindowContentSize(Size size) {
    saves.add(size);
    saved = size;
  }
}
