// Local web development entry point that matches the production runtime.
//
// A bare `flutter run -d chrome` runs degraded on this project: no COOP/COEP
// headers (SoLoud falls back to the single-threaded ScriptProcessorNode),
// no noise-bed worker script, and DDC debug code. Under that combination the
// first question stutters and the receiver floor arrives late, which is not
// what users see in production (docs/design/web_first_launch_audio_sync_design.md
// §2.5).
//
// This script:
//   1. incrementally compiles tool/web/noise_bed_worker_entry.dart into
//      web/noise_bed_worker.js when the source (or the app DSP library) is
//      newer than the emitted script;
//   2. starts `flutter run -d chrome` with the production COOP/COEP headers and
//      NOISE_BED_WORKER_URL pointing at the dev worker.
//
// Usage:
//   dart run tool/web/run_web_dev.dart [extra flutter run args]
//   dart run tool/web/run_web_dev.dart --rebuild -- --profile
//
// The generated script is git-ignored: it must never drift from its source.

import 'dart:io';

import 'package:path/path.dart' as p;

const String _workerSource = 'tool/web/noise_bed_worker_entry.dart';
const String _workerOutput = 'web/noise_bed_worker.js';

/// Sources the worker imports through the shared app package.
const List<String> _workerDependencies = <String>[
  'lib/audio/ssb_baseband_sim.dart',
  'lib/audio/ssb_if_filter.dart',
  'lib/audio/pcm_level.dart',
];

Future<void> main(List<String> args) async {
  final options = _Options.parse(args);

  if (options.rebuild || _workerNeedsCompile()) {
    await _compileWorker();
  }
  await _runFlutter(options.flutterArgs);
}

class _Options {
  const _Options({required this.rebuild, required this.flutterArgs});

  final bool rebuild;
  final List<String> flutterArgs;

  static _Options parse(List<String> args) {
    var rebuild = false;
    final passthrough = <String>[];
    var afterSeparator = false;
    for (final arg in args) {
      if (afterSeparator) {
        passthrough.add(arg);
        continue;
      }
      if (arg == '--') {
        afterSeparator = true;
      } else if (arg == '--rebuild') {
        rebuild = true;
      } else {
        passthrough.add(arg);
      }
    }
    return _Options(rebuild: rebuild, flutterArgs: passthrough);
  }
}

bool _workerNeedsCompile() {
  final output = File(_workerOutput);
  if (!output.existsSync()) {
    return true;
  }
  final outputTime = output.lastModifiedSync();
  for (final path in <String>[_workerSource, ..._workerDependencies]) {
    final file = File(path);
    if (file.existsSync() && file.lastModifiedSync().isAfter(outputTime)) {
      return true;
    }
  }
  return false;
}

Future<void> _compileWorker() async {
  stdout.writeln('> compiling $_workerSource -> $_workerOutput');
  final result = await Process.run(Platform.resolvedExecutable, <String>[
    'compile',
    'js',
    '-O2',
    '-o',
    _workerOutput,
    _workerSource,
  ]);
  if (result.exitCode != 0) {
    stderr.writeln(
      'error: dart compile js failed for the noise-bed worker:\n'
      '${result.stdout}\n${result.stderr}',
    );
    exit(1);
  }
}

Future<void> _runFlutter(List<String> extraArgs) async {
  final flutter = _flutterExecutable();
  final command = <String>[
    flutter,
    'run',
    '-d',
    'chrome',
    '--web-header=Cross-Origin-Opener-Policy=same-origin',
    '--web-header=Cross-Origin-Embedder-Policy=credentialless',
    '--dart-define=NOISE_BED_WORKER_URL=noise_bed_worker.js',
    ...extraArgs,
  ];
  stdout.writeln('> ${command.join(' ')}');
  final process = await Process.start(
    command.first,
    command.sublist(1),
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await process.exitCode;
  if (code != 0) {
    exit(code);
  }
}

String _flutterExecutable() {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null && root.isNotEmpty) {
    return p.join(root, 'bin', Platform.isWindows ? 'flutter.bat' : 'flutter');
  }
  final fvm = p.join(
    '.fvm',
    'flutter_sdk',
    'bin',
    Platform.isWindows ? 'flutter.bat' : 'flutter',
  );
  if (File(fvm).existsSync()) {
    return fvm;
  }
  return 'flutter';
}
