import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/preflight/errors.dart';
import 'package:ssb_ci/src/preflight/runner.dart';

/// Entry point for the local preflight checks.
///
/// `--fast` runs formatter, analyzer, static checks and optional linters for
/// the changed paths. `--pr` runs the same checks with the base-ref gates and
/// adds a local coverage gate for the PR diff and new files
/// (docs/design/ci_preflight_and_static_analysis_hardening_design.md §3).
Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addFlag(
      'fast',
      negatable: false,
      help: 'Run the fast local preflight checks.',
    )
    ..addFlag(
      'pr',
      negatable: false,
      help: 'Run the fast checks plus the local PR coverage gate.',
    )
    ..addFlag(
      'staged',
      negatable: false,
      help: 'With --fast: only check staged changes.',
    )
    ..addFlag(
      'all-tests',
      negatable: false,
      help: 'With --pr: run the full test suite for coverage.',
    )
    ..addOption(
      'base-ref',
      help:
          'With --pr: base branch or commit (inferred from origin if omitted).',
    )
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.');

  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (error) {
    stderr.writeln('preflight: ${error.message}');
    _printUsage(parser);
    exit(64);
  }
  final fast = args['fast'] as bool;
  final pr = args['pr'] as bool;
  final staged = args['staged'] as bool;
  final allTests = args['all-tests'] as bool;
  if (fast == pr) {
    stderr.writeln('preflight: pass exactly one of --fast or --pr.');
    _printUsage(parser);
    exit(64);
  }
  if (staged && pr) {
    stderr.writeln('preflight: --staged is only valid with --fast.');
    _printUsage(parser);
    exit(64);
  }
  if (allTests && !pr) {
    stderr.writeln('preflight: --all-tests is only valid with --pr.');
    _printUsage(parser);
    exit(64);
  }
  final repoRoot = p.normalize(p.absolute(args['repo'] as String));
  final runner = PreflightRunner(repoRoot: repoRoot);
  try {
    final code = await runner.run(
      PreflightOptions(
        repoRoot: repoRoot,
        fast: fast,
        pr: pr,
        staged: staged,
        allTests: allTests,
        baseRef: args['base-ref'] as String?,
      ),
    );
    exit(code);
  } on PreflightException catch (error) {
    stderr.writeln('preflight: ${error.message}');
    exit(1);
  } on Object catch (error) {
    stderr.writeln('preflight: $error');
    exit(1);
  }
}

void _printUsage(ArgParser parser) {
  stdout.writeln('''
Usage: dart run bin/preflight.dart --fast [--staged] [--repo <path>]
       dart run bin/preflight.dart --pr [--base-ref <ref>] [--all-tests] [--repo <path>]

${parser.usage}''');
}
