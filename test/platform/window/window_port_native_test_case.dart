import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/platform/window/window_port_native.dart';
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

  bool logged(String message) =>
      logger.diagnosticLines.any((line) => line.contains(message));

  group('hideWindowUntilFirstFrame', () {
    test('makes the resolved window fully transparent', () async {
      final window = FakeWindow();
      debugGetCurrentWindow = () => window;

      await hideWindowUntilFirstFrame();

      expect(window.opacityWrites, <double>[0]);
      expect(logged('window hide failed'), isFalse);
    });

    test('does nothing when no window can be resolved', () async {
      debugGetCurrentWindow = () => null;
      debugGetAllWindows = () => const <Window>[];

      await hideWindowUntilFirstFrame();

      expect(logged('window hide failed'), isFalse);
    });

    test('swallows a throwing window manager', () async {
      final window = FakeWindow()..throwing.add('opacity');
      debugGetCurrentWindow = () => window;

      await hideWindowUntilFirstFrame();

      expect(window.opacityWrites, isEmpty);
      expect(logged('window hide failed'), isTrue);
    });
  });

  group('revealWindow', () {
    test('applies the geometry, then shows and focuses the window', () async {
      final window = FakeWindow();
      debugGetCurrentWindow = () => window;

      await revealWindow();

      expect(window.resizable, isTrue);
      expect(window.contentSizeWrites, <Size>[kMinWindowContentSize]);
      expect(window.minimumSizeWrites, <Size>[const Size(1124, 811)]);
      expect(window.opacityWrites, <double>[1]);
      expect(window.calls, <String>['center', 'show', 'focus']);
      expect(logged('window geometry'), isTrue);
    });

    test('restores a minimized window before showing it', () async {
      final window = FakeWindow(minimized: true);
      debugGetCurrentWindow = () => window;

      await revealWindow();

      expect(window.calls, <String>['center', 'restore', 'show', 'focus']);
      expect(window.isMinimized, isFalse);
    });

    test('still restores opacity when the geometry call throws', () async {
      final window = FakeWindow()..throwing.add('contentSize');
      debugGetCurrentWindow = () => window;

      await revealWindow();

      expect(logged('window configure failed'), isTrue);
      expect(window.opacityWrites, <double>[1]);
      expect(window.calls, <String>['show', 'focus']);
    });

    test('swallows a throwing show call', () async {
      final window = FakeWindow()..throwing.add('show');
      debugGetCurrentWindow = () => window;

      await revealWindow();

      expect(logged('window show failed'), isTrue);
    });

    test('does nothing when no window can be resolved', () async {
      debugGetCurrentWindow = () => null;
      debugGetAllWindows = () => const <Window>[];

      await revealWindow();

      expect(logged('window configure failed'), isFalse);
      expect(logged('window show failed'), isFalse);
    });
  });

  group('scheduleTestWindowClose', () {
    test('ignores an absent CI variable', () {
      fakeAsync((async) {
        scheduleTestWindowClose(environment: const <String, String>{});

        expect(async.pendingTimers, isEmpty);
      });
    });

    test('ignores a non-numeric CI variable', () {
      fakeAsync((async) {
        scheduleTestWindowClose(
          environment: const <String, String>{
            'SSB_RUNNER_TEST_CLOSE_WINDOW_AFTER': 'soon',
          },
        );

        expect(async.pendingTimers, isEmpty);
      });
    });

    test('closes the resolved window when the delay is zero', () {
      fakeAsync((async) {
        final window = FakeWindow();
        debugGetCurrentWindow = () => window;

        scheduleTestWindowClose(
          environment: const <String, String>{
            'SSB_RUNNER_TEST_CLOSE_WINDOW_AFTER': '0',
          },
        );
        expect(window.calls, isEmpty);

        async.elapse(Duration.zero);

        expect(window.calls, <String>['close']);
        expect(logged('closing window by test hook'), isTrue);
      });
    });

    test('logs a throwing close without rethrowing', () {
      fakeAsync((async) {
        final window = FakeWindow()..throwing.add('close');
        debugGetCurrentWindow = () => window;

        scheduleTestWindowClose(
          environment: const <String, String>{
            'SSB_RUNNER_TEST_CLOSE_WINDOW_AFTER': '0',
          },
        );

        expect(() => async.elapse(Duration.zero), returnsNormally);
        expect(logged('test window close failed'), isTrue);
      });
    });
  });
}
