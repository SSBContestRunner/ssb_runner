import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_run/new/run_plan_resolver.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/training/pending_replay.dart';

void main() {
  test('a plan without a replay id reports the settings source', () {
    final plan = RunPlan(
      definition: ContestRegistry.byId('CQ-WPX'),
      modeId: 'run',
      difficultyId: 'standard',
      questionSeed: 7,
      audioSeed: 8,
    );

    expect(plan.contestId, 'CQ-WPX');
    expect(plan.contestName, 'CQ WPX');
    expect(plan.isReplay, isFalse);
    expect(plan.source, RunPlanSource.settings);
    expect(plan.abortedReason, isNull);
    expect(plan.warnings, isEmpty);
  });

  test('a plan with a replay id and abort metadata keeps both', () {
    final plan = RunPlan(
      definition: ContestRegistry.byId('unknown-id'),
      modeId: 'pileup',
      difficultyId: 'advanced',
      questionSeed: 1,
      audioSeed: 2,
      replayRunId: 'recorded-run',
      source: RunPlanSource.pending,
      abortedReason: ReplayAbortReason.headerMismatch,
      abortedContestName: 'CQ WPX',
      warnings: const ['replay_header_mismatch'],
    );

    expect(plan.contestId, ContestRegistry.all.first.id);
    expect(plan.isReplay, isTrue);
    expect(plan.abortedReason, ReplayAbortReason.headerMismatch);
    expect(plan.abortedContestName, 'CQ WPX');
    expect(plan.warnings, ['replay_header_mismatch']);
  });

  test('the recorded header round-trips through JSON', () {
    const header = RecordedRunHeader(
      contestId: 'IARU-HF',
      contestName: 'IARU HF',
      modeId: 'search-and-pounce',
      difficultyId: 'beginner',
      questionSeed: 11,
      audioSeed: 12,
      accentId: 'UK',
      appVersion: '0.4.0',
      replayOfRunId: 'previous-run',
    );

    final json = header.toJson();
    final decoded = RecordedRunHeader.fromJson(json);

    expect(decoded.contestId, 'IARU-HF');
    expect(decoded.contestName, 'IARU HF');
    expect(decoded.modeId, 'search-and-pounce');
    expect(decoded.difficultyId, 'beginner');
    expect(decoded.questionSeed, 11);
    expect(decoded.audioSeed, 12);
    expect(decoded.accentId, 'UK');
    expect(decoded.appVersion, '0.4.0');
    expect(decoded.replayOfRunId, 'previous-run');
    expect(json['replayOfRunId'], 'previous-run');
  });

  test('a header with missing fields is marked unknown, never guessed', () {
    final decoded = RecordedRunHeader.fromJson(<String, dynamic>{
      'contestId': '',
      'contestName': 42,
      'modeId': unknownReplayField,
    });

    expect(decoded.contestId, unknownReplayField);
    expect(decoded.contestName, unknownReplayField);
    expect(decoded.difficultyId, unknownReplayField);
    expect(decoded.questionSeed, 0);
    expect(decoded.audioSeed, 0);
    expect(decoded.accentId, 'auto');
    expect(decoded.appVersion, '');
    expect(decoded.replayOfRunId, isNull);
  });

  group('RunPlanResolver', () {
    RunPlan resolve({
      PendingReplay? pendingReplay,
      ReplayLog? replayLog,
      String settingsContestId = 'CQ-WPX',
    }) => RunPlanResolver.resolve(
      pendingReplay: pendingReplay,
      replayLog: replayLog,
      settingsContestId: settingsContestId,
      settingsModeId: 'run',
      settingsDifficultyId: 'standard',
      questionSeed: 3,
      audioSeed: 4,
    );

    test('an unregistered settings contest id falls back to the default', () {
      final plan = resolve(settingsContestId: 'CQ-SSB-1970');

      expect(plan.contestId, ContestRegistry.all.first.id);
      expect(plan.source, RunPlanSource.settings);
      expect(plan.abortedReason, isNull);
    });

    test('a pending replay naming an unregistered contest is abandoned', () {
      final plan = resolve(
        settingsContestId: 'unused',
        pendingReplay: PendingReplay.fromJson(<String, dynamic>{
          'runId': 'run-1',
          'contestId': 'CQ-SSB-1970',
          'contestName': 'Removed contest',
          'modeId': 'run',
          'difficultyId': 'standard',
          'questionSeed': 1,
          'audioSeed': 2,
          'armedAtUtc': DateTime.utc(2026).toIso8601String(),
        }),
      );

      expect(plan.source, RunPlanSource.settings);
      expect(plan.isReplay, isFalse);
      expect(plan.abortedReason, ReplayAbortReason.contestUnknown);
      expect(plan.abortedContestName, 'Removed contest');
      expect(plan.warnings, ['replay_unknown_contest']);
    });
  });
}
