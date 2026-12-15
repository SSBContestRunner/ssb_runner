import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/audio/audio_init_tracker.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/platform/single_instance/single_instance.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/state/app/main_app_bootstrap.dart';

/// Startup wiring; the default bundle is the production implementation.
///
/// `MainApp` overrides this provider with the bundle it was given, so tests keep
/// injecting fakes without touching singleton state.
final appBootstrapProvider = Provider<MainAppBootstrap>(
  (ref) => const MainAppBootstrap(),
);

/// One database instance for the whole app: the provider, the startup health
/// probe and the history backup entry all share it.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = ref
      .watch(appBootstrapProvider)
      .runtime
      .storage
      .createDatabase();
  ref.onDispose(() => unawaited(database.close()));
  return database;
});

final audioLoaderProvider = Provider<AudioLoader>(
  (ref) => ref.watch(appBootstrapProvider).media.engine.createAudioLoader(),
);

final audioPlayerProvider = Provider<AudioPlayer>(
  (ref) => ref.watch(appBootstrapProvider).media.engine.createAudioPlayer(),
);

final callsignLoaderProvider = Provider<CallsignLoader>(
  (ref) =>
      ref.watch(appBootstrapProvider).runtime.catalog.createCallsignLoader(),
);

final dxccManagerProvider = Provider<DxccManager>(
  (ref) => ref
      .watch(appBootstrapProvider)
      .runtime
      .catalog
      .createDxccManager(ref.watch(appDatabaseProvider)),
);

/// Restores the saved window size after prefs load and records later resizes.
final windowGeometryProvider = Provider<WindowGeometryController>((ref) {
  final geometry = ref.watch(appBootstrapProvider).host.window.createGeometry();
  ref.onDispose(geometry.dispose);
  return geometry;
});

/// Tracks the audio initialisation so the exit path knows whether it is safe to
/// answer the platform's exit request.
final audioInitTrackerProvider = Provider<AudioInitTracker>(
  (ref) => AudioInitTracker(),
);

/// The resident audio output monitor is provided by the desktop-only
/// `audio_monitor_providers.dart` so this file stays free of `dart:io` types.

/// Publishes the state a waiting browser tab reads before offering a takeover.
final singleInstanceStateTrackerProvider = Provider<SingleInstanceStateTracker>(
  (ref) {
    final tracker = SingleInstanceStateTracker(publish: setSingleInstanceState);
    ref.onDispose(tracker.dispose);
    return tracker;
  },
);
