import 'package:ssb_ci/src/gate.dart';

/// Ordered stages recorded by the static-analysis composite action.
///
/// The order matches the step order in
/// `.github/actions/run-static-analysis/action.yml` and is used for both the
/// finalizer's presence checks and the rendered PR comment table.
const List<String> staticGateStages = <String>[
  'format',
  'analyze',
  'independent-packages',
  'actionlint',
  'tool-tests',
  'static-checks',
  'fix-regression-test',
  'cloudflare',
  'ruff',
  'python-tests',
];

/// Maps every static-analysis stage to the GitHub step that records it.
const Map<String, List<String>> staticGateStageSteps = <String, List<String>>{
  'format': <String>['format'],
  'analyze': <String>['analyze'],
  'independent-packages': <String>['independent-packages'],
  'actionlint': <String>['actionlint'],
  'tool-tests': <String>['tool-tests'],
  'static-checks': <String>['static-checks'],
  'fix-regression-test': <String>['fix-regression-test'],
  'cloudflare': <String>['cloudflare'],
  'ruff': <String>['ruff'],
  'python-tests': <String>['python-tests'],
};

/// Aggregates the static-analysis stage records and verifies them against the
/// real step outcomes, so a skipped or missing step can never read as green.
class StaticGateFinalizer {
  const new({
    required this.state,
    required this.stepOutcomes,
    required this.eventName,
    required this.prTitle,
  });

  final GateState state;
  final Map<String, String> stepOutcomes;
  final String eventName;
  final String prTitle;

  bool get isPullRequest => eventName == 'pull_request';

  bool get isFixPullRequest => isPullRequest && prTitle.startsWith('fix');

  /// Required status for [stage] in the current event context.
  String expectedStatusFor(String stage) {
    if (stage == 'fix-regression-test' && !isFixPullRequest) {
      return 'not_applicable';
    }
    return 'pass';
  }

  /// Every reason the `Static Analysis` job must fail; empty means all stages
  /// passed.
  List<String> blockers() {
    final blockers = <String>[];
    if (isPullRequest) {
      final outcome = stepOutcomes['base-fetch'];
      if (outcome == null || outcome.isEmpty) {
        blockers.add('Missing step outcome for `base-fetch`');
      } else if (outcome == 'cancelled') {
        blockers.add('Step `base-fetch` was cancelled');
      } else if (outcome == 'failure') {
        blockers.add('Step `base-fetch` outcome was failure');
      } else if (outcome != 'success') {
        blockers.add('Step `base-fetch` outcome was `$outcome`');
      }
    }

    for (final stage in staticGateStages) {
      final record = state[stage];
      if (record == null) {
        blockers.add('Missing result for required stage `$stage`');
        continue;
      }
      if (expectedStatusFor(stage) == 'not_applicable') {
        if (!record.isNotApplicable) {
          blockers.add(
            'Stage `$stage` is not applicable here but reported '
            '`${record.status}`: ${record.detail}',
          );
        }
        continue;
      }
      if (!record.isPass) {
        blockers.add(
          'Stage `$stage` ${record.status}: '
          '${record.detail.isEmpty ? 'no details' : record.detail}',
        );
      }
    }

    for (final stage in staticGateStages) {
      final record = state[stage];
      if (record == null) {
        continue;
      }
      for (final step in staticGateStageSteps[stage] ?? const <String>[]) {
        final outcome = stepOutcomes[step];
        if (outcome == null || outcome.isEmpty) {
          if (expectedStatusFor(stage) != 'not_applicable') {
            blockers.add('Missing step outcome for `$step`');
          }
          continue;
        }
        if (outcome == 'cancelled') {
          blockers.add('Step `$step` was cancelled');
          continue;
        }
        if (outcome == 'failure') {
          blockers.add('Step `$step` outcome was failure');
          continue;
        }
        if (record.isPass && outcome != 'success') {
          blockers.add(
            'Stage `$stage` reported pass, but step `$step` outcome was '
            '`$outcome`',
          );
          continue;
        }
        if (record.isNotApplicable && outcome == 'failure') {
          blockers.add(
            'Step `$step` failed although its stage is inapplicable',
          );
        }
      }
    }
    return blockers;
  }
}

/// Extracts the files `dart format --output=none --set-exit-if-changed` reports
/// as changed.
List<String> parseFormatChangedFiles(String logContent) {
  final files = <String>{};
  for (final raw in logContent.split('\n')) {
    final line = raw.trimRight();
    if (!line.startsWith('Changed ')) {
      continue;
    }
    final path = line.substring('Changed '.length).trim();
    if (path.isNotEmpty) {
      files.add(path);
    }
  }
  return files.toList(growable: false);
}

/// Renders the sticky PR comment and job summary for the static-analysis gate.
String renderStaticGateComment({
  required StaticGateFinalizer finalizer,
  required List<String> blockers,
  required List<String> formatChangedFiles,
  required List<String> failedPackages,
  String? qualitySummary,
  String? commitSha,
  String? runUrl,
}) {
  final buffer = StringBuffer()
    ..writeln('<!-- ssb-runner-static-analysis-report -->')
    ..writeln('## Static analysis')
    ..writeln();
  if (commitSha != null && commitSha.isNotEmpty) {
    buffer
      ..writeln('**Commit:** `$commitSha`')
      ..writeln();
  }
  if (runUrl != null && runUrl.isNotEmpty) {
    buffer
      ..writeln('**Run:** $runUrl')
      ..writeln();
  }
  buffer
    ..writeln('| Stage | Result | Details |')
    ..writeln('| :--- | :--- | :--- |');
  for (final stage in staticGateStages) {
    final record = finalizer.state[stage];
    if (record == null) {
      buffer.writeln('| `$stage` | **missing** | no result recorded |');
      continue;
    }
    final detail = record.detail.replaceAll('|', r'\|');
    buffer.writeln(
      '| `$stage` | ${record.status} | ${detail.isEmpty ? '–' : detail} |',
    );
  }

  if (formatChangedFiles.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('### Formatting drift')
      ..writeln();
    for (final path in formatChangedFiles) {
      buffer.writeln('- `$path`');
    }
  }
  if (failedPackages.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('### Failed independent Dart packages')
      ..writeln();
    for (final package in failedPackages) {
      buffer.writeln('- `$package`');
    }
  }

  if (blockers.isEmpty) {
    buffer
      ..writeln()
      ..writeln('All static analysis stages passed.');
  } else {
    buffer
      ..writeln()
      ..writeln('### Blocking failures')
      ..writeln();
    for (final blocker in blockers) {
      buffer.writeln('- $blocker');
    }
  }

  final summary = _stripQualitySummary(qualitySummary);
  if (summary == null) {
    buffer
      ..writeln()
      ..writeln(
        'Quality report unavailable: `static_checks.dart` did not produce '
        '`quality/report/summary.md`; see the job log.',
      );
  } else {
    buffer
      ..writeln()
      ..writeln('---')
      ..writeln()
      ..writeln(summary);
  }
  return buffer.toString();
}

String? _stripQualitySummary(String? markdown) {
  if (markdown == null) {
    return null;
  }
  final lines = markdown
      .split('\n')
      .where(
        (line) => line.trim() != '<!-- ssb-runner-static-analysis-report -->',
      )
      .toList();
  final stripped = lines.join('\n').trim();
  return stripped.isEmpty ? null : stripped;
}
