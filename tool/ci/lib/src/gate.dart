import 'dart:convert';
import 'dart:io';

/// Individual stage result recorded by the coverage gate action.
class GateStageResult {
  const new({required this.stage, required this.status, required this.detail});

  final String stage;
  final String status;
  final String detail;

  bool get isPass => status == 'pass';
  bool get isNotApplicable => status == 'not_applicable';
  bool get isBlocking => !isPass && !isNotApplicable;

  Map<String, Object?> toJson() => <String, Object?>{
    'stage': stage,
    'status': status,
    'detail': detail,
  };
}

/// Parsed stage records keyed by stage name.
class GateState {
  const new(this.stages);

  factory parse(String content) {
    final stages = <String, GateStageResult>{};
    for (final raw in content.split('\n')) {
      if (raw.trim().isEmpty) {
        continue;
      }
      final parts = raw.split('\t');
      if (parts.length < 2) {
        continue;
      }
      final stage = parts[0].trim();
      final status = parts[1].trim();
      final detail = parts.length > 2 ? parts.sublist(2).join(' ').trim() : '';
      if (stage.isEmpty || status.isEmpty) {
        continue;
      }
      stages[stage] = GateStageResult(
        stage: stage,
        status: status,
        detail: detail,
      );
    }
    return GateState(stages);
  }

  static const List<String> alwaysRequiredStages = <String>[
    'base-reference',
    'native-prepare',
    'full-suite',
    'duration-gate',
    'coverage-analysis',
    'changed-tests',
  ];

  final Map<String, GateStageResult> stages;

  GateStageResult? operator [](String stage) => stages[stage];
}

/// Runs a final consistency check over recorded stages and step outcomes.
class GateFinalizer {
  const new({
    required this.state,
    required this.stepOutcomes,
    required this.eventName,
    required this.publishReports,
    required this.prCommentRequired,
  });

  final GateState state;
  final Map<String, String> stepOutcomes;
  final String eventName;
  final bool publishReports;
  final bool prCommentRequired;

  static const Map<String, List<String>> stageSteps = <String, List<String>>{
    'base-reference': <String>['base-reference'],
    'native-prepare': <String>['native-build', 'native-verify'],
    'full-suite': <String>['full-suite'],
    'duration-gate': <String>['duration-gate'],
    'coverage-analysis': <String>['coverage-analysis'],
    'changed-tests': <String>['changed-tests'],
    'artifact-publish': <String>['artifact-upload'],
    'pr-comment': <String>['pr-comment'],
  };

  bool get isPullRequest => eventName == 'pull_request';

  List<String> get requiredStages => <String>[
    ...GateState.alwaysRequiredStages,
    if (publishReports) 'artifact-publish',
    if (publishReports && isPullRequest && prCommentRequired) 'pr-comment',
  ];

  String expectedStatusFor(String stage) {
    switch (stage) {
      case 'base-reference':
      case 'changed-tests':
        return isPullRequest ? 'pass' : 'not_applicable';
      case 'artifact-publish':
        return publishReports ? 'pass' : 'not_applicable';
      case 'pr-comment':
        return publishReports && isPullRequest && prCommentRequired
            ? 'pass'
            : 'not_applicable';
      default:
        return 'pass';
    }
  }

  /// All reasons the job must fail; empty means every required check passed.
  List<String> blockers() => collectGateBlockers(
    state: state,
    requiredStages: requiredStages,
    stageSteps: stageSteps,
    stepOutcomes: stepOutcomes,
    expectedStatusFor: expectedStatusFor,
  );
}

/// Validates [requiredStages] against recorded [state] and [stepOutcomes].
List<String> collectGateBlockers({
  required GateState state,
  required Iterable<String> requiredStages,
  required Map<String, List<String>> stageSteps,
  required Map<String, String> stepOutcomes,
  required String Function(String stage) expectedStatusFor,
}) {
  final stages = requiredStages.toList(growable: false);
  final blockers = <String>[];
  _collectStageRecordBlockers(
    blockers: blockers,
    state: state,
    stages: stages,
    expectedStatusFor: expectedStatusFor,
  );
  _collectStepOutcomeBlockers(
    blockers: blockers,
    state: state,
    stages: stages,
    stageSteps: stageSteps,
    stepOutcomes: stepOutcomes,
    expectedStatusFor: expectedStatusFor,
  );
  return blockers;
}

void _collectStageRecordBlockers({
  required List<String> blockers,
  required GateState state,
  required List<String> stages,
  required String Function(String stage) expectedStatusFor,
}) {
  for (final stage in stages) {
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
}

void _collectStepOutcomeBlockers({
  required List<String> blockers,
  required GateState state,
  required List<String> stages,
  required Map<String, List<String>> stageSteps,
  required Map<String, String> stepOutcomes,
  required String Function(String stage) expectedStatusFor,
}) {
  for (final stage in stages) {
    final record = state[stage];
    if (record == null) {
      continue;
    }
    final expectedStatus = expectedStatusFor(stage);
    for (final step in stageSteps[stage] ?? const <String>[]) {
      final blocker = _stepOutcomeBlocker(
        stage: stage,
        record: record,
        step: step,
        outcome: stepOutcomes[step],
        expectedStatus: expectedStatus,
      );
      if (blocker != null) {
        blockers.add(blocker);
      }
    }
  }
}

String? _stepOutcomeBlocker({
  required String stage,
  required GateStageResult record,
  required String step,
  required String? outcome,
  required String expectedStatus,
}) {
  if (outcome == null || outcome.isEmpty) {
    return expectedStatus == 'not_applicable'
        ? null
        : 'Missing step outcome for `$step`';
  }
  if (outcome == 'cancelled') {
    return 'Step `$step` was cancelled';
  }
  if (outcome == 'failure') {
    return 'Step `$step` outcome was failure';
  }
  if (record.isPass && outcome != 'success') {
    return 'Stage `$stage` reported pass, but step `$step` outcome was '
        '`$outcome`';
  }
  return null;
}

/// Reads optional tab-separated step outcomes (`step<TAB>outcome`).
Map<String, String> parseStepOutcomes(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    return const <String, String>{};
  }
  final outcomes = <String, String>{};
  for (final line in file.readAsLinesSync()) {
    final parts = line.split('\t');
    if (parts.length < 2) {
      continue;
    }
    final key = parts[0].trim();
    final value = parts[1].trim();
    if (key.isNotEmpty) {
      outcomes[key] = value;
    }
  }
  return outcomes;
}

/// Renders the final stage table and blocker list.
String renderGateSummary({
  required GateFinalizer finalizer,
  required List<String> blockers,
  String? commitSha,
  String? runUrl,
  String? artifactName,
  String? reportStatus,
}) {
  final buffer = StringBuffer()
    ..writeln('## Coverage gate result')
    ..writeln();
  if (commitSha != null && commitSha.isNotEmpty) {
    buffer.writeln('**Commit:** `$commitSha`');
  }
  if (reportStatus != null && reportStatus.isNotEmpty) {
    buffer.writeln('**Report status:** `$reportStatus`');
  }
  if (runUrl != null && runUrl.isNotEmpty) {
    buffer.writeln('**Run:** $runUrl');
  }
  buffer
    ..writeln()
    ..writeln('| Stage | Result | Details |')
    ..writeln('| :--- | :--- | :--- |');
  final ordered = <String>[
    ...GateState.alwaysRequiredStages,
    if (finalizer.requiredStages.contains('artifact-publish'))
      'artifact-publish',
    if (finalizer.requiredStages.contains('pr-comment')) 'pr-comment',
  ];
  for (final stage in ordered) {
    final record = finalizer.state[stage];
    if (record == null) {
      buffer.writeln('| `$stage` | **missing** | no result recorded |');
      continue;
    }
    final detail = record.detail.replaceAll('|', r'\|');
    buffer.writeln('| `$stage` | ${record.status} | $detail |');
  }
  if (blockers.isEmpty) {
    buffer
      ..writeln()
      ..writeln('All required coverage gate stages passed.');
  } else {
    buffer
      ..writeln()
      ..writeln('### Blocking failures')
      ..writeln();
    for (final blocker in blockers) {
      buffer.writeln('- $blocker');
    }
  }
  if (artifactName != null && artifactName.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('**Coverage artifact:** `$artifactName`');
  }
  if (runUrl != null && runUrl.isNotEmpty) {
    buffer
      ..writeln()
      ..writeln('[Full run and reports]($runUrl)');
  }
  return buffer.toString();
}

/// Writes [summary] to stdout, the job summary and optionally a JSON report.
void emitGateSummary(
  String summary, {
  String? jsonPath,
  Map<String, Object?>? jsonPayload,
}) {
  stdout.writeln(summary);
  final stepSummary = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (stepSummary != null && stepSummary.isNotEmpty) {
    File(stepSummary).writeAsStringSync('\n$summary', mode: FileMode.append);
  }
  if (jsonPath != null && jsonPayload != null) {
    final file = File(jsonPath);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(jsonPayload)}\n',
    );
  }
}
