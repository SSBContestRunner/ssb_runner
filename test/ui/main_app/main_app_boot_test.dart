import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_init_tracker.dart';
import 'package:ssb_runner/db/database_bootstrap.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/database/database_health.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_app/main_app_boot.dart';

import '../../helpers/main_app_harness.dart';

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
    log.setVerbose(false);
  });

  MainAppBootCubit createCubit(
    TestMainAppHarness harness, {
    MainAppExitSignal? exitSignal,
  }) {
    final language = ValueNotifier(AppLanguage.auto);
    final themeMode = ValueNotifier(ThemeMode.light);
    addTearDown(language.dispose);
    addTearDown(themeMode.dispose);
    return MainAppBootCubit(
      language: language,
      themeMode: themeMode,
      audio: AudioInitTracker(),
      exitSignal: exitSignal ?? MainAppExitSignal(),
      bootstrap: harness.bootstrap,
    );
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
      final cubit = createCubit(harness);
      addTearDown(cubit.close);

      expect(cubit.state, isA<MainAppBootLoading>());

      await cubit.load(
        database: harness.database,
        dxccManager: harness.dxccManager,
        callsignLoader: harness.callsignLoader,
        onSettingsReady: (_) => true,
      );

      final state = cubit.state as MainAppBootReady;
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
      final cubit = createCubit(harness);
      addTearDown(cubit.close);

      await cubit.load(
        database: harness.database,
        dxccManager: harness.dxccManager,
        callsignLoader: harness.callsignLoader,
      );

      expect(cubit.state, isA<MainAppBootReady>());
      expect(harness.audioInitCalls, 0);
    },
  );

  test(
    'combines geometry, database migration, and DXCC warnings without failing',
    () async {
      final harness = TestMainAppHarness(
        ensureDatabaseReady: () async => const DatabaseBootstrap(
          directory: '/tmp/test',
          path: '/tmp/test/history.sqlite',
          fallbackIndex: 0,
          warning: 'History copied from old path',
        ),
        dxccOnLoad: () => throw StateError('corrupt prefix table'),
      );
      addTearDown(harness.dispose);
      final cubit = createCubit(harness);
      addTearDown(cubit.close);

      await cubit.load(
        database: harness.database,
        dxccManager: harness.dxccManager,
        callsignLoader: harness.callsignLoader,
        onSettingsReady: (_) => false,
      );

      final state = cubit.state as MainAppBootReady;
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
    final desktopCubit = createCubit(desktopHarness);
    addTearDown(desktopCubit.close);

    await desktopCubit.load(
      database: desktopHarness.database,
      dxccManager: desktopHarness.dxccManager,
      callsignLoader: desktopHarness.callsignLoader,
    );

    final desktopFailed = desktopCubit.state as MainAppBootFailed;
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
    final webCubit = createCubit(webHarness);
    addTearDown(webCubit.close);

    await webCubit.load(
      database: webHarness.database,
      dxccManager: webHarness.dxccManager,
      callsignLoader: webHarness.callsignLoader,
    );

    final webFailed = webCubit.state as MainAppBootFailed;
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
    final cubit = createCubit(harness);
    addTearDown(cubit.close);

    await cubit.load(
      database: harness.database,
      dxccManager: harness.dxccManager,
      callsignLoader: harness.callsignLoader,
    );

    final failed = cubit.state as MainAppBootFailed;
    expect(failed.message, 'database open timed out');
    expect(failed.storage, isTrue);
  });

  test('emits generic MainAppBootFailed when a required step throws', () async {
    final harness = TestMainAppHarness(
      initComputePool: () => throw StateError('worker isolate boom'),
    );
    addTearDown(harness.dispose);
    final cubit = createCubit(harness);
    addTearDown(cubit.close);

    await cubit.load(
      database: harness.database,
      dxccManager: harness.dxccManager,
      callsignLoader: harness.callsignLoader,
    );

    final failed = cubit.state as MainAppBootFailed;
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
        final cubit = createCubit(harness);
        addTearDown(cubit.close);

        final loadFuture = cubit.load(
          database: harness.database,
          dxccManager: harness.dxccManager,
          callsignLoader: harness.callsignLoader,
        );

        // The boot state stays in loading while the font download is gated.
        await fontLoadStarted.future;
        expect(cubit.state, isA<MainAppBootLoading>());
        expect(
          harness.loadedFontLocales,
          contains(
            const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
          ),
        );

        fontGate.complete();
        await loadFuture;
        expect(cubit.state, isA<MainAppBootReady>());
      },
    );

    test('auto language does not preload any fonts', () async {
      final harness = TestMainAppHarness();
      addTearDown(harness.dispose);
      final cubit = createCubit(harness);
      addTearDown(cubit.close);

      await cubit.load(
        database: harness.database,
        dxccManager: harness.dxccManager,
        callsignLoader: harness.callsignLoader,
      );

      expect(cubit.state, isA<MainAppBootReady>());
      expect(harness.loadedFontLocales, isEmpty);
    });
  });

  group('exit signal aborts', () {
    test('aborts immediately when requested before load begins', () async {
      final signal = MainAppExitSignal()..requested = true;
      final harness = TestMainAppHarness();
      addTearDown(harness.dispose);
      final cubit = createCubit(harness, exitSignal: signal);
      addTearDown(cubit.close);

      await cubit.load(
        database: harness.database,
        dxccManager: harness.dxccManager,
        callsignLoader: harness.callsignLoader,
      );

      expect(cubit.state, isA<MainAppBootLoading>());
      expect(harness.computePoolInits, 0);
    });

    test(
      'aborts before worker pool init when signaled during settings',
      () async {
        final signal = MainAppExitSignal();
        final harness = TestMainAppHarness();
        addTearDown(harness.dispose);
        final cubit = createCubit(harness, exitSignal: signal);
        addTearDown(cubit.close);

        await cubit.load(
          database: harness.database,
          dxccManager: harness.dxccManager,
          callsignLoader: harness.callsignLoader,
          onSettingsReady: (_) {
            signal.requested = true;
            return true;
          },
        );

        expect(cubit.state, isA<MainAppBootLoading>());
        expect(harness.computePoolInits, 0);
      },
    );

    test('aborts after worker pool init', () async {
      final signal = MainAppExitSignal();
      final harness = TestMainAppHarness(
        initComputePool: () async => signal.requested = true,
      );
      addTearDown(harness.dispose);
      final cubit = createCubit(harness, exitSignal: signal);
      addTearDown(cubit.close);

      await cubit.load(
        database: harness.database,
        dxccManager: harness.dxccManager,
        callsignLoader: harness.callsignLoader,
      );

      expect(cubit.state, isA<MainAppBootLoading>());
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
      final cubit = createCubit(harness, exitSignal: signal);
      addTearDown(cubit.close);

      await cubit.load(
        database: harness.database,
        dxccManager: harness.dxccManager,
        callsignLoader: harness.callsignLoader,
      );

      expect(cubit.state, isA<MainAppBootLoading>());
      expect(harness.dxccManager.loadCalls, 0);
    });

    test('aborts after DXCC load', () async {
      final signal = MainAppExitSignal();
      final harness = TestMainAppHarness(
        dxccOnLoad: () async => signal.requested = true,
      );
      addTearDown(harness.dispose);
      final cubit = createCubit(harness, exitSignal: signal);
      addTearDown(cubit.close);

      await cubit.load(
        database: harness.database,
        dxccManager: harness.dxccManager,
        callsignLoader: harness.callsignLoader,
      );

      expect(cubit.state, isA<MainAppBootLoading>());
      expect(harness.callsignLoader.loadCalls, 0);
    });

    test('aborts after callsign load', () async {
      final signal = MainAppExitSignal();
      final harness = TestMainAppHarness(
        callsignOnLoad: () async => signal.requested = true,
      );
      addTearDown(harness.dispose);
      final cubit = createCubit(harness, exitSignal: signal);
      addTearDown(cubit.close);

      await cubit.load(
        database: harness.database,
        dxccManager: harness.dxccManager,
        callsignLoader: harness.callsignLoader,
      );

      expect(cubit.state, isA<MainAppBootLoading>());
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
      final cubit = createCubit(harness, exitSignal: signal);
      addTearDown(cubit.close);

      await cubit.load(
        database: harness.database,
        dxccManager: harness.dxccManager,
        callsignLoader: harness.callsignLoader,
      );

      expect(cubit.state, isA<MainAppBootLoading>());
    });
  });
}
