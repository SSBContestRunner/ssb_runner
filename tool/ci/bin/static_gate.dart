import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/gate.dart';
import 'package:ssb_ci/src/static/static_gate.dart';

/// Entry point for the `Static Analysis` finalizer.
///
/// Reads the stage TSV recorded by the composite action, verifies it against
/// the real step outcomes, writes the sticky PR comment body and exits non-zero
/// when any stage is missing or failed.
void main(List<String> arguments) {
  final parser = ArgParser()
    ..addOption('repo', defaultsTo: '.', help: 'Repository root.')
    ..addOption('state', help: 'Stage results TSV file.')
    ..addOption('step-outcomes', help: 'Step outcomes TSV file.')
    ..addOption('event-name', defaultsTo: '', help: 'GitHub event name.')
    ..addOption('pr-title', defaultsTo: '', help: 'Pull request title.')
    ..addOption('format-log', help: 'Captured dart format output.')
    ..addOption(
      'independent-packages-failed',
      help: 'File listing failed independent packages, one per line.',
    )
    ..addOption(
      'quality-summary',
      defaultsTo: 'quality/report/summary.md',
      help: 'High-level quality report summary.',
    )
    ..addOption(
      'comment-output',
      defaultsTo: 'quality/report/static-gate-comment.md',
      help: 'Sticky PR comment body written by this finalizer.',
    )
    ..addOption('commit', help: 'Commit SHA shown in the comment.')
    ..addOption('run-url', help: 'Run URL shown in the comment.');

  final args = parser.parse(arguments);
  final repoRoot = p.normalize(p.absolute(args['repo'] as String));
  final statePath = args['state'] as String? ?? '';
  final stateFile = File(_resolve(repoRoot, statePath));
  final state = stateFile.existsSync()
      ? GateState.parse(stateFile.readAsStringSync())
      : const GateState(<String, GateStageResult>{});
  final outcomesPath = args['step-outcomes'] as String?;
  final outcomes = outcomesPath == null || outcomesPath.isEmpty
      ? const <String, String>{}
      : parseStepOutcomes(_resolve(repoRoot, outcomesPath));
  final finalizer = StaticGateFinalizer(
    state: state,
    stepOutcomes: outcomes,
    eventName: args['event-name'] as String? ?? '',
    prTitle: args['pr-title'] as String? ?? '',
  );
  final blockers = finalizer.blockers();
  final formatLogPath = args['format-log'] as String?;
  final formatLog = formatLogPath == null || formatLogPath.isEmpty
      ? ''
      : _readIfExists(_resolve(repoRoot, formatLogPath)) ?? '';
  final failedPackagesPath = args['independent-packages-failed'] as String?;
  final failedPackages =
      failedPackagesPath == null || failedPackagesPath.isEmpty
      ? const <String>[]
      : _readLines(_resolve(repoRoot, failedPackagesPath));
  final qualitySummary = _readIfExists(
    _resolve(repoRoot, args['quality-summary'] as String),
  );
  final comment = renderStaticGateComment(
    finalizer: finalizer,
    blockers: blockers,
    formatChangedFiles: parseFormatChangedFiles(formatLog),
    failedPackages: failedPackages,
    qualitySummary: qualitySummary,
    commitSha: args['commit'] as String?,
    runUrl: args['run-url'] as String?,
  );
  final commentPath = _resolve(repoRoot, args['comment-output'] as String);
  final commentFile = File(commentPath);
  commentFile.parent.createSync(recursive: true);
  commentFile.writeAsStringSync(comment);

  stdout.writeln(comment);
  final stepSummary = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (stepSummary != null && stepSummary.isNotEmpty) {
    File(stepSummary).writeAsStringSync('\n$comment', mode: FileMode.append);
  }
  if (blockers.isNotEmpty) {
    stderr.writeln('Static analysis gate blocked: ${blockers.join('; ')}');
    exit(1);
  }
}

String _resolve(String repoRoot, String path) =>
    p.isAbsolute(path) ? path : p.join(repoRoot, path);

String? _readIfExists(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    return null;
  }
  return file.readAsStringSync();
}

List<String> _readLines(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    return const <String>[];
  }
  return <String>[
    for (final line in file.readAsLinesSync())
      if (line.trim().isNotEmpty) line.trim(),
  ];
}
