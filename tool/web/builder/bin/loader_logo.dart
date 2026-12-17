// Regenerates and validates the inline loader icon in web/index.html.
//
// Usage (from tool/web/builder):
//   dart run bin/loader_logo.dart --write
//   dart run bin/loader_logo.dart --check
//   dart run bin/loader_logo.dart --check --html=/absolute/path/index.html

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_web_builder/loader_logo.dart';

const String _usage =
    'Usage: dart run bin/loader_logo.dart '
    '(--write | --check [--html=/absolute/path/index.html])';

void main(List<String> args) {
  try {
    final options = _Options.parse(args);
    final repoRoot = _resolveRepoRoot();
    if (options.write) {
      final result = writeLoaderLogoSource(repoRoot);
      final validation = result.validation;
      if (result.changed) {
        stdout.writeln('Wrote loader logo to ${validation.targetPath}');
      } else {
        stdout.writeln(
          'Loader logo already up to date in ${validation.targetPath}',
        );
      }
      _printValidation(validation);
      return;
    }

    final targetPath =
        options.htmlPath ?? p.join(repoRoot, 'web', 'index.html');
    final validation = checkLoaderLogoHtmlFile(repoRoot, targetPath);
    _printValidation(validation);
  } on _UsageException catch (error) {
    stderr
      ..writeln('error: ${error.message}')
      ..writeln(_usage);
    exit(1);
  } on LoaderLogoException catch (error) {
    stderr.writeln('error: ${error.message}');
    exit(1);
  }
}

void _printValidation(LoaderLogoValidation validation) {
  stdout
    ..writeln('Validated loader logo in ${validation.targetPath}')
    ..writeln('Source sha256: ${validation.sourceSha256}')
    ..writeln('Embedded PNG: ${validation.embeddedPngByteLength} bytes');
}

class _Options {
  const new({required this.write, required this.htmlPath});

  factory parse(List<String> args) {
    var write = false;
    var check = false;
    String? htmlPath;
    for (final arg in args) {
      if (arg == '--write') {
        write = true;
      } else if (arg == '--check') {
        check = true;
      } else if (arg.startsWith('--html=')) {
        if (htmlPath != null) {
          throw const _UsageException('--html may only be specified once');
        }
        htmlPath = arg.substring('--html='.length);
        if (htmlPath.isEmpty) {
          throw const _UsageException('--html requires an absolute path');
        }
      } else if (arg == '--help' || arg == '-h') {
        stdout.writeln(_usage);
        exit(0);
      } else {
        throw _UsageException('unknown argument: $arg');
      }
    }
    if (write == check) {
      throw const _UsageException('specify exactly one of --write or --check');
    }
    if (htmlPath != null) {
      if (!check) {
        throw const _UsageException('--html can only be used with --check');
      }
      if (!p.isAbsolute(htmlPath)) {
        throw _UsageException('--html requires an absolute path: $htmlPath');
      }
    }
    return _Options(write: write, htmlPath: htmlPath);
  }

  final bool write;
  final String? htmlPath;
}

String _resolveRepoRoot() {
  final root = p.normalize(p.absolute('../../..'));
  final pubspec = File(p.join(root, 'pubspec.yaml'));
  final index = File(p.join(root, 'web', 'index.html'));
  if (!pubspec.existsSync() || !index.existsSync()) {
    throw _UsageException(
      'could not locate the ssb_runner repository root at $root; '
      'run this command from tool/web/builder',
    );
  }
  final pubspecText = pubspec.readAsStringSync();
  if (!RegExp(
    r'^name:\s*ssb_runner\s*$',
    multiLine: true,
  ).hasMatch(pubspecText)) {
    throw _UsageException('$root is not an ssb_runner checkout');
  }
  return root;
}

class _UsageException implements Exception {
  const new(this.message);

  final String message;
}
