import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/audio/audio_init_tracker.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/exit/exit_flow.dart';
import 'package:ssb_runner/platform/exit/exit_port.dart';
import 'package:ssb_runner/state/app/app_media_bootstrap.dart';
import 'package:ssb_runner/state/app/app_process_bootstrap.dart';
import 'package:ssb_runner/state/app/app_runtime_bootstrap.dart';
import 'package:ssb_runner/state/app/app_window_bootstrap.dart';
import 'package:ssb_runner/state/app/ui_boot_hooks.dart';

export 'package:ssb_runner/state/app/app_media_bootstrap.dart';
export 'package:ssb_runner/state/app/app_process_bootstrap.dart';
export 'package:ssb_runner/state/app/app_runtime_bootstrap.dart';
export 'package:ssb_runner/state/app/app_window_bootstrap.dart';
export 'package:ssb_runner/state/app/ui_boot_hooks.dart';

/// Everything `MainApp` wires together at startup.
///
/// Every field defaults to the production implementation, so callers that do
/// not pass a bundle get exactly the previous behaviour. Tests pass a bundle
/// of fakes instead of reaching into singleton state
/// (docs/design/test_coverage_95_design.md §3, Seam #2).
///
/// The bundle is grouped by responsibility because the strict quality gates
/// cap every constructor at four parameters
/// (docs/design/quality_gates_strict.md §3).
@immutable
class MainAppBootstrap {
  const new({
    this.runtime = const AppRuntimeBootstrap(),
    this.media = const AppMediaBootstrap(),
    this.host = const AppHostBootstrap(),
    this.ui,
  });

  /// Storage, logging and catalogue loading.
  final AppRuntimeBootstrap runtime;

  /// Audio engine and the resident audio monitor.
  final AppMediaBootstrap media;

  /// Window, exit and process services.
  final AppHostBootstrap host;

  /// UI-only boot hooks; null falls back to the production implementations in
  /// `lib/ui/`, which this layer must not import.
  final UiBootHooks? ui;
}

/// Window, exit and process services.
@immutable
class AppHostBootstrap {
  const new({
    this.window = const AppWindowBootstrap(),
    this.exit = const AppExitBootstrap(),
    this.process = const AppProcessBootstrap(),
  });

  final AppWindowBootstrap window;
  final AppExitBootstrap exit;
  final AppProcessBootstrap process;
}

/// Exit hooks and the platform exit request.
@immutable
class AppExitBootstrap {
  const new({
    this.installExitHooks = installPlatformExitHooks,
    this.requestAppExit = requestAppExitWithBootstrap,
  });

  final void Function({required AsyncAction onPageHide}) installExitHooks;

  final Future<AppExitResponse> Function(
    MainAppBootstrap bootstrap,
    AudioInitTracker audio,
  )
  requestAppExit;
}

/// Answers the platform's exit request using [bootstrap]'s wiring.
Future<AppExitResponse> requestAppExitWithBootstrap(
  MainAppBootstrap bootstrap,
  AudioInitTracker audio,
) {
  return handlePlatformExitRequest(
    audio: audio,
    stopAudioMonitor: () async {
      bootstrap.media.monitor.stopAudioMonitor();
    },
    plan: ExitCleanupPlan(
      deinitAudio: bootstrap.media.engine.deinitAudio,
      disposeWorkers: bootstrap.host.process.disposeComputePool,
      flushLogs: bootstrap.runtime.logging.flushLogs,
      onError: (step, error, stackTrace) => log.warn(
        '$step failed',
        tag: 'exit',
        error: CaughtError(error, stackTrace),
      ),
    ),
  );
}
