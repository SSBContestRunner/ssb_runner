import 'package:ssb_ci/src/gate.dart';
import 'package:test/test.dart';

String _state(Map<String, String> stages) {
  final buffer = StringBuffer();
  stages.forEach((stage, status) {
    buffer.writeln('$stage\t$status\tdetail for $stage');
  });
  return buffer.toString();
}

Map<String, String> _allPassOutcomes({bool nonPr = false}) => <String, String>{
  'base-reference': nonPr ? 'skipped' : 'success',
  'native-build': 'success',
  'native-verify': 'success',
  'full-suite': 'success',
  'duration-gate': 'success',
  'coverage-analysis': 'success',
  'changed-tests': nonPr ? 'skipped' : 'success',
  'artifact-upload': 'success',
  'pr-comment': 'success',
};

Map<String, String> _prStages() => <String, String>{
  'base-reference': 'pass',
  'native-prepare': 'pass',
  'full-suite': 'pass',
  'duration-gate': 'pass',
  'coverage-analysis': 'pass',
  'changed-tests': 'pass',
  'artifact-publish': 'pass',
  'pr-comment': 'pass',
};

GateFinalizer _finalizer(
  Map<String, String> stages,
  Map<String, String> outcomes, {
  String eventName = 'pull_request',
  bool publishReports = true,
  bool prCommentRequired = true,
}) {
  return GateFinalizer(
    state: GateState.parse(_state(stages)),
    stepOutcomes: outcomes,
    eventName: eventName,
    publishReports: publishReports,
    prCommentRequired: prCommentRequired,
  );
}

void main() {
  group('gate finalizer', () {
    test('accepts all passing PR stages and step outcomes', () {
      final finalizer = _finalizer(_prStages(), _allPassOutcomes());
      expect(finalizer.blockers(), isEmpty);
    });

    test('blocks a missing stage result', () {
      final stages = _prStages()..remove('coverage-analysis');
      final blockers = _finalizer(stages, _allPassOutcomes()).blockers();
      expect(blockers.join(), contains('Missing result'));
    });

    test('blocks threshold-style stage failure even with valid report', () {
      final stages = _prStages()..['coverage-analysis'] = 'fail';
      final blockers = _finalizer(stages, <String, String>{
        ..._allPassOutcomes(),
        'coverage-analysis': 'failure',
      }).blockers();
      expect(blockers.join(), contains('Stage `coverage-analysis` fail'));
    });

    test('blocks pass record when the real step outcome failed', () {
      final blockers = _finalizer(_prStages(), <String, String>{
        ..._allPassOutcomes(),
        'full-suite': 'failure',
      }).blockers();
      expect(
        blockers.join(),
        contains('Step `full-suite` outcome was failure'),
      );
    });

    test('blocks skipped step when its stage is required', () {
      final blockers = _finalizer(_prStages(), <String, String>{
        ..._allPassOutcomes(),
        'changed-tests': 'skipped',
      }).blockers();
      expect(blockers.join(), contains('changed-tests'));
    });

    test('requires not_applicable on non-PR base and rerun stages', () {
      final stages = <String, String>{
        'base-reference': 'not_applicable',
        'native-prepare': 'pass',
        'full-suite': 'pass',
        'duration-gate': 'pass',
        'coverage-analysis': 'pass',
        'changed-tests': 'not_applicable',
        'artifact-publish': 'not_applicable',
        'pr-comment': 'not_applicable',
      };
      final outcomes = <String, String>{
        'base-reference': 'skipped',
        'native-build': 'success',
        'native-verify': 'success',
        'full-suite': 'success',
        'duration-gate': 'success',
        'coverage-analysis': 'success',
        'changed-tests': 'skipped',
        'artifact-upload': 'skipped',
        'pr-comment': 'skipped',
      };
      final finalizer = GateFinalizer(
        state: GateState.parse(_state(stages)),
        stepOutcomes: outcomes,
        eventName: 'push',
        publishReports: false,
        prCommentRequired: false,
      );
      expect(finalizer.blockers(), isEmpty);

      stages['changed-tests'] = 'pass';
      final blocked = GateFinalizer(
        state: GateState.parse(_state(stages)),
        stepOutcomes: outcomes,
        eventName: 'push',
        publishReports: false,
        prCommentRequired: false,
      );
      expect(blocked.blockers().join(), contains('not applicable'));
    });

    test('blocks not_applicable publication when publishing is enabled', () {
      final stages = _prStages()..['artifact-publish'] = 'not_applicable';
      final blockers = _finalizer(stages, _allPassOutcomes()).blockers();
      expect(blockers.join(), contains('artifact-publish'));
    });

    test('blocks when a public report is missing on publish runs', () {
      final stages = _prStages()..remove('artifact-publish');
      final blockers = _finalizer(
        stages,
        _allPassOutcomes()..remove('artifact-upload'),
      ).blockers();
      expect(blockers.join(), contains('artifact-publish'));
    });

    test('renders a stage table and blockers', () {
      final stages = _prStages()..['full-suite'] = 'fail';
      final finalizer = _finalizer(stages, <String, String>{
        ..._allPassOutcomes(),
        'full-suite': 'failure',
      });
      final blockers = finalizer.blockers();
      final summary = renderGateSummary(
        finalizer: finalizer,
        blockers: blockers,
        commitSha: 'abc123',
        runUrl: 'https://example.test/run/1',
        artifactName: 'coverage-report-1-1',
        reportStatus: 'threshold_failed',
      );
      expect(summary, contains('`abc123`'));
      expect(summary, contains('`full-suite`'));
      expect(summary, contains('Blocking failures'));
      expect(summary, contains('coverage-report-1-1'));
    });

    test('blocks cancelled or failed supporting steps', () {
      final blockers = _finalizer(_prStages(), <String, String>{
        ..._allPassOutcomes(),
        'native-verify': 'failure',
      }).blockers();
      expect(blockers.join(), contains('native-verify'));

      final cancelled = _finalizer(_prStages(), <String, String>{
        ..._allPassOutcomes(),
        'base-reference': 'cancelled',
      }).blockers();
      expect(cancelled.join(), contains('cancelled'));
    });
  });
}
