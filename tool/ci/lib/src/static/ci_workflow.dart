import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_ci/src/static/findings.dart';
import 'package:yaml/yaml.dart';

const String _policyPath = '.github/ci/change-filters.yml';
const String _ciWorkflow = 'ci.yml';
const String _securityWorkflow = 'security.yml';
const String _deployWorkflow = 'deploy-web.yml';
const String _releaseWorkflow = 'release.yml';
const String _detectActionPath = '.github/actions/detect-changes/action.yml';
const String _planArtifact =
    r'ci-plan-${{ github.run_id }}-${{ github.run_attempt }}';
const String _planArtifactOutput =
    'needs.change-detection.outputs.plan_artifact';

const Set<String> _allowedEvents = <String>{
  'pull_request',
  'merge_group',
  'push',
  'workflow_dispatch',
  'schedule',
};

/// Validates the single CI policy source and the workflow/Gate wiring that
/// depends on it (docs/design/ci_merge_queue_design.md §6).
StaticCheckResult checkCiWorkflow({required String repoRoot}) {
  final findings = <StaticFinding>[];
  final notes = <String>[];

  void fail(String file, String message) {
    findings.add(
      StaticFinding(check: 'ci-workflow', file: file, message: message),
    );
  }

  final policy = _loadYamlFile(repoRoot, _policyPath, fail);
  if (policy == null) {
    return StaticCheckResult(name: 'CI workflow', findings: findings);
  }
  final docs = _mapAt(policy, const <String>['docs']);
  final docsPaths = _stringList(docs?['paths']);
  final buildInputs = _stringList(docs?['build_inputs']);
  if (docsPaths.isEmpty) {
    fail(_policyPath, 'docs.paths must be a non-empty list');
  }
  if (buildInputs.isEmpty && docs?['build_inputs'] == null) {
    fail(_policyPath, 'docs.build_inputs must be declared (even if empty)');
  }

  final pathSets = <String, List<String>>{};
  final pathSetsMap = _mapAt(policy, const <String>['path_sets']);
  if (pathSetsMap != null) {
    for (final entry in pathSetsMap.entries) {
      final name = entry.key.toString();
      final patterns = _stringList(entry.value);
      if (patterns.isEmpty) {
        fail(_policyPath, 'path_sets.$name must be a non-empty list');
      }
      pathSets[name] = patterns;
    }
  }

  final taskSpecs = <String, _TaskSpec>{};
  final tasksMap = _mapAt(policy, const <String>['tasks']);
  if (tasksMap == null || tasksMap.isEmpty) {
    fail(_policyPath, 'tasks must be a non-empty mapping');
  } else {
    for (final entry in tasksMap.entries) {
      final id = entry.key.toString();
      final task = _asMap(entry.value);
      if (task == null) {
        fail(_policyPath, 'task $id must be a mapping');
        continue;
      }
      final events = _stringList(task['events']);
      final blocking = task['blocking'];
      final workflow = task['workflow'];
      final job = task['job'];
      final name = task['name'];
      final group = task['group'];
      final dependsOn = _stringList(task['depends_on']);
      if (name is! String || name.trim().isEmpty) {
        fail(_policyPath, 'task $id is missing a display name');
      }
      if (workflow is! String || workflow.trim().isEmpty) {
        fail(_policyPath, 'task $id is missing workflow');
      }
      if (job is! String || job.trim().isEmpty) {
        fail(_policyPath, 'task $id is missing job');
      }
      if (blocking is! bool) {
        fail(_policyPath, 'task $id must declare a boolean blocking flag');
      }
      if (events.isEmpty) {
        fail(_policyPath, 'task $id must declare applicable events');
      }
      for (final event in events) {
        if (!_allowedEvents.contains(event)) {
          fail(_policyPath, 'task $id uses unsupported event $event');
        }
      }
      if (events.toSet().length != events.length) {
        fail(_policyPath, 'task $id declares duplicate events');
      }
      final pathSet = task['path_set'];
      if (pathSet is String && !pathSets.containsKey(pathSet)) {
        fail(_policyPath, 'task $id references unknown path_set $pathSet');
      }
      for (final event in _stringList(task['path_set_events'])) {
        if (!events.contains(event)) {
          fail(
            _policyPath,
            'task $id path_set_events references non-applicable event $event',
          );
        }
      }
      final sameRepo = task['same_repo_pr'];
      if (sameRepo != null && sameRepo is! bool) {
        fail(_policyPath, 'task $id same_repo_pr must be a boolean');
      }
      final skipOnDocs = task['skip_on_docs'];
      if (skipOnDocs != null && skipOnDocs is! bool) {
        fail(_policyPath, 'task $id skip_on_docs must be a boolean');
      }
      final branches = task['branches'];
      if (branches != null) {
        final branchMap = _asMap(branches);
        if (branchMap == null) {
          fail(_policyPath, 'task $id branches must be a mapping');
        } else {
          for (final branchEntry in branchMap.entries) {
            final event = branchEntry.key.toString();
            if (!events.contains(event)) {
              fail(
                _policyPath,
                'task $id branches references event $event not in events',
              );
            }
            if (_stringList(branchEntry.value).isEmpty) {
              fail(_policyPath, 'task $id branches.$event must not be empty');
            }
          }
        }
      }
      if (name is! String || workflow is! String || job is! String) {
        continue;
      }
      if (blocking is! bool || (group != null && group is! String)) {
        continue;
      }
      taskSpecs[id] = _TaskSpec(
        id: id,
        name: name,
        workflow: workflow,
        job: job,
        blocking: blocking,
        events: events.toSet(),
        dependsOn: dependsOn.toSet(),
        group: group is String ? group : null,
      );
    }
  }

  for (final task in taskSpecs.values) {
    for (final dependency in task.dependsOn) {
      if (!taskSpecs.containsKey(dependency)) {
        fail(
          _policyPath,
          'task ${task.id} depends on unknown task $dependency',
        );
      } else if (dependency == task.id) {
        fail(_policyPath, 'task ${task.id} depends on itself');
      }
    }
  }
  _checkCycles(taskSpecs, fail);

  final groups = <String, List<_TaskSpec>>{};
  for (final task in taskSpecs.values) {
    final group = task.group;
    if (group == null) continue;
    groups.putIfAbsent(group, () => <_TaskSpec>[]).add(task);
    final workflows = groups[group]!.map((item) => item.workflow).toSet();
    if (workflows.length != 1) {
      fail(_policyPath, 'group $group mixes multiple workflows');
    }
  }

  final ci = _loadWorkflow(repoRoot, _ciWorkflow, fail);
  final security = _loadWorkflow(repoRoot, _securityWorkflow, fail);
  final deploy = _loadWorkflow(repoRoot, _deployWorkflow, fail);
  final release = _loadWorkflow(repoRoot, _releaseWorkflow, fail);

  if (ci != null) {
    _checkCiWorkflow(
      ci: ci,
      taskSpecs: taskSpecs,
      groups: groups,
      docsPaths: docsPaths,
      fail: fail,
      repoRoot: repoRoot,
    );
    if (_dumpYaml(ci).contains('dorny/paths-filter')) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'ci.yml still contains an inline path filter',
      );
    }
  }
  final groupWorkflows = <String>{
    for (final tasks in groups.values)
      if (tasks.isNotEmpty) tasks.first.workflow,
  };
  for (final workflowName in groupWorkflows) {
    final workflow = _loadWorkflow(repoRoot, workflowName, fail);
    if (workflow == null) continue;
    _checkReusableWorkflow(
      workflowName: workflowName,
      workflow: workflow,
      taskSpecs: taskSpecs,
      fail: fail,
    );
  }
  if (security != null) {
    _checkSecurityWorkflow(security, docsPaths, fail);
  }
  if (deploy != null) {
    _checkDeploymentTriggers(deploy, _deployWorkflow, docsPaths, fail);
  }
  if (release != null) {
    final on = _asMap(release['on']);
    if (on != null &&
        (on.containsKey('pull_request') || on.containsKey('merge_group'))) {
      fail(
        '.github/workflows/$_releaseWorkflow',
        'release.yml must not trigger from pull requests or the merge queue',
      );
    }
  }
  final detectAction = _loadYamlFile(repoRoot, _detectActionPath, fail);
  if (detectAction != null) {
    _checkDetectAction(detectAction, taskSpecs, fail);
  }

  notes.add(
    'CI tasks checked: ${taskSpecs.length} '
    '(blocking=${taskSpecs.values.where((task) => task.blocking).length}).',
  );
  return StaticCheckResult(
    name: 'CI workflow',
    findings: findings,
    notes: notes,
    counts: {'tasks': taskSpecs.length, 'groups': groups.length},
  );
}

void _checkCiWorkflow({
  required YamlMap ci,
  required Map<String, _TaskSpec> taskSpecs,
  required Map<String, List<_TaskSpec>> groups,
  required List<String> docsPaths,
  required void Function(String file, String message) fail,
  required String repoRoot,
}) {
  final on = _asMap(ci['on']);
  if (on == null) {
    fail('.github/workflows/$_ciWorkflow', 'missing on block');
  } else {
    for (final event in const <String>[
      'push',
      'pull_request',
      'merge_group',
      'workflow_dispatch',
    ]) {
      if (!on.containsKey(event)) {
        fail(
          '.github/workflows/$_ciWorkflow',
          'missing $event trigger required by the unified scheduler',
        );
      }
    }
    _checkPushPathsIgnore(
      on,
      docsPaths,
      '.github/workflows/$_ciWorkflow',
      fail,
    );
  }

  final jobs = _asMap(ci['jobs']);
  if (jobs == null) {
    fail('.github/workflows/$_ciWorkflow', 'missing jobs mapping');
    return;
  }
  for (final entry in jobs.entries) {
    final job = _asMap(entry.value);
    if (job == null) continue;
    final jobIf = job['if']?.toString() ?? '';
    if (RegExp(r'''github\.event_name\s*==\s*['"]merge_group''')
        .hasMatch(jobIf)) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'job ${entry.key} bypasses the plan by forcing merge_group execution',
      );
    }
  }

  final detectJob = _asMap(jobs['change-detection']);
  if (detectJob == null) {
    fail('.github/workflows/$_ciWorkflow', 'missing Change Detection job');
  } else {
    if (detectJob['name'] != 'Change Detection') {
      fail(
        '.github/workflows/$_ciWorkflow',
        'change-detection job must be named Change Detection',
      );
    }
    final outputs = _asMap(detectJob['outputs']);
    if (outputs == null) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'Change Detection has no outputs mapping',
      );
    } else {
      if (!outputs.containsKey('plan_artifact')) {
        fail(
          '.github/workflows/$_ciWorkflow',
          'Change Detection does not expose plan_artifact output for '
              'rerun-failed-jobs compatibility',
        );
      }
      for (final task in taskSpecs.values) {
        final key = 'run_${task.id}';
        if (!outputs.containsKey(key)) {
          fail(
            '.github/workflows/$_ciWorkflow',
            'Change Detection does not expose $key for task ${task.id}',
          );
        }
      }
    }
    final detectText = _dumpYaml(detectJob);
    if (!detectText.contains('detect-changes')) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'Change Detection does not call the shared detect-changes action',
      );
    }
    if (!detectText.contains(_planArtifact)) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'Change Detection does not upload the expected execution plan artifact',
      );
    }
  }

  final gateJob = _asMap(jobs['ci-gate']);
  if (gateJob == null) {
    fail('.github/workflows/$_ciWorkflow', 'missing CI Gate job');
  } else {
    if (gateJob['name'] != 'CI Gate') {
      fail(
        '.github/workflows/$_ciWorkflow',
        'ci-gate job must be named CI Gate',
      );
    }
    final gateIf = gateJob['if']?.toString() ?? '';
    if (!gateIf.contains('always()') || !gateIf.contains('!cancelled()')) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'CI Gate must run with always() && !cancelled() so it cannot be '
            'skipped by a failed upstream or report success on cancellation',
      );
    }
    final needs = _stringList(gateJob['needs']).toSet();
    if (!needs.contains('change-detection')) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'CI Gate does not directly depend on change-detection',
      );
    }
    final gateEnv = _asMap(gateJob['env']) ?? YamlMap();
    final expectedEnv = <String>[];
    for (final task in taskSpecs.values) {
      if (task.group != null) continue;
      if (!needs.contains(task.job)) {
        fail(
          '.github/workflows/$_ciWorkflow',
          'CI Gate does not depend on managed job ${task.job} (${task.id})',
        );
      }
      final envName = 'RESULT_${task.id.toUpperCase()}';
      expectedEnv.add(envName);
      final value = gateEnv[envName]?.toString() ?? '';
      if (!value.contains('needs.${task.job}.result')) {
        fail(
          '.github/workflows/$_ciWorkflow',
          'CI Gate env $envName does not forward needs.${task.job}.result',
        );
      }
    }
    for (final group in groups.keys) {
      if (!needs.contains(group)) {
        fail(
          '.github/workflows/$_ciWorkflow',
          'CI Gate does not depend on group caller $group',
        );
      }
      final resultKey = 'GROUP_RESULT_${group.toUpperCase()}';
      final tasksKey = 'GROUP_TASKS_${group.toUpperCase()}';
      expectedEnv.addAll(<String>[resultKey, tasksKey]);
      if (!(gateEnv[resultKey]?.toString() ?? '').contains(
        'needs.$group.result',
      )) {
        fail(
          '.github/workflows/$_ciWorkflow',
          'CI Gate env $resultKey does not forward needs.$group.result',
        );
      }
      if (!(gateEnv[tasksKey]?.toString() ?? '').contains(
        'needs.$group.outputs.results',
      )) {
        fail(
          '.github/workflows/$_ciWorkflow',
          'CI Gate env $tasksKey does not forward needs.$group.outputs.results',
        );
      }
    }
    if (!(gateEnv['DETECTION_RESULT']?.toString() ?? '').contains(
      'needs.change-detection.result',
    )) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'CI Gate does not forward needs.change-detection.result',
      );
    }
    if (!(gateEnv['EXPECTED_SHA']?.toString() ?? '').contains('github.sha')) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'CI Gate does not verify against github.sha',
      );
    }
    final gateText = _dumpYaml(gateJob);
    final downloadName = _stepWithValue(gateJob, 'download-plan', 'name');
    if (downloadName == null || !downloadName.contains(_planArtifactOutput)) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'CI Gate does not download the plan artifact using '
            '$_planArtifactOutput',
      );
    }
    if (gateText.contains('github.run_attempt')) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'CI Gate must not reference github.run_attempt because '
            'rerun-failed-jobs reuses Change Detection artifacts from the '
            'original attempt',
      );
    }
    if (!gateText.contains('ci_gate.py')) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'CI Gate does not run the trusted ci_gate.py verifier',
      );
    }
    for (final stepId in const <String>[
      'download-compile-fallback',
      'download-packaging-fallback',
    ]) {
      final stepIf = _stepField(gateJob, stepId, 'if');
      if (stepIf == null ||
          !stepIf.contains("'abandoned'") ||
          !stepIf.contains("'cancelled'")) {
        fail(
          '.github/workflows/$_ciWorkflow',
          'CI Gate step $stepId must handle both abandoned and cancelled '
              'group results',
        );
      }
    }
  }

  for (final task in taskSpecs.values) {
    if (task.group != null) continue;
    final job = _asMap(jobs[task.job]);
    if (job == null) {
      fail(
        '.github/workflows/${task.workflow}',
        'task ${task.id} references missing job ${task.job}',
      );
      continue;
    }
    if (job['name'] != task.name) {
      fail(
        '.github/workflows/${task.workflow}',
        'job ${task.job} must keep display name "${task.name}"',
      );
    }
    final jobIf = job['if']?.toString() ?? '';
    if (!jobIf.contains('needs.change-detection.outputs.run_${task.id}')) {
      fail(
        '.github/workflows/${task.workflow}',
        'job ${task.job} does not read its plan switch '
            'needs.change-detection.outputs.run_${task.id}',
      );
    }
    final jobNeeds = _stringList(job['needs']).toSet();
    if (!jobNeeds.contains('change-detection')) {
      fail(
        '.github/workflows/${task.workflow}',
        'job ${task.job} does not depend on change-detection',
      );
    }
    for (final dependency in task.dependsOn) {
      final dependencyTask = taskSpecs[dependency];
      if (dependencyTask == null) continue;
      if (dependencyTask.workflow == task.workflow &&
          !jobNeeds.contains(dependencyTask.job)) {
        fail(
          '.github/workflows/${task.workflow}',
          'job ${task.job} does not depend on ${dependencyTask.job} '
              '(dependency $dependency)',
        );
      }
    }
  }

  for (final group in groups.entries) {
    final groupName = group.key;
    final tasks = group.value;
    final caller = _asMap(jobs[groupName]);
    if (caller == null) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'missing reusable-workflow caller job $groupName',
      );
      continue;
    }
    final workflow = tasks.first.workflow;
    if (caller['uses'] != './.github/workflows/$workflow') {
      fail(
        '.github/workflows/$_ciWorkflow',
        'caller $groupName must use ./.github/workflows/$workflow',
      );
    }
    final callerNeeds = _stringList(caller['needs']).toSet();
    if (!callerNeeds.contains('change-detection')) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'caller $groupName must depend on change-detection',
      );
    }
    final callerIf = caller['if']?.toString() ?? '';
    final dependencyGroups = <String>{};
    for (final task in tasks) {
      for (final dependency in task.dependsOn) {
        final dependencyTask = taskSpecs[dependency];
        if (dependencyTask != null &&
            dependencyTask.workflow != workflow &&
            dependencyTask.group != null) {
          dependencyGroups.add(dependencyTask.group!);
        }
      }
    }
    for (final dependencyGroup in dependencyGroups) {
      if (!callerNeeds.contains(dependencyGroup)) {
        fail(
          '.github/workflows/$_ciWorkflow',
          'caller $groupName must depend on cross-workflow group '
              '$dependencyGroup',
        );
      }
      if (!callerIf.contains('needs.$dependencyGroup.outputs.prereqs_ok')) {
        fail(
          '.github/workflows/$_ciWorkflow',
          'caller $groupName does not preserve its cross-workflow prerequisite '
              'through needs.$dependencyGroup.outputs.prereqs_ok',
        );
      }
    }
    if (RegExp(r'''github\.event_name\s*==\s*['"]merge_group''')
        .hasMatch(callerIf)) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'caller $groupName forces merge_group execution instead of reading '
            'the plan',
      );
    }
    if (!callerIf.contains('${groupName}_needed')) {
      fail(
        '.github/workflows/$_ciWorkflow',
        'caller $groupName must be gated by ${groupName}_needed so pure docs '
            'never starts the reusable workflow or its report runner',
      );
    }
    final withInputs = _asMap(caller['with']) ?? YamlMap();
    for (final task in tasks) {
      final inputName = 'run_${task.id}';
      final value = withInputs[inputName]?.toString() ?? '';
      if (!value.contains('needs.change-detection.outputs.run_${task.id}')) {
        fail(
          '.github/workflows/$_ciWorkflow',
          'caller $groupName does not pass $inputName from the plan output',
        );
      }
    }
  }
}

void _checkReusableWorkflow({
  required String workflowName,
  required YamlMap workflow,
  required Map<String, _TaskSpec> taskSpecs,
  required void Function(String file, String message) fail,
}) {
  final path = '.github/workflows/$workflowName';
  final on = _asMap(workflow['on']);
  if (on == null) {
    fail(path, '$workflowName has no on block');
    return;
  }
  if (on.keys.any((key) => key.toString() != 'workflow_call')) {
    fail(path, '$workflowName must only declare workflow_call as its trigger');
  }
  final call = _asMap(on['workflow_call']);
  if (call == null) {
    fail(path, '$workflowName is missing workflow_call');
    return;
  }
  final inputs = _asMap(call['inputs']) ?? YamlMap();
  final outputs = _asMap(call['outputs']) ?? YamlMap();
  final resultsOutput = outputs['results']?.toString() ?? '';
  if (!resultsOutput.contains('jobs.report.outputs.results')) {
    fail(
      path,
      'workflow_call.outputs.results must expose jobs.report.outputs.results',
    );
  }
  final jobs = _asMap(workflow['jobs']) ?? YamlMap();
  final report = _asMap(jobs['report']);
  if (report == null) {
    fail(path, '$workflowName has no report summary job');
  } else {
    final reportIf = report['if']?.toString() ?? '';
    if (!reportIf.contains('always()')) {
      fail(path, 'report must use if: always()');
    }
    final reportOutputs = _asMap(report['outputs']) ?? YamlMap();
    if (!reportOutputs.containsKey('results')) {
      fail(path, 'report job must expose results output');
    }
    if (workflowName == 'quality.yml' &&
        !reportOutputs.containsKey('prereqs_ok')) {
      fail(path, 'quality report job must expose prereqs_ok output');
    }
    final reportNeeds = _stringList(report['needs']).toSet();
    final reportEnv = _asMap(report['env']) ?? YamlMap();
    final taskIds = (reportEnv['TASK_IDS']?.toString() ?? '')
        .split(RegExp(r'\s+'))
        .where((value) => value.isNotEmpty)
        .toSet();
    for (final task in taskSpecs.values) {
      if (task.workflow != workflowName) continue;
      if (!reportNeeds.contains(task.job)) {
        fail(path, 'report does not depend on ${task.job} for task ${task.id}');
      }
      final envName = 'TASK_${task.id.toUpperCase()}';
      final envValue = reportEnv[envName]?.toString() ?? '';
      if (!envValue.contains('needs.${task.job}.result')) {
        fail(
          path,
          'report env $envName does not forward needs.${task.job}.result',
        );
      }
      if (!taskIds.contains(task.id)) {
        fail(path, 'report TASK_IDS is missing ${task.id}');
      }
    }
  }

  for (final task in taskSpecs.values) {
    if (task.workflow != workflowName) continue;
    final inputName = 'run_${task.id}';
    final input = _asMap(inputs[inputName]);
    if (input == null) {
      fail(path, 'workflow_call is missing boolean input $inputName');
    } else if (input['type'] != 'boolean') {
      fail(path, 'workflow_call input $inputName must be boolean');
    }
    final job = _asMap(jobs[task.job]);
    if (job == null) {
      fail(path, 'task ${task.id} references missing job ${task.job}');
      continue;
    }
    if (job['name'] != task.name) {
      fail(path, 'job ${task.job} must keep display name "${task.name}"');
    }
    final jobIf = job['if']?.toString() ?? '';
    if (!jobIf.contains('inputs.$inputName')) {
      fail(path, 'job ${task.job} does not read plan input inputs.$inputName');
    }
    if (RegExp(r'''github\.event_name\s*==\s*['"]merge_group''')
        .hasMatch(jobIf)) {
      fail(
        path,
        'job ${task.job} forces merge_group execution instead of reading its '
        'plan input',
      );
    }
    final jobNeeds = _stringList(job['needs']).toSet();
    for (final dependency in task.dependsOn) {
      final dependencyTask = taskSpecs[dependency];
      if (dependencyTask != null &&
          dependencyTask.workflow == workflowName &&
          !jobNeeds.contains(dependencyTask.job)) {
        fail(
          path,
          'job ${task.job} does not depend on ${dependencyTask.job} '
          '(dependency $dependency)',
        );
      }
    }
  }

  if (_dumpYaml(workflow).contains('dorny/paths-filter')) {
    fail(path, '$workflowName still contains an inline path filter');
  }
  _checkMacosFallbackRetry(
    path: path,
    workflowName: workflowName,
    jobs: jobs,
    report: report,
    taskSpecs: taskSpecs,
    fail: fail,
  );
}

void _checkMacosFallbackRetry({
  required String path,
  required String workflowName,
  required YamlMap jobs,
  required YamlMap? report,
  required Map<String, _TaskSpec> taskSpecs,
  required void Function(String file, String message) fail,
}) {
  final reportNeeds = _stringList(report?['needs']).toSet();
  final reportText = report == null ? '' : _dumpYaml(report);
  for (final task in taskSpecs.values) {
    if (task.workflow != workflowName) continue;
    final retryJobId = '${task.job}-retry';
    final retryJob = _asMap(jobs[retryJobId]);
    if (retryJob == null) continue;
    final primaryJob = _asMap(jobs[task.job]);
    final retryIf = retryJob['if']?.toString() ?? '';
    if (!retryIf.contains("'cancelled'") || !retryIf.contains("'abandoned'")) {
      fail(
        path,
        'fallback retry job $retryJobId must trigger on both cancelled and '
        'abandoned primary results',
      );
    }
    final primaryRunner = primaryJob?['runs-on']?.toString().trim() ?? '';
    final retryRunner = retryJob['runs-on']?.toString().trim() ?? '';
    if (retryRunner.isEmpty || retryRunner == primaryRunner) {
      fail(
        path,
        'fallback retry job $retryJobId must use a different runs-on pool '
        'than ${task.job}',
      );
    }
    if (report != null) {
      if (!reportNeeds.contains(retryJobId)) {
        fail(path, 'report does not depend on fallback retry job $retryJobId');
      }
      if (!reportText.contains('"abandoned"')) {
        fail(
          path,
          'report must handle abandoned task results for fallback upload '
          'and recovery',
        );
      }
    }
  }
}

void _checkDetectAction(
  YamlMap action,
  Map<String, _TaskSpec> taskSpecs,
  void Function(String file, String message) fail,
) {
  final outputs = _asMap(action['outputs']);
  if (outputs == null) {
    fail(_detectActionPath, 'detect-changes action has no outputs');
  } else {
    for (final task in taskSpecs.values) {
      final key = 'run_${task.id}';
      if (!outputs.containsKey(key)) {
        fail(
          _detectActionPath,
          'detect-changes action does not declare output $key',
        );
      }
    }
  }
  final text = _dumpYaml(action);
  if (!text.contains('change_plan.py')) {
    fail(
      _detectActionPath,
      'detect-changes action does not invoke the trusted change_plan.py',
    );
  }
  if (!text.contains('git archive')) {
    fail(
      _detectActionPath,
      'detect-changes action must extract the planner from the trusted '
      'revision',
    );
  }
  if (text.contains('setup-flutter')) {
    fail(_detectActionPath, 'detect-changes action must not install Flutter');
  }
  if (text.contains('dorny/paths-filter')) {
    fail(
      _detectActionPath,
      'detect-changes action must not use dorny/paths-filter',
    );
  }
}

void _checkSecurityWorkflow(
  YamlMap security,
  List<String> docsPaths,
  void Function(String file, String message) fail,
) {
  const path = '.github/workflows/$_securityWorkflow';
  final on = _asMap(security['on']);
  if (on != null) {
    _checkPushPathsIgnore(on, docsPaths, path, fail);
  }
  final jobs = _asMap(security['jobs']);
  final changes = _asMap(jobs?['changes']);
  if (changes == null) {
    fail(path, 'security.yml has no changes job');
  } else {
    final text = _dumpYaml(changes);
    if (!text.contains('detect-changes')) {
      fail(
        path,
        'Security changes job does not reuse the shared detect-changes action',
      );
    }
  }
  if (_dumpYaml(security).contains('dorny/paths-filter')) {
    fail(path, 'security.yml still contains an inline path filter');
  }
}

void _checkDeploymentTriggers(
  YamlMap deploy,
  String workflowFile,
  List<String> docsPaths,
  void Function(String file, String message) fail,
) {
  final path = '.github/workflows/$workflowFile';
  final on = _asMap(deploy['on']);
  if (on == null) return;
  if (on.containsKey('pull_request') || on.containsKey('merge_group')) {
    fail(path, 'deploy-web.yml must not trigger from PRs or merge queue');
  }
  _checkPushPathsIgnore(on, docsPaths, path, fail);
}

void _checkPushPathsIgnore(
  YamlMap on,
  List<String> docsPaths,
  String file,
  void Function(String file, String message) fail,
) {
  final push = _asMap(on['push']);
  if (push == null) return;
  final ignore = _stringList(push['paths-ignore']);
  if (ignore.toSet().length != docsPaths.toSet().length ||
      !ignore.toSet().containsAll(docsPaths)) {
    fail(
      file,
      'on.push.paths-ignore must exactly match docs.paths in $_policyPath',
    );
  }
}

void _checkCycles(
  Map<String, _TaskSpec> tasks,
  void Function(String file, String message) fail,
) {
  final visiting = <String>{};
  final visited = <String>{};
  void visit(String id) {
    if (visited.contains(id)) return;
    if (!visiting.add(id)) {
      fail(_policyPath, 'task dependency cycle involving $id');
      return;
    }
    final task = tasks[id];
    if (task != null) {
      for (final dependency in task.dependsOn) {
        if (tasks.containsKey(dependency)) {
          visit(dependency);
        }
      }
    }
    visiting.remove(id);
    visited.add(id);
  }

  tasks.keys.forEach(visit);
}

YamlMap? _loadWorkflow(
  String repoRoot,
  String name,
  void Function(String file, String message) fail,
) {
  return _loadYamlFile(repoRoot, '.github/workflows/$name', fail);
}

YamlMap? _loadYamlFile(
  String repoRoot,
  String relativePath,
  void Function(String file, String message) fail,
) {
  final file = File(p.join(repoRoot, relativePath));
  if (!file.existsSync()) {
    fail(relativePath, 'required CI file is missing');
    return null;
  }
  try {
    final parsed = loadYaml(file.readAsStringSync());
    final map = _asMap(parsed);
    if (map == null) {
      fail(relativePath, 'expected a YAML mapping');
    }
    return map;
  } on Object catch (error) {
    fail(relativePath, 'invalid YAML: $error');
    return null;
  }
}

YamlMap? _asMap(Object? value) => value is YamlMap ? value : null;

String? _stepField(YamlMap job, String stepId, String field) {
  final steps = job['steps'];
  if (steps is! YamlList) return null;
  for (final item in steps) {
    final step = _asMap(item);
    if (step == null || step['id'] != stepId) continue;
    return step[field]?.toString();
  }
  return null;
}

String? _stepWithValue(YamlMap job, String stepId, String key) {
  final steps = job['steps'];
  if (steps is! YamlList) return null;
  for (final item in steps) {
    final step = _asMap(item);
    if (step == null || step['id'] != stepId) continue;
    final withMap = _asMap(step['with']);
    final value = withMap?[key];
    return value?.toString();
  }
  return null;
}

YamlMap? _mapAt(YamlMap root, List<String> keys) {
  YamlMap? current = root;
  for (final key in keys) {
    if (current == null) return null;
    current = _asMap(current[key]);
  }
  return current;
}

List<String> _stringList(Object? value) {
  if (value is String) return <String>[value];
  if (value is! YamlList) return const <String>[];
  return <String>[
    for (final entry in value)
      if (entry is String) entry,
  ];
}

String _dumpYaml(YamlMap map) {
  final buffer = StringBuffer();
  void write(Object? value, int depth) {
    final indent = '  ' * depth;
    if (value is YamlMap) {
      for (final entry in value.entries) {
        final child = entry.value;
        if (child is YamlMap || child is YamlList) {
          buffer.writeln('$indent${entry.key}:');
          write(child, depth + 1);
        } else {
          buffer.writeln('$indent${entry.key}: $child');
        }
      }
    } else if (value is YamlList) {
      for (final item in value) {
        if (item is YamlMap || item is YamlList) {
          write(item, depth + 1);
        } else {
          buffer.writeln('$indent- $item');
        }
      }
    }
  }

  write(map, 0);
  return buffer.toString();
}

class _TaskSpec {
  const new({
    required this.id,
    required this.name,
    required this.workflow,
    required this.job,
    required this.blocking,
    required this.events,
    required this.dependsOn,
    required this.group,
  });

  final String id;
  final String name;
  final String workflow;
  final String job;
  final bool blocking;
  final Set<String> events;
  final Set<String> dependsOn;
  final String? group;
}
