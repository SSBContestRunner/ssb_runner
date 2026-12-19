import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/db/database_bootstrap.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/database/database_health.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:window_manager/window_manager.dart' show Window;

import '../../helpers/main_app_harness.dart';

/// Replaces the desktop window controller: a test process has no native window,
/// so the real controller would always report a degraded capability.
class _StubGeometry extends WindowGeometryController {
  new({this.attaches = true, this.onAttach});

  final bool attaches;
  final void Function()? onAttach;

  @override
  bool attach(
    AppSettings settings, {
    Window? Function()? resolve,
    Size? Function()? primaryWorkArea,
  }) {
    onAttach?.call();
    return attaches;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    AppL10n.current = lookupAppLocalizations(const Locale('en'));
  });

  tearDown(() {
    PlatformCapabilities.resetForTesting();
    boot.stage.value = null;
    log.setVerbose(verbose: false);
  });

  ProviderContainer createContainer(
    TestMainAppHarness harness, {
    MainAppExitSignal? exitSignal,
    WindowGeometryController? geometry,
  }) {
    return ProviderContainer.test(
      retry: (_, _) => null,
      overrides: <Override>[
        appBootstrapProvider.overrideWithValue(harness.bootstrap),
        windowGeometryProvider.overrideWithValue(geometry ?? _StubGeometry()),
        if (exitSignal != null)
          appExitSignalProvider.overrideWithValue(exitSignal),
      ],
    );
  }

  /// Runs the startup sequence and returns the state it settled on.
  Future<AppBootState> load(ProviderContainer container) async {
    final notifier = container.read(appBootProvider.notifier);
    await notifier.start();
    final state = container.read(appBootProvider);
    return state;
  }

  test(
    'transitions from loading to ready and applies verbose setting',
    () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData(<String, Object>{
            'setting_verbose_logging': true,
          });
      final harness = TestMainAppHarness();
      addTearDown(harness.dispose);
      final container = createContainer(harness);

      expect(container.read(appBootProvider), isA<AppBootLoading>());

      final state = await load(container) as AppBootReady;
      expect(state.deps.warning, isNull);
      expect(state.deps.settings.verboseLogging, isTrue);
      expect(harness.audioInitCalls, 1);
      expect(harness.computePoolInits, 1);
      expect(harness.dxccManager.loadCalls, 1);
      expect(harness.callsignLoader.loadCalls, 1);
      expect(boot.phase, 'ready');
      expect(boot.stage.value, isNull);
    },
  );

  test(
    'skips startup audio when the platform starts audio on first gesture',
    () async {
      final harness = TestMainAppHarness(startsAudioDuringBoot: () => false);
      addTearDown(harness.dispose);
      final container = createContainer(harness);

      expect(await load(container), isA<AppBootReady>());
      expect(harness.audioInitCalls, 0);
    },
  );

  test(
    'combines geometry, database migration, and DXCC warnings without failing',
    () async {
      final harness = TestMainAppHarness(
        ensureDatabaseReady: () async => const DatabaseBootstrap(
          location: DatabaseLocation(
            directory: '/tmp/test',
            path: '/tmp/test/history.sqlite',
          ),
          warning: 'History copied from old path',
        ),
        dxccOnLoad: () => throw StateError('corrupt prefix table'),
      );
      addTearDown(harness.dispose);
      final container = createContainer(
        harness,
        geometry: _StubGeometry(attaches: false),
      );

      final state = await load(container) as AppBootReady;
      expect(
        state.deps.warning,
        '${AppL10n.current.windowGeometryUnavailable}\n'
        'History copied from old path\n'
        'Callsign lookups are unavailable.',
      );
      expect(harness.callsignLoader.loadCalls, 1);
    },
  );

  test('emits storage failure that is non-retryable on desktop and retryable on web', () async {
    final desktopHarness = TestMainAppHarness(
      verifyDatabaseHealth: (_) async => const DatabaseHealth(
        error: 'sqlite locked',
        implementation: 'native',
        persistent: false,
      ),
    );
    addTearDown(desktopHarness.dispose);
    final desktopContainer = createContainer(desktopHarness);

    final desktopFailed = await load(desktopContainer) as AppBootFailed;
    expect(desktopFailed.message, 'sqlite locked');
    expect(desktopFailed.storage, isTrue);
    expect(desktopFailed.retryable, isFalse);

    PlatformCapabilities.debugIsWebOverride = true;
    final webHarness = TestMainAppHarness(
      verifyDatabaseHealth: (_) async => const DatabaseHealth(
        error: 'opfs unavailable',
        implementation: 'wasm',
        persistent: false,
      ),
    );
    addTearDown(webHarness.dispose);
    final webContainer = createContainer(webHarness);

    final webFailed = await load(webContainer) as AppBootFailed;
    expect(webFailed.message, 'opfs unavailable');
    expect(webFailed.storage, isTrue);
    expect(webFailed.retryable, isTrue);
  });

  test('fails with timeout message when database health probe hangs', () async {
    final harness = TestMainAppHarness(
      verifyDatabaseHealth: (_) => Completer<DatabaseHealth>().future,
      databaseHealthTimeout: const Duration(milliseconds: 10),
    );
    addTearDown(harness.dispose);
    final container = createContainer(harness);

    final failed = await load(container) as AppBootFailed;
    expect(failed.message, 'database open timed out');
    expect(failed.storage, isTrue);
  });

  test('emits generic AppBootFailed when a required step throws', () async {
    final harness = TestMainAppHarness(
      initComputePool: () => throw StateError('worker isolate boom'),
    );
    addTearDown(harness.dispose);
    final container = createContainer(harness);

    final failed = await load(container) as AppBootFailed;
    expect(failed.message, contains('worker isolate boom'));
    expect(failed.storage, isFalse);
    expect(failed.retryable, isFalse);
  });

  group('persisted language font preloading', () {
    test(
      'preloads CJK fonts for a persisted language before emitting ready',
      () async {
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.withData(<String, Object>{
              'setting_language': AppLanguage.simplifiedChinese.id,
            });
        final fontGate = Completer<void>();
        final fontLoadStarted = Completer<void>();
        final harness = TestMainAppHarness(
          loadFonts: (locale) async {
            if (!fontLoadStarted.isCompleted) fontLoadStarted.complete();
            await fontGate.future;
          },
        );
        addTearDown(harness.dispose);
        final container = createContainer(harness);

        final loadFuture = load(container);

        // The boot state stays in loading while the font download is gated.
        await fontLoadStarted.future;
        expect(container.read(appBootProvider), isA<AppBootLoading>());
        expect(
          harness.loadedFontLocales,
          contains(
            const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
          ),
        );

        fontGate.complete();
        expect(await loadFuture, isA<AppBootReady>());
      },
    );

    test('auto language does not preload any fonts', () async {
      final harness = TestMainAppHarness();
      addTearDown(harness.dispose);
      final container = createContainer(harness);

      expect(await load(container), isA<AppBootReady>());
      expect(harness.loadedFontLocales, isEmpty);
    });
  });

  group('exit signal aborts', () {
    test('aborts immediately when requested before load begins', () async {
      final signal = MainAppExitSignal()..requested = true;
      final harness = TestMainAppHarness();
      addTearDown(harness.dispose);
      final container = createContainer(harness, exitSignal: signal);

      expect(await load(container), isA<AppBootLoading>());
      expect(harness.computePoolInits, 0);
    });

    test(
      'aborts before worker pool init when signaled during settings',
      () async {
        final signal = MainAppExitSignal();
        final harness = TestMainAppHarness();
        addTearDown(harness.dispose);
        final container = createContainer(
          harness,
          exitSignal: signal,
          // Window geometry is restored while the settings are being applied,
          // which is the last step before the worker pool starts.
          geometry: _StubGeometry(onAttach: () => signal.requested = true),
        );

        expect(await load(container), isA<AppBootLoading>());
        expect(harness.computePoolInits, 0);
      },
    );

    test('aborts after worker pool init', () async {
      final signal = MainAppExitSignal();
      final harness = TestMainAppHarness(
        initComputePool: () async => signal.requested = true,
      );
      addTearDown(harness.dispose);
      final container = createContainer(harness, exitSignal: signal);

      expect(await load(container), isA<AppBootLoading>());
      expect(harness.dxccManager.loadCalls, 0);
    });

    test('aborts after database health check', () async {
      final signal = MainAppExitSignal();
      final harness = TestMainAppHarness(
        verifyDatabaseHealth: (_) async {
          signal.requested = true;
          return const DatabaseHealth();
        },
      );
      addTearDown(harness.dispose);
      final container = createContainer(harness, exitSignal: signal);

      expect(await load(container), isA<AppBootLoading>());
      expect(harness.dxccManager.loadCalls, 0);
    });

    test('aborts after DXCC load', () async {
      final signal = MainAppExitSignal();
      final harness = TestMainAppHarness(
        dxccOnLoad: () async => signal.requested = true,
      );
      addTearDown(harness.dispose);
      final container = createContainer(harness, exitSignal: signal);

      expect(await load(container), isA<AppBootLoading>());
      expect(harness.callsignLoader.loadCalls, 0);
    });

    test('aborts after callsign load', () async {
      final signal = MainAppExitSignal();
      final harness = TestMainAppHarness(
        callsignOnLoad: () async => signal.requested = true,
      );
      addTearDown(harness.dispose);
      final container = createContainer(harness, exitSignal: signal);

      expect(await load(container), isA<AppBootLoading>());
    });

    test('aborts while awaiting audio init', () async {
      final signal = MainAppExitSignal();
      final audioGate = Completer<bool>();
      final harness = TestMainAppHarness(
        initAudio: () => audioGate.future,
        callsignOnLoad: () async {
          signal.requested = true;
          audioGate.complete(true);
        },
      );
      addTearDown(harness.dispose);
      final container = createContainer(harness, exitSignal: signal);

      expect(await load(container), isA<AppBootLoading>());
    });
  });
}
