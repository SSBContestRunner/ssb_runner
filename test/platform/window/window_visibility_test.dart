import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/platform/window/window_visibility.dart';
import 'package:window_manager/window_manager.dart';

import '../../helpers/fake_window.dart';

void main() {
  late AppLogger previous;
  late AppLogger logger;

  setUp(() {
    previous = log;
    logger = AppLogger.memoryBacked();
    installLogger(logger);
    resetWindowGeometryForTesting();
  });

  tearDown(() {
    resetWindowGeometryForTesting();
    installLogger(previous);
  });

  WindowManagerVisibility attachWindow(FakeWindow window) {
    final visibility = WindowManagerVisibility.attach(resolve: () => window);
    expect(visibility, isNotNull);
    addTearDown(visibility!.dispose);
    return visibility;
  }

  group('WindowManagerVisibility.attach', () {
    test('returns null when no window can be resolved', () {
      expect(WindowManagerVisibility.attach(resolve: () => null), isNull);
    });

    test('returns null when resolution throws', () {
      expect(
        WindowManagerVisibility.attach(
          resolve: () => throw StateError('cnativeapi is unavailable'),
        ),
        isNull,
      );
      expect(
        logger.diagnosticLines.any(
          (line) => line.contains('window visibility unavailable'),
        ),
        isTrue,
      );
    });

    test('registers exactly one window listener', () {
      final window = FakeWindow();

      attachWindow(window);

      expect(window.listenerCount, 1);
    });
  });

  group('isVisible', () {
    test('is true while the occlusion state is unknown', () {
      final window = FakeWindow();

      expect(attachWindow(window).isVisible, isTrue);
    });

    test('is true while the window is visible', () {
      final window = FakeWindow(occlusionState: WindowOcclusionState.visible);

      expect(attachWindow(window).isVisible, isTrue);
    });

    test('is false while the window is minimized', () {
      final window = FakeWindow(minimized: true);

      expect(attachWindow(window).isVisible, isFalse);
    });

    test('is false while the window is occluded', () {
      final window = FakeWindow(occlusionState: WindowOcclusionState.occluded);

      expect(attachWindow(window).isVisible, isFalse);
    });

    test('stays true when the window cannot answer', () {
      final window = FakeWindow()..throwing.add('isMinimized');

      expect(attachWindow(window).isVisible, isTrue);
    });
  });

  group('changes', () {
    test('is broadcast', () {
      expect(attachWindow(FakeWindow()).changes.isBroadcast, isTrue);
    });

    test('emits once per visibility change', () async {
      final window = FakeWindow(occlusionState: WindowOcclusionState.visible);
      final visibility = attachWindow(window);
      final emitted = <bool>[];
      final subscription = visibility.changes.listen(emitted.add);
      addTearDown(subscription.cancel);

      // The first read establishes the "already visible" baseline.
      expect(visibility.isVisible, isTrue);

      window
        ..minimized = true
        ..emitMinimized()
        ..emitMinimized();
      await pumpEventQueue();

      expect(emitted, <bool>[false]);
    });

    test('reports minimized, restored and occlusion changes', () async {
      final window = FakeWindow(occlusionState: WindowOcclusionState.visible);
      final visibility = attachWindow(window);
      final emitted = <bool>[];
      final subscription = visibility.changes.listen(emitted.add);
      addTearDown(subscription.cancel);

      window
        ..minimized = true
        ..emitMinimized()
        ..minimized = false
        ..emitRestored()
        ..occlusionState = WindowOcclusionState.occluded
        ..emitOcclusionChanged(WindowOcclusionState.occluded)
        ..emitFocused();
      await pumpEventQueue();

      expect(emitted, <bool>[false, true, false]);
    });
  });

  group('dispose', () {
    test('drops the listener and closes the stream', () async {
      final window = FakeWindow();
      final visibility = WindowManagerVisibility.attach(resolve: () => window)!;
      final done = expectLater(visibility.changes, emitsDone);

      await visibility.dispose();
      await done;

      expect(window.listenerCount, 0);
      expect(window.removedListenerIds, hasLength(1));
    });

    test('tolerates a window that is already gone', () async {
      final window = FakeWindow()..throwing.add('removeListener');
      final visibility = WindowManagerVisibility.attach(resolve: () => window)!;

      await visibility.dispose();

      expect(window.removedListenerIds, isEmpty);
    });
  });
}
