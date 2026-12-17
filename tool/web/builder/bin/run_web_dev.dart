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
//   dart run tool/web/builder/bin/run_web_dev.dart [extra flutter run args]
//   dart run tool/web/builder/bin/run_web_dev.dart --rebuild -- --profile
//   dart run tool/web/builder/bin/run_web_dev.dart --repo-root=/path/to/checkout
//
// The generated script is git-ignored: it must never drift from its source.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_web_builder/loader_logo.dart';

const String _workerSource = 'tool/web/noise_bed_worker_entry.dart';
const String _workerOutput = 'web/noise_bed_worker.js';

/// Sources the worker imports through the shared app package.
const List<String> _workerDependencies = <String>[
  'lib/audio/ssb_baseband_sim.dart',
  'lib/audio/ssb_if_filter.dart',
  'lib/audio/pcm_level.dart',
];

Future<void> main(List<String> args) async {
  final repoRoot = _resolveRepoRoot(args);
  final options = _Options.parse(args);

  try {
    checkLoaderLogoHtmlFile(repoRoot, p.join(repoRoot, 'web', 'index.html'));
  } on LoaderLogoException catch (error) {
    _fail(error.message);
  }

  if (options.rebuild || _workerNeedsCompile(repoRoot)) {
    await _compileWorker(repoRoot);
  }
  await _runFlutter(repoRoot, options.flutterArgs);
}

class _Options {
  const new({required this.rebuild, required this.flutterArgs});

  factory parse(List<String> args) {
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
      } else if (arg.startsWith('--repo-root=')) {
        // Resolved before parsing; accepted here so it never reaches flutter.
      } else {
        passthrough.add(arg);
      }
    }
    return _Options(rebuild: rebuild, flutterArgs: passthrough);
  }

  final bool rebuild;
  final List<String> flutterArgs;
}

/// Locates the ssb_runner checkout that owns `web/` and `pubspec.yaml`.
///
/// The builder lives in a nested package (`tool/web/builder`), so the process
/// cwd may be either the repository root or that package directory. Everything
/// the script touches is resolved from here instead of the cwd.
String _resolveRepoRoot(List<String> args) {
  String? explicit;
  for (final arg in args) {
    if (arg.startsWith('--repo-root=')) {
      explicit = arg.substring('--repo-root='.length);
    }
  }
  if (explicit != null) {
    final root = Directory(explicit).absolute;
    if (!_isRepoRoot(root)) {
      _fail('--repo-root is not an ssb_runner checkout: ${root.path}');
    }
    return root.path;
  }

  var directory = Directory.current.absolute;
  while (true) {
    if (_isRepoRoot(directory)) {
      return directory.path;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      _fail(
        'could not locate the ssb_runner repository root from '
        '${Directory.current.path}; pass --repo-root=<path>',
      );
    }
    directory = parent;
  }
}

bool _isRepoRoot(Directory directory) {
  final pubspec = File(p.join(directory.path, 'pubspec.yaml'));
  final index = File(p.join(directory.path, 'web', 'index.html'));
  if (!pubspec.existsSync() || !index.existsSync()) {
    return false;
  }
  return RegExp(
    r'^name:\s*ssb_runner\s*$',
    multiLine: true,
  ).hasMatch(pubspec.readAsStringSync());
}

bool _workerNeedsCompile(String repoRoot) {
  final output = File(p.join(repoRoot, _workerOutput));
  if (!output.existsSync()) {
    return true;
  }
  final outputTime = output.lastModifiedSync();
  for (final path in <String>[_workerSource, ..._workerDependencies]) {
    final file = File(p.join(repoRoot, path));
    if (file.existsSync() && file.lastModifiedSync().isAfter(outputTime)) {
      return true;
    }
  }
  return false;
}

Future<void> _compileWorker(String repoRoot) async {
  stdout.writeln('> compiling $_workerSource -> $_workerOutput');
  final result = await Process.run(Platform.resolvedExecutable, <String>[
    'compile',
    'js',
    '-O2',
    '--packages=${p.join(repoRoot, '.dart_tool', 'package_config.json')}',
    '-o',
    p.join(repoRoot, _workerOutput),
    _workerSource,
  ], workingDirectory: repoRoot);
  if (result.exitCode != 0) {
    stderr.writeln(
      'error: dart compile js failed for the noise-bed worker:\n'
      '${result.stdout}\n${result.stderr}',
    );
    exit(1);
  }
}

Future<void> _runFlutter(String repoRoot, List<String> extraArgs) async {
  final flutter = _flutterExecutable(repoRoot);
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
    workingDirectory: repoRoot,
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await process.exitCode;
  if (code != 0) {
    exit(code);
  }
}

String _flutterExecutable(String repoRoot) {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null && root.isNotEmpty) {
    return p.join(root, 'bin', Platform.isWindows ? 'flutter.bat' : 'flutter');
  }
  final fvm = p.join(
    repoRoot,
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

Never _fail(String message) {
  stderr.writeln('error: $message');
  exit(1);
}
