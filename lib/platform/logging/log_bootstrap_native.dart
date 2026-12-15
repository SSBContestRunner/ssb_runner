import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/common/dirs.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';
import 'package:ssb_runner/logging/boot_trace_reader.dart';
import 'package:ssb_runner/logging/log_paths.dart';
import 'package:ssb_runner/logging/log_session.dart';
import 'package:ssb_runner/platform/environment/environment.dart';

const List<String> _libraryExtensions = <String>['.dll', '.so', '.dylib'];

/// Installs the rotating file logger and records the environment snapshot.
///
/// Runs after the first frame so the splash is already on screen; everything
/// the pre-frame in-memory logger captured is replayed into the file with its
/// original timestamp.
///
/// [bootTraceSettleDelay] is the grace period granted to the native `shown`
/// record; tests shorten it instead of waiting in real time.
Future<void> installPlatformLogging({
  @visibleForTesting
  Duration bootTraceSettleDelay = const Duration(milliseconds: 1500),
}) async {
  initializePathRedaction();

  final location = await resolveLogDirectory();
  // Read the metadata once and share it with the session header and the UI.
  final packageInfo = await readPackageInfo();
  final environment = await captureEnvironment();
  final headerLines = await buildSessionHeader(
    location: location,
    packageInfo: packageInfo,
    environment: environment,
  );
  AppInfo.apply(packageInfo);

  final pending = log.bufferedEvents;
  installLogger(
    await AppLogger.restoreFileBacked(
      directory: location.path,
      header: headerLines.map((line) => '# $line').join('\n'),
      pending: pending,
    ),
  );

  log.info(
    'log sink upgraded',
    tag: 'boot',
    fields: <String, Object?>{
      'log_dir': redactPath(location.path),
      'fallback_index': location.fallbackIndex,
      'replayed': pending.length,
    },
  );

  await boot.step('log_ready', () async {
    log.info(
      'log directory resolved',
      tag: 'boot',
      fields: <String, Object?>{
        'log_dir': redactPath(location.path),
        'fallback_index': location.fallbackIndex,
        'mode': kReleaseMode ? 'release' : 'debug',
      },
    );
  });

  await boot.step(
    'boot_trace',
    () => _recordBootTimeline(bootTraceSettleDelay),
  );

  await boot.step('platform', () async {
    log.info('platform snapshot', tag: 'boot', fields: environment.fields);
  });

  // Diagnostics only: they must not delay `application ready`.
  unawaited(boot.step('runtime_env_probe', probeRuntimeEnvironment));
  unawaited(boot.step('storage_probe', probeStorageRoots));
}

/// Merges the Windows runner's native timeline into one `boot timeline`
/// record.
///
/// Only the Windows runner passes `--boot-trace-dir`, so the native phases are
/// absent everywhere else. The record is still written on those platforms with
/// the Dart-side `main_to_first_frame_ms` and no native fields, because the
/// release gate compares that metric on all three platforms
/// (docs/design/quality_gates_strict.md §10). The temporary file is deleted
/// once its content is on disk.
Future<void> _recordBootTimeline(Duration settleDelay) async {
  final directory = boot.nativeTraceDirectory;
  if (directory == null) {
    log.info(
      'boot trace unavailable',
      tag: 'boot',
      fields: <String, Object?>{'reason': 'no-arg'},
    );
    _logBootTimeline(null);
    return;
  }

  final trace = await readBootTrace(directory);
  if (trace == null) {
    log.info(
      'boot trace unavailable',
      tag: 'boot',
      fields: <String, Object?>{'reason': 'missing'},
    );
    await deleteBootTrace(directory);
    return;
  }

  if (trace.state != 'shown') {
    // The native `shown` record is written by the platform thread right after
    // this frame, so it is usually a few milliseconds late. Re-read once, off
    // the startup path, instead of holding `application ready` for 1.5 s.
    Timer(settleDelay, () async {
      final updated = await readBootTrace(directory) ?? trace;
      _logBootTimeline(updated);
      await deleteBootTrace(directory);
    });
    return;
  }

  _logBootTimeline(trace);
  await deleteBootTrace(directory);
}

/// Writes the merged startup timeline.
///
/// [trace] is null when the platform has no native timeline; the Dart-side
/// fields are then recorded on their own.
void _logBootTimeline(NativeBootTrace? trace) {
  log.info('boot timeline', tag: 'boot', fields: _bootTimelineFields(trace));
  if (trace == null) {
    return;
  }
  _logBootWarnings(trace);
}

Map<String, Object?> _bootTimelineFields(NativeBootTrace? trace) {
  final started = boot.startedAtUtc;
  final firstFrame = boot.firstFrameAtUtc;
  final entryUtcMs = trace?.entryUtcMs;
  final elapsedUs = trace?.elapsedUs;
  final phases = trace?.phasesUs ?? const <String, int>{};

  return <String, Object?>{
    'process_to_main_ms': started != null && entryUtcMs != null
        ? started
              .difference(
                DateTime.fromMillisecondsSinceEpoch(entryUtcMs, isUtc: true),
              )
              .inMilliseconds
        : null,
    'main_to_first_frame_ms': started != null && firstFrame != null
        ? firstFrame.difference(started).inMilliseconds
        : null,
    'process_to_first_frame_ms': phases['first_frame'] == null
        ? null
        : phases['first_frame']! ~/ 1000,
    'entry_to_shown_ms': elapsedUs == null ? null : elapsedUs ~/ 1000,
    'window_us': phases['window'],
    'controller_us': phases['controller'],
    'plugins_us': phases['plugins'],
    'first_frame_us': phases['first_frame'],
    'native_state': trace?.state,
    'native_timeout': trace?.timedOut,
    'dart_stalled': trace?.dartStalled,
  };
}

void _logBootWarnings(NativeBootTrace trace) {
  if (trace.timedOut) {
    log.warn(
      'native startup timeout',
      tag: 'boot',
      fields: <String, Object?>{'last_phase': trace.lastPhase},
    );
  }
  if (trace.dartStalled) {
    log.warn(
      'dart startup stalled',
      tag: 'boot',
      fields: <String, Object?>{
        'phase': trace.dartPhase,
        'step': trace.dartStep,
        'gap_ms': trace.dartGapMs,
      },
    );
  }
}

/// Records the native libraries shipped next to the executable.
///
/// The directory listing runs in an isolate: every entry may trigger a virus
/// scanner scan, and enumerating them on the UI isolate stalls the splash.
Future<void> probeRuntimeEnvironment() async {
  final fields = await Isolate.run(_listRuntimeLibraries);
  log.info('runtime environment probe', tag: 'env', fields: fields);
}

Map<String, Object?> _listRuntimeLibraries() {
  final executableDirectory = File(Platform.resolvedExecutable).parent;
  final libraries = <String>[];

  if (executableDirectory.existsSync()) {
    for (final entity in executableDirectory.listSync()) {
      if (entity is! File) {
        continue;
      }

      final name = entity.uri.pathSegments.last.toLowerCase();
      if (_libraryExtensions.any(name.endsWith)) {
        libraries.add(name);
      }
    }
  }
  libraries.sort();

  return <String, Object?>{
    'exe_dir': redactPath(executableDirectory.path),
    'library_count': libraries.length,
    'libraries': libraries.join(','),
  };
}

/// Records whether the folders the app writes to are usable.
///
/// Windows reports the Documents folder as existing even when it is a redirect
/// whose target is gone, and every write below it then fails with "path not
/// found". The type/link details recorded here make that visible in the
/// diagnostics summary instead of only showing up as an opaque errno.
Future<void> probeStorageRoots() async {
  final documents = await documentsPath();
  final roots = await appDataRoots();

  final descriptions = <Map<String, Object?>>[];
  if (documents != null) {
    descriptions.add(await describeDirectory(documents));
  }
  for (final root in roots) {
    descriptions.add(await describeDirectory(root));
  }

  log.info(
    'storage probe',
    tag: 'env',
    fields: <String, Object?>{'roots': descriptions},
  );
}
