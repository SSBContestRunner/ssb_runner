// Builds the static Flutter Web bundle described by
// docs/design/web_static_deployment_design.md:
//
//   1. flutter build web --release --no-web-resources-cdn
//   2. prune files the Chromium-only runtime never loads
//   3. content-hash the entrypoint and the two root-level database assets
//      (Flutter 3.50 rejects --web-content-hash together with deferred
//      imports, so the parts keep stable names and revalidate)
//   4. render sw.js from web/sw.js and write version.json
//   5. validate the result so a broken deploy fails in CI, not in a browser
//
// Usage (from the repository root):
//   dart run tool/web/builder/bin/build_web.dart [--base-href=/]
//                                      [--output=build/web]
//                                      [--flutter=/path/to/flutter]
//                                      [--repo-root=/path/to/checkout]
//                                      [--crash-proxy-url=/api/crash]
//                                      [--turnstile-site-key=0x4...]
//                                      [--release-channel=stable|nightly|local]
//                                      [--channel-switch-url=https://...]
//                                      [--git-commit=<40-char-sha>]
//                                      [--repo-url=https://github.com/...]
//
// It also runs from its own package directory as `dart run bin/build_web.dart`;
// the repository root is then discovered by walking up from the working
// directory. Every path below is anchored to that root, never to the process
// cwd.
//
// CRASH_PROXY_URL, TURNSTILE_SITE_KEY, APP_RELEASE_CHANNEL,
// APP_CHANNEL_SWITCH_URL, APP_REPO_URL, and GITHUB_SHA are also read from the
// environment. Leaving CRASH_PROXY_URL empty matches a purely static
// deployment, where /api/crash would 404.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_web_builder/loader_logo.dart';

Future<void> main(List<String> args) async {
  final repoRoot = _resolveRepoRoot(args);
  final options = _Options.parse(args, repoRoot: repoRoot);
  final out = Directory(
    p.isAbsolute(options.output)
        ? options.output
        : p.join(repoRoot, options.output),
  );

  _checkLoaderLogo(repoRoot, p.join(repoRoot, 'web', 'index.html'));
  await _workerTool(repoRoot, ['verify']);
  final sqlite = _hashRootAsset(repoRoot, 'sqlite3.wasm');
  final drift = _hashRootAsset(repoRoot, 'drift_worker.js');
  final noiseWorker = await _compileNoiseBedWorker(repoRoot);

  // Flutter overwrites files but does not remove stale hashed entrypoints from
  // a previous build, which would inflate the bundle and the SW shell scan.
  if (out.existsSync()) {
    out.deleteSync(recursive: true);
  }

  await _runBuild(
    options,
    repoRoot,
    sqliteName: sqlite,
    driftName: drift,
    noiseWorkerName: noiseWorker.name,
  );

  _prune(out);
  _renameRootDatabaseAssets(out, sqliteName: sqlite, driftName: drift);
  final mainJs = _renameMainEntrypoint(out);
  _writeNoiseBedWorker(out, noiseWorker);
  _buildVoicePacks(out);

  _writeIndexPreloads(
    out,
    mainJs: mainJs,
    sqliteName: sqlite,
    driftName: drift,
  );
  _writeVersionJson(out, options);
  _writeServiceWorker(
    out,
    repoRoot,
    mainJs: mainJs,
    sqliteName: sqlite,
    driftName: drift,
    noiseWorkerName: noiseWorker.name,
  );
  _writeAssetsIgnore(out);

  _validate(
    out,
    mainJs: mainJs,
    sqliteName: sqlite,
    driftName: drift,
    noiseWorkerName: noiseWorker.name,
  );
  _applyTurnstileSiteKey(out, options.turnstileSiteKey);
  _checkLoaderLogo(repoRoot, p.join(out.path, 'index.html'));
  await _workerTool(repoRoot, ['verify', out.path]);
  _printSummary(out);
}

class _Options {
  const new({
    required this.baseHref,
    required this.output,
    required this.flutter,
    required this.crashProxyUrl,
    required this.turnstileSiteKey,
    required this.releaseChannel,
    required this.channelSwitchUrl,
    required this.gitCommit,
    required this.repoUrl,
  });

  factory parse(List<String> args, {required String repoRoot}) {
    var baseHref = '/';
    var output = 'build/web';
    var flutter = _defaultFlutter(repoRoot);
    var crashProxyUrl = Platform.environment['CRASH_PROXY_URL'] ?? '';
    var turnstileSiteKey = Platform.environment['TURNSTILE_SITE_KEY'] ?? '';
    var releaseChannel = Platform.environment['APP_RELEASE_CHANNEL'] ?? 'local';
    var channelSwitchUrl = Platform.environment['APP_CHANNEL_SWITCH_URL'] ?? '';
    var gitCommit =
        Platform.environment['APP_GIT_COMMIT'] ??
        Platform.environment['GITHUB_SHA'] ??
        '';
    var repoUrl =
        Platform.environment['APP_REPO_URL'] ??
        'https://github.com/SSBContestRunner/ssb_runner';

    for (final arg in args) {
      if (arg == '--help' || arg == '-h') {
        stdout.writeln(
          'Usage: dart run tool/web/builder/bin/build_web.dart '
          '[--base-href=/] [--output=build/web] [--flutter=flutter] '
          '[--repo-root=/path/to/checkout] '
          '[--crash-proxy-url=/api/crash] '
          '[--turnstile-site-key=0x4...] '
          '[--release-channel=stable|nightly|local] '
          '[--channel-switch-url=https://...] '
          '[--git-commit=<sha>] [--repo-url=https://github.com/...]',
        );
        exit(0);
      }
      final value = _valueOf(arg);
      if (arg.startsWith('--base-href=')) {
        baseHref = value;
      } else if (arg.startsWith('--output=')) {
        output = value;
      } else if (arg.startsWith('--flutter=')) {
        flutter = value;
      } else if (arg.startsWith('--repo-root=')) {
        // Resolved before parsing; accepted here so it is not "unknown".
      } else if (arg.startsWith('--crash-proxy-url=')) {
        crashProxyUrl = value;
      } else if (arg.startsWith('--turnstile-site-key=')) {
        turnstileSiteKey = value;
      } else if (arg.startsWith('--release-channel=')) {
        releaseChannel = value;
      } else if (arg.startsWith('--channel-switch-url=')) {
        channelSwitchUrl = value;
      } else if (arg.startsWith('--git-commit=')) {
        gitCommit = value;
      } else if (arg.startsWith('--repo-url=')) {
        repoUrl = value;
      } else {
        _fail('unknown argument: $arg');
      }
    }

    if (!baseHref.startsWith('/') || !baseHref.endsWith('/')) {
      _fail('--base-href must start and end with "/": $baseHref');
    }

    const allowedChannels = <String>{'stable', 'nightly', 'local'};
    if (!allowedChannels.contains(releaseChannel)) {
      _fail(
        '--release-channel must be one of ${allowedChannels.join(', ')}: '
        '$releaseChannel',
      );
    }

    if (gitCommit.isEmpty) {
      gitCommit = _detectGitCommit(repoRoot);
    }
    if (gitCommit.isNotEmpty &&
        !RegExp(
          r'^[0-9a-f]{7,40}$',
          caseSensitive: false,
        ).hasMatch(gitCommit)) {
      _fail('--git-commit must be a 7-40 character hex SHA: $gitCommit');
    }

    return _Options(
      baseHref: baseHref,
      output: output,
      flutter: flutter,
      crashProxyUrl: crashProxyUrl,
      turnstileSiteKey: turnstileSiteKey.trim(),
      releaseChannel: releaseChannel,
      channelSwitchUrl: channelSwitchUrl,
      gitCommit: gitCommit.toLowerCase(),
      repoUrl: repoUrl,
    );
  }

  final String baseHref;
  final String output;
  final String flutter;
  final String crashProxyUrl;
  final String turnstileSiteKey;
  final String releaseChannel;
  final String channelSwitchUrl;
  final String gitCommit;
  final String repoUrl;

  static String _detectGitCommit(String repoRoot) {
    try {
      final result = Process.runSync('git', <String>[
        'rev-parse',
        'HEAD',
      ], workingDirectory: repoRoot);
      if (result.exitCode == 0) {
        final sha = (result.stdout as String).trim();
        if (RegExp(r'^[0-9a-f]{7,40}$', caseSensitive: false).hasMatch(sha)) {
          return sha;
        }
      }
    } on ProcessException {
      // Git is unavailable; leave commit empty.
    }
    return '';
  }

  static String _valueOf(String arg) {
    final index = arg.indexOf('=');
    if (index < 0) {
      _fail('expected --name=value, got: $arg');
    }
    return arg.substring(index + 1);
  }

  static String _defaultFlutter(String repoRoot) {
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root != null && root.isNotEmpty) {
      return p.join(
        root,
        'bin',
        Platform.isWindows ? 'flutter.bat' : 'flutter',
      );
    }
    // Local FVM checkouts keep this symlink even when `flutter` is not on PATH.
    final fvm = File(
      p.join(
        repoRoot,
        '.fvm',
        'flutter_sdk',
        'bin',
        Platform.isWindows ? 'flutter.bat' : 'flutter',
      ),
    );
    if (fvm.existsSync()) {
      return fvm.path;
    }
    return 'flutter';
  }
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

String _hashRootAsset(String repoRoot, String name) {
  final file = File(p.join(repoRoot, 'web', name));
  if (!file.existsSync()) {
    _fail('missing web/$name');
  }
  final hash = sha256
      .convert(file.readAsBytesSync())
      .toString()
      .substring(0, 8);
  final extension = p.extension(name);
  final stem = name.substring(0, name.length - extension.length);
  return '$stem.$hash$extension';
}

class _NoiseBedWorker {
  const new(this.name, this.file);

  final String name;
  final File file;
}

/// Compiles the noise-bed worker entry with dart2js and content-hashes the
/// result, mirroring how drift_worker.js is handled.
Future<_NoiseBedWorker> _compileNoiseBedWorker(String repoRoot) async {
  final output = File(
    p.join(repoRoot, '.dart_tool', 'ssb', 'noise_bed_worker.js'),
  );
  output.parent.createSync(recursive: true);
  if (output.existsSync()) {
    output.deleteSync();
  }

  // The entry imports package:ssb_runner and package:web, so it must compile
  // with the app's package graph even though this script resolves its own.
  // The output is JavaScript; no native build hooks run.
  final result = await Process.run(Platform.resolvedExecutable, <String>[
    'compile',
    'js',
    '-O4',
    '--packages=${p.join(repoRoot, '.dart_tool', 'package_config.json')}',
    '-o',
    output.path,
    p.join('tool', 'web', 'noise_bed_worker_entry.dart'),
  ], workingDirectory: repoRoot);
  if (result.exitCode != 0) {
    _fail(
      'dart compile js failed for the noise-bed worker:\n'
      '${result.stdout}\n${result.stderr}',
    );
  }
  if (!output.existsSync()) {
    _fail('dart compile js did not emit ${output.path}');
  }

  final hash = sha256
      .convert(output.readAsBytesSync())
      .toString()
      .substring(0, 8);
  return _NoiseBedWorker('noise_bed_worker.$hash.js', output);
}

void _writeNoiseBedWorker(Directory out, _NoiseBedWorker worker) {
  worker.file.copySync(p.join(out.path, worker.name));
}

/// Aggregates the per-file voice library into one binary pack per accent plus a
/// small index. A cold page then needs one request per accent instead of one
/// RTT per 3 KB clip, and the manifest is the authoritative existence table.
void _buildVoicePacks(Directory out) {
  final source = Directory(p.join(out.path, 'assets', 'assets', 'voice'));
  _requireDirectory(source);
  final target = Directory(p.join(out.path, 'assets', 'voice_packs'))
    ..createSync(recursive: true);

  final packs = <String, Map<String, Object?>>{};
  final accents = source.listSync().whereType<Directory>().toList()
    ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));

  for (final accentDirectory in accents) {
    final accent = p.basename(accentDirectory.path);
    final files =
        accentDirectory
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.toLowerCase().endsWith('.mp3'))
            .toList()
          ..sort((a, b) {
            final left = p.relative(a.path, from: accentDirectory.path);
            final right = p.relative(b.path, from: accentDirectory.path);
            return left.compareTo(right);
          });

    final builder = BytesBuilder(copy: false);
    final entries = <String, List<int>>{};
    for (final file in files) {
      final relative = p.posix.joinAll(
        p.split(p.relative(file.path, from: accentDirectory.path)),
      );
      final bytes = file.readAsBytesSync();
      entries[relative] = <int>[builder.length, bytes.length];
      builder.add(bytes);
    }

    final bytes = builder.toBytes();
    final hash = sha256.convert(bytes).toString().substring(0, 8);
    final name = '$accent.$hash.bin';
    File(p.join(target.path, name)).writeAsBytesSync(bytes);
    packs[accent] = <String, Object?>{
      'file': name,
      'size': bytes.length,
      'entries': entries,
    };
  }

  File(p.join(target.path, 'manifest.json')).writeAsStringSync(
    jsonEncode(<String, Object?>{'version': 1, 'packs': packs}),
  );
}

Future<void> _runBuild(
  _Options options,
  String repoRoot, {
  required String sqliteName,
  required String driftName,
  required String noiseWorkerName,
}) async {
  final command = <String>[
    options.flutter,
    'build',
    'web',
    '--release',
    '--no-web-resources-cdn',
    '--no-wasm-dry-run',
    '--base-href=${options.baseHref}',
    '--dart-define=SQLITE3_WASM_URL=$sqliteName',
    '--dart-define=DRIFT_WORKER_URL=$driftName',
    '--dart-define=NOISE_BED_WORKER_URL=$noiseWorkerName',
    '--dart-define=APP_RELEASE_CHANNEL=${options.releaseChannel}',
    '--dart-define=APP_REPO_URL=${options.repoUrl}',
    '--output=${options.output}',
  ];
  if (options.crashProxyUrl.isNotEmpty) {
    command.add('--dart-define=CRASH_PROXY_URL=${options.crashProxyUrl}');
  }
  if (options.turnstileSiteKey.isNotEmpty) {
    command.add('--dart-define=TURNSTILE_SITE_KEY=${options.turnstileSiteKey}');
  }
  if (options.gitCommit.isNotEmpty) {
    command.add('--dart-define=APP_GIT_COMMIT=${options.gitCommit}');
  }
  if (options.channelSwitchUrl.isNotEmpty) {
    command.add(
      '--dart-define=APP_CHANNEL_SWITCH_URL=${options.channelSwitchUrl}',
    );
  }

  await _workerTool(repoRoot, ['app', ...command]);
}

Future<void> _workerTool(String repoRoot, List<String> args) async {
  final command = ['python3', 'tool/web/worker/worker.py', ...args];
  stdout.writeln('> ${command.join(' ')}');
  final process = await Process.start(
    command.first,
    command.sublist(1),
    workingDirectory: repoRoot,
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await process.exitCode;
  if (code != 0) {
    _fail('Web build step failed with exit code $code');
  }
}

/// Removes files the canvaskit/Chromium-only runtime never requests.
void _prune(Directory out) {
  _requireDirectory(out);

  final canvaskit = Directory(p.join(out.path, 'canvaskit'));
  if (canvaskit.existsSync()) {
    for (final entity in canvaskit.listSync(recursive: true)) {
      if (entity is! File) {
        continue;
      }
      final relative = p.relative(entity.path, from: out.path);
      final name = p.basename(entity.path);
      final shouldDelete =
          name.endsWith('.symbols') ||
          name.startsWith('skwasm') ||
          name.startsWith('wimp') ||
          relative == p.join('canvaskit', 'canvaskit.wasm') ||
          relative.startsWith(p.join('canvaskit', 'webparagraph'));
      if (shouldDelete) {
        entity.deleteSync();
      }
    }
    _deleteEmptyDirectories(canvaskit);
  }

  _deleteFile(p.join(out.path, 'flutter.js.map'));
  _deleteFile(p.join(out.path, 'flutter_service_worker.js'));

  // Remove unhashed dev noise-bed worker artifacts if copied from web/.
  _deleteFile(p.join(out.path, 'noise_bed_worker.js'));
  _deleteFile(p.join(out.path, 'noise_bed_worker.js.map'));
  _deleteFile(p.join(out.path, 'noise_bed_worker.js.deps'));

  // The build ships both SoLoud flavours. The page is cross-origin isolated
  // (web/_headers), so only the multi-threaded build is reachable.
  final soloud = Directory(
    p.join(out.path, 'assets', 'packages', 'flutter_soloud', 'web'),
  );
  if (soloud.existsSync()) {
    for (final entity in soloud.listSync()) {
      if (entity is File && _isSingleThreadedSoloud(p.basename(entity.path))) {
        entity.deleteSync();
      }
    }
  }
}

/// Flutter does not content-hash the two root files the drift worker pairs
/// with. Rename them to the names that were passed with --dart-define.
void _renameRootDatabaseAssets(
  Directory out, {
  required String sqliteName,
  required String driftName,
}) {
  _renameHashed(
    File(p.join(out.path, 'sqlite3.wasm')),
    File(p.join(out.path, sqliteName)),
  );
  _renameHashed(
    File(p.join(out.path, 'drift_worker.js')),
    File(p.join(out.path, driftName)),
  );
}

/// Renames the entrypoint to a content-hashed name and patches the build
/// config the loader reads.
///
/// Flutter 3.50 rejects `--web-content-hash` together with deferred imports
/// (deferred parts keep unhashed names). The parts are still resolved relative
/// to this script's directory, so renaming only the entrypoint is safe; the
/// parts stay `main.dart.js_N.part.js` and are revalidated by _headers and the
/// Service Worker.
String _renameMainEntrypoint(Directory out) {
  final source = File(p.join(out.path, 'main.dart.js'));
  if (!source.existsSync()) {
    _fail('missing build output: main.dart.js');
  }

  final hash = sha256
      .convert(source.readAsBytesSync())
      .toString()
      .substring(0, 8);
  final name = 'main.$hash.js';
  final destination = File(p.join(out.path, name));
  source.renameSync(destination.path);

  final bootstrap = File(p.join(out.path, 'flutter_bootstrap.js'));
  final content = bootstrap.readAsStringSync();
  final pattern = RegExp(r'"mainJsPath"\s*:\s*"main\.dart\.js"');
  if (!pattern.hasMatch(content)) {
    _fail('flutter_bootstrap.js has no mutable mainJsPath in buildConfig');
  }
  bootstrap.writeAsStringSync(
    content.replaceFirst(pattern, '"mainJsPath":"$name"'),
  );
  return name;
}

/// Seeds the support gate with the first-frame critical path.
///
/// `main.dart.js` can only be named after the build, so this runs on the
/// generated index.html. The gate in `<head>` reads `window.__ssbPreloads` and
/// only then creates the `<link rel="preload">` tags, so blocked phones never
/// download WASM/JS assets. See docs/design/web_phone_unsupported_design.md.
///
/// The same script carries `window.__ssbBuildId`, which the bootstrap compares
/// with the waiting service worker's version: a page that already runs the new
/// deployment must not show the "new version ready" banner.
void _writeIndexPreloads(
  Directory out, {
  required String mainJs,
  required String sqliteName,
  required String driftName,
}) {
  final index = File(p.join(out.path, 'index.html'));
  var html = index.readAsStringSync();

  final manifest = <Map<String, String>>[
    {'href': mainJs, 'as': 'script', 'fetchPriority': 'high'},
    {
      'href': 'canvaskit/chromium/canvaskit.js',
      'as': 'script',
      'fetchPriority': 'high',
    },
    {
      'href': 'canvaskit/chromium/canvaskit.wasm',
      'as': 'fetch',
      'fetchPriority': 'high',
    },
    {'href': sqliteName, 'as': 'fetch', 'fetchPriority': 'low'},
    {'href': driftName, 'as': 'fetch', 'fetchPriority': 'low'},
    {
      'href':
          'assets/packages/flutter_soloud/web/'
          'libflutter_soloud_plugin_mt.wasm',
      'as': 'fetch',
      'fetchPriority': 'low',
    },
  ];
  final script =
      '<script>\n'
      '  window.__ssbBuildId = "${_buildId(out)}";\n'
      '  window.__ssbPreloads = '
      '${const JsonEncoder.withIndent('  ').convert(manifest)};\n'
      '</script>';

  if (!html.contains('<!--SSB_PRELOADS-->')) {
    _fail('index.html lost the <!--SSB_PRELOADS--> marker');
  }
  html = html.replaceFirst('<!--SSB_PRELOADS-->', script);
  index.writeAsStringSync(html);
}

void _writeVersionJson(Directory out, _Options options) {
  final file = File(p.join(out.path, 'version.json'));
  var version = <String, dynamic>{};
  if (file.existsSync()) {
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is Map<String, dynamic>) {
      version = decoded;
    }
  }

  final buildId = _buildId(out);
  version['build_id'] = buildId;
  version['built_at_utc'] = DateTime.now().toUtc().toIso8601String();
  version['channel'] = options.releaseChannel;
  if (options.gitCommit.isNotEmpty) {
    version['git_commit'] = options.gitCommit;
    version['git_commit_short'] = options.gitCommit.length > 7
        ? options.gitCommit.substring(0, 7)
        : options.gitCommit;
  }
  file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(version));
}

String _buildId(Directory out) {
  final file = File(p.join(out.path, '.last_build_id'));
  if (file.existsSync()) {
    final value = file.readAsStringSync().trim();
    if (value.isNotEmpty) {
      return value;
    }
  }
  return DateTime.now().toUtc().millisecondsSinceEpoch.toString();
}

/// Renders web/sw.js with the shell precache list and the build id.
void _writeServiceWorker(
  Directory out,
  String repoRoot, {
  required String mainJs,
  required String sqliteName,
  required String driftName,
  required String noiseWorkerName,
}) {
  final template = File(p.join(repoRoot, 'web', 'sw.js')).readAsStringSync();
  final shell = _shellUrls(
    out,
    mainJs: mainJs,
    sqliteName: sqliteName,
    driftName: driftName,
    noiseWorkerName: noiseWorkerName,
  );

  final rendered = template
      .replaceAll('__SSB_BUILD_ID__', _buildId(out))
      .replaceAll(
        '__SSB_SHELL__',
        const JsonEncoder.withIndent('  ').convert(shell),
      );
  File(p.join(out.path, 'sw.js')).writeAsStringSync(rendered);
}

/// Excludes internal build metadata from Cloudflare Workers Static Assets uploads.
void _writeAssetsIgnore(Directory out) {
  File(p.join(out.path, '.assetsignore')).writeAsStringSync(
    '# Generated by tool/web/builder/bin/build_web.dart\n'
    '.last_build_id\n'
    '**/.DS_Store\n'
    '**/*.map\n',
  );
}

/// Shell resources are copied into CacheStorage during install. Voice clips and
/// other lazy assets stay in the runtime cache so the first visit does not
/// download the whole 18 MB speech library.
List<String> _shellUrls(
  Directory out, {
  required String mainJs,
  required String sqliteName,
  required String driftName,
  required String noiseWorkerName,
}) {
  final urls = <String>[
    'index.html',
    'flutter_bootstrap.js',
    'flutter.js',
    'manifest.json',
    'favicon.png',
    'version.json',
    mainJs,
    noiseWorkerName,
    'canvaskit/chromium/canvaskit.js',
    'canvaskit/chromium/canvaskit.wasm',
    sqliteName,
    driftName,
    'assets/packages/flutter_soloud/web/init_soloud.js',
    'assets/packages/flutter_soloud/web/libflutter_soloud_plugin_mt.js',
    'assets/packages/flutter_soloud/web/libflutter_soloud_plugin_mt.wasm',
    'assets/packages/flutter_soloud/web/worker.dart.js',
  ];

  void addTree(String relativeDirectory) {
    final directory = Directory(p.join(out.path, relativeDirectory));
    if (!directory.existsSync()) {
      return;
    }
    for (final file in directory.listSync(recursive: true).whereType<File>()) {
      urls.add(p.posix.joinAll(p.split(p.relative(file.path, from: out.path))));
    }
  }

  addTree(p.join('assets', 'fonts'));
  addTree(p.join('assets', 'shaders'));
  addTree(p.join('assets', 'assets', 'logo'));
  addTree(p.join('assets', 'assets', 'callsign'));
  addTree(p.join('assets', 'packages', 'cupertino_icons'));
  addTree(p.join('assets', 'packages', 'material_ui'));
  addTree('icons');

  final assets = Directory(p.join(out.path, 'assets'));
  if (assets.existsSync()) {
    for (final file in assets.listSync().whereType<File>()) {
      final name = p.basename(file.path);
      if (name.startsWith('AssetManifest') || name.startsWith('FontManifest')) {
        urls.add(p.posix.join('assets', name));
      }
    }
  }

  // Per-language CJK fonts are loaded on demand by the active locale. Putting
  // all of them in the shell would download every language on the first visit.
  urls.removeWhere((url) => url.startsWith('assets/fonts/noto/'));

  return urls.toSet().toList()..sort();
}

/// Injects the deployment Turnstile site key into the isolated registration
/// shell. The page stays fail-closed (disabled) when no key is configured.
void _applyTurnstileSiteKey(Directory out, String siteKey) {
  final file = File(p.join(out.path, 'leaderboard_register.html'));
  if (!file.existsSync() || siteKey.isEmpty) {
    return;
  }
  final html = file.readAsStringSync();
  file.writeAsStringSync(html.replaceAll('__LB_TURNSTILE_SITE_KEY__', siteKey));
}

void _validate(
  Directory out, {
  required String mainJs,
  required String sqliteName,
  required String driftName,
  required String noiseWorkerName,
}) {
  void requireFile(String relative) {
    if (!File(p.join(out.path, relative)).existsSync()) {
      _fail('missing build output: $relative');
    }
  }

  void requireAbsent(String relative) {
    if (File(p.join(out.path, relative)).existsSync() ||
        Directory(p.join(out.path, relative)).existsSync()) {
      _fail('file should have been pruned: $relative');
    }
  }

  requireFile('index.html');
  requireFile('flutter_bootstrap.js');
  requireFile('version.json');
  requireFile('sw.js');
  requireFile('_headers');
  requireFile('.assetsignore');
  requireFile(mainJs);
  requireFile(sqliteName);
  requireFile(driftName);
  requireFile('assets/AssetManifest.bin');
  requireFile('assets/assets/voice/Global/Common/CQ.mp3');
  requireFile(noiseWorkerName);
  requireFile('assets/voice_packs/manifest.json');
  requireFile('assets/fonts/noto/NotoSansSC-ja-Regular-sub.otf');
  requireFile('assets/fonts/noto/NotoSansSC-zhHans-Regular-sub.otf');
  requireFile('assets/fonts/noto/NotoSansSC-zhHant-Regular-sub.otf');
  requireFile('assets/packages/flutter_soloud/web/init_soloud.js');
  requireFile(
    'assets/packages/flutter_soloud/web/libflutter_soloud_plugin_mt.js',
  );
  requireFile(
    'assets/packages/flutter_soloud/web/libflutter_soloud_plugin_mt.wasm',
  );
  requireFile('assets/packages/flutter_soloud/web/worker.dart.js');

  requireAbsent('main.dart.js');
  requireAbsent('flutter_service_worker.js');
  requireAbsent('flutter.js.map');
  requireAbsent('sqlite3.wasm');
  requireAbsent('drift_worker.js');
  requireAbsent('noise_bed_worker.js');
  requireAbsent('noise_bed_worker.js.map');
  requireAbsent('noise_bed_worker.js.deps');
  requireAbsent('canvaskit/canvaskit.wasm');
  requireAbsent('canvaskit/skwasm.wasm');
  requireAbsent('canvaskit/wimp.wasm');
  requireAbsent('canvaskit/webparagraph');
  requireAbsent(
    'assets/packages/flutter_soloud/web/libflutter_soloud_plugin.js',
  );
  requireAbsent(
    'assets/packages/flutter_soloud/web/libflutter_soloud_plugin.wasm',
  );

  final voiceDirectory = Directory(
    p.join(out.path, 'assets', 'assets', 'voice'),
  );
  if (!voiceDirectory.existsSync()) {
    _fail('missing build output: assets/assets/voice');
  }
  final wavLeftovers = voiceDirectory
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.toLowerCase().endsWith('.wav'))
      .toList();
  if (wavLeftovers.isNotEmpty) {
    _fail('WAV voice assets are still bundled: ${wavLeftovers.first.path}');
  }

  final index = File(p.join(out.path, 'index.html')).readAsStringSync();
  if (!index.contains('id="ssb-loader"')) {
    _fail('index.html lost the inline loader');
  }
  if (!index.contains('window.__ssbPreloads')) {
    _fail('index.html lost the preload manifest');
  }
  for (final asset in <String>[mainJs, sqliteName, driftName]) {
    if (!index.contains(asset)) {
      _fail('index.html preload manifest is missing $asset');
    }
  }
  if (RegExp(r'<link\s+rel="preload"\s+href=').hasMatch(index)) {
    _fail('index.html must not contain static <link rel="preload"> tags');
  }
  if (index.contains('<script src="flutter_bootstrap.js"')) {
    _fail('index.html must inject flutter_bootstrap.js dynamically');
  }
  if (index.contains(
    '<script src="assets/packages/flutter_soloud/web/init_soloud.js"',
  )) {
    _fail('index.html must inject init_soloud.js dynamically');
  }
  if (index.contains('main.dart.js')) {
    _fail('index.html still references the unhashed entrypoint');
  }

  final bootstrap = File(p.join(out.path, 'flutter_bootstrap.js'))
      .readAsStringSync();
  if (!bootstrap.contains('"mainJsPath":"$mainJs"')) {
    _fail('flutter_bootstrap.js still points at the unhashed entrypoint');
  }

  final partFiles = out
      .listSync()
      .whereType<File>()
      .map((file) => p.basename(file.path))
      .where((name) => RegExp(r'^main\.dart\.js_\d+\.part\.js$').hasMatch(name))
      .toList();
  if (partFiles.isEmpty) {
    _fail(
      'no deferred part files: the settings/reference imports are not deferred',
    );
  }

  final serviceWorker = File(p.join(out.path, 'sw.js')).readAsStringSync();
  if (serviceWorker.contains('__SSB_')) {
    _fail('sw.js still contains build placeholders');
  }
  final shellStart = serviceWorker.indexOf('const SHELL = ');
  final shellEnd = serviceWorker.indexOf('];', shellStart);
  if (shellStart < 0 || shellEnd < 0) {
    _fail('sw.js has no rendered SHELL list');
  }
  final shellJson = serviceWorker.substring(
    shellStart + 'const SHELL = '.length,
    shellEnd + 1,
  );
  final shell = (jsonDecode(shellJson) as List<dynamic>).cast<String>();
  if (shell.any((url) => url.contains('voice'))) {
    _fail('sw.js must not precache the voice library');
  }
  if (!shell.contains(noiseWorkerName)) {
    _fail('sw.js shell list must precache $noiseWorkerName');
  }
  if (!shell.contains('index.html')) {
    _fail('sw.js shell list has no index.html');
  }
  for (final part in partFiles) {
    if (shell.contains(part)) {
      _fail('sw.js must not precache the deferred part $part');
    }
  }
  if (shell.any((url) => url.contains('fonts/noto'))) {
    _fail('sw.js must not precache every per-language CJK font');
  }

  final packManifestFile = File(
    p.join(out.path, 'assets', 'voice_packs', 'manifest.json'),
  );
  final packManifest = jsonDecode(packManifestFile.readAsStringSync());
  if (packManifest is! Map<String, dynamic> ||
      packManifest['version'] != 1 ||
      packManifest['packs'] is! Map<String, dynamic>) {
    _fail('assets/voice_packs/manifest.json is malformed');
  }
  final packs = packManifest['packs'] as Map<String, dynamic>;
  for (final entry in packs.entries) {
    final pack = entry.value as Map<String, dynamic>;
    final file = pack['file'] as String;
    final size = pack['size'] as num;
    final packFile = File(p.join(out.path, 'assets', 'voice_packs', file));
    if (!packFile.existsSync()) {
      _fail('voice pack missing: ${packFile.path}');
    }
    if (packFile.lengthSync() != size.toInt()) {
      _fail('voice pack size mismatch: $file');
    }
    final expectedHash = file.split('.').length >= 2
        ? file.split('.')[file.split('.').length - 2]
        : '';
    final actualHash = sha256
        .convert(packFile.readAsBytesSync())
        .toString()
        .substring(0, 8);
    if (expectedHash != actualHash) {
      _fail('voice pack content hash mismatch: $file');
    }
    final entries = pack['entries'];
    if (entries is! Map<String, dynamic> || entries.isEmpty) {
      _fail('voice pack has no entries: $file');
    }
    for (final clip in entries.entries) {
      final range = clip.value;
      if (range is! List || range.length != 2) {
        _fail('voice pack entry is not [offset, length]: $file/${clip.key}');
      }
      final offset = (range[0] as num).toInt();
      final length = (range[1] as num).toInt();
      if (offset < 0 || length <= 0 || offset + length > size) {
        _fail('voice pack entry out of range: $file/${clip.key}');
      }
    }
  }

  final version = jsonDecode(
    File(p.join(out.path, 'version.json')).readAsStringSync(),
  );
  if (version is! Map<String, dynamic> || version['build_id'] is! String) {
    _fail('version.json has no build_id');
  }
  final buildId = version['build_id'] as String;

  // The banner decision compares index.html with the waiting worker, so the
  // three copies of the build id must be written from the same source.
  final pageBuildId = RegExp(r'window\.__ssbBuildId = "([^"]+)"')
      .firstMatch(index)
      ?.group(1);
  if (pageBuildId == null) {
    _fail('index.html has no window.__ssbBuildId');
  }
  if (pageBuildId != buildId) {
    _fail(
      'index.html build id $pageBuildId does not match '
      'version.json build_id $buildId',
    );
  }
  final workerVersion = RegExp("const VERSION = '([^']+)'")
      .firstMatch(serviceWorker)
      ?.group(1);
  if (workerVersion == null) {
    _fail('sw.js has no VERSION constant');
  }
  if (workerVersion != buildId) {
    _fail(
      'sw.js VERSION $workerVersion does not match '
      'version.json build_id $buildId',
    );
  }

  final headers = File(p.join(out.path, '_headers')).readAsStringSync();
  if (!headers.contains('Cross-Origin-Opener-Policy: same-origin') ||
      !headers.contains('Cross-Origin-Embedder-Policy: credentialless')) {
    _fail(
      '_headers must set COOP: same-origin and COEP: credentialless '
      '(required for SharedArrayBuffer + Turnstile compatibility)',
    );
  }
}

void _printSummary(Directory out) {
  var total = 0;
  var canvaskit = 0;
  var assets = 0;
  var voice = 0;
  var js = 0;

  for (final file in out.listSync(recursive: true).whereType<File>()) {
    final length = file.lengthSync();
    total += length;
    final relative = p.relative(file.path, from: out.path);
    if (relative.startsWith('canvaskit')) {
      canvaskit += length;
    } else if (relative.startsWith(p.join('assets', 'assets', 'voice'))) {
      voice += length;
    } else if (relative.startsWith('assets')) {
      assets += length;
    } else if (relative.endsWith('.js')) {
      js += length;
    }
  }

  stdout
    ..writeln()
    ..writeln('Web bundle: ${_mb(total)} total')
    ..writeln('  canvaskit/:    ${_mb(canvaskit)}')
    ..writeln('  assets/:       ${_mb(assets)}')
    ..writeln('  voice/:        ${_mb(voice)}')
    ..writeln('  root .js:      ${_mb(js)}')
    ..writeln('  sw.js + version.json + index.html are ready.');
}

String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';

bool _isSingleThreadedSoloud(String name) {
  return name == 'libflutter_soloud_plugin.js' ||
      name == 'libflutter_soloud_plugin.wasm' ||
      RegExp(r'^libflutter_soloud_plugin\.[0-9a-f]{8}\.(js|wasm)$')
          .hasMatch(name);
}

void _renameHashed(File source, File destination) {
  if (!source.existsSync()) {
    _fail('missing build output: ${source.path}');
  }
  if (destination.existsSync() && destination.path != source.path) {
    destination.deleteSync();
  }
  source.renameSync(destination.path);
}

void _deleteFile(String path) {
  final file = File(path);
  if (file.existsSync()) {
    file.deleteSync();
  }
}

void _deleteEmptyDirectories(Directory directory) {
  directory.listSync().whereType<Directory>().forEach(_deleteEmptyDirectories);
  if (directory.path != directory.parent.path && directory.listSync().isEmpty) {
    directory.deleteSync();
  }
}

void _requireDirectory(Directory directory) {
  if (!directory.existsSync()) {
    _fail('build output directory does not exist: ${directory.path}');
  }
}

void _checkLoaderLogo(String repoRoot, String htmlPath) {
  try {
    checkLoaderLogoHtmlFile(repoRoot, htmlPath);
  } on LoaderLogoException catch (error) {
    _fail(error.message);
  }
}

Never _fail(String message) {
  stderr.writeln('error: $message');
  exit(1);
}
