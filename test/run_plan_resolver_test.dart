import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_run/new/run_plan_resolver.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

void main() {
  test('without a pending replay the ordinary settings win', () {
    final plan = _resolve(pending: null, log: null);

    expect(plan.source, RunPlanSource.settings);
    expect(plan.contestId, 'CQ-WW-SSB');
    expect(plan.modeId, 'search-and-pounce');
    expect(plan.difficultyId, 'advanced');
    expect(plan.replayRunId, isNull);
    expect(plan.abortedReason, isNull);
  });

  test('missing recording events abort the replay', () {
    final plan = _resolve(
      pending: _pending(),
      log: const ReplayLog(answers: []),
    );

    expect(plan.source, RunPlanSource.settings);
    expect(plan.contestId, 'CQ-WW-SSB');
    expect(plan.abortedReason, ReplayAbortReason.eventsMissing);
    expect(plan.abortedContestName, 'CQ WPX');
    expect(plan.replayRunId, isNull);
    // An abandoned replay also falls back to the ordinary practice seeds.
    expect(plan.questionSeed, 1);
    expect(plan.audioSeed, 2);
  });

  test('a replay without a header is allowed when the recording exists', () {
    final plan = _resolve(
      pending: _pending(),
      log: ReplayLog(answers: [_answer()]),
    );

    expect(plan.source, RunPlanSource.pending);
    expect(plan.contestId, 'CQ-WPX');
    expect(plan.modeId, 'run');
    expect(plan.difficultyId, 'standard');
    expect(plan.replayRunId, 'wpx-run');
    expect(plan.questionSeed, 42);
    expect(plan.audioSeed, 43);
  });

  test('a matching header allows the replay', () {
    final plan = _resolve(
      pending: _pending(),
      log: ReplayLog(answers: [_answer()], header: _header()),
    );

    expect(plan.source, RunPlanSource.pending);
    expect(plan.replayRunId, 'wpx-run');
    expect(plan.abortedReason, isNull);
  });

  test('a contest mismatch aborts instead of adopting the header', () {
    final plan = _resolve(
      pending: _pending(),
      log: ReplayLog(
        answers: [_answer()],
        header: _header(contestId: 'CQ-WW-SSB', contestName: 'CQ WW'),
      ),
    );

    expect(plan.source, RunPlanSource.settings);
    expect(plan.contestId, 'CQ-WW-SSB');
    expect(plan.replayRunId, isNull);
    expect(plan.abortedReason, ReplayAbortReason.headerMismatch);
  });

  test('a mode mismatch aborts the replay', () {
    final plan = _resolve(
      pending: _pending(),
      log: ReplayLog(
        answers: [_answer()],
        header: _header(modeId: 'pileup'),
      ),
    );

    expect(plan.abortedReason, ReplayAbortReason.headerMismatch);
    expect(plan.modeId, 'search-and-pounce');
  });

  test('a difficulty mismatch aborts the replay', () {
    final plan = _resolve(
      pending: _pending(),
      log: ReplayLog(
        answers: [_answer()],
        header: _header(difficultyId: 'advanced'),
      ),
    );

    expect(plan.abortedReason, ReplayAbortReason.headerMismatch);
    expect(plan.difficultyId, 'advanced');
  });

  test('an unknown pending contest aborts without falling back to WPX', () {
    final plan = _resolve(
      pending: _pending(contestId: unknownReplayField),
      log: ReplayLog(answers: [_answer()]),
    );

    expect(plan.source, RunPlanSource.settings);
    expect(plan.contestId, 'CQ-WW-SSB');
    expect(plan.abortedReason, ReplayAbortReason.contestUnknown);
  });

  test('an unknown snapshot is proven by the recording header', () {
    final plan = _resolve(
      pending: _pending(
        contestId: unknownReplayField,
        modeId: unknownReplayField,
        difficultyId: unknownReplayField,
      ),
      log: ReplayLog(answers: [_answer()], header: _header()),
    );

    expect(plan.source, RunPlanSource.pending);
    expect(plan.contestId, 'CQ-WPX');
    expect(plan.modeId, 'run');
    expect(plan.difficultyId, 'standard');
    expect(plan.replayRunId, 'wpx-run');
    // The header supplies the seeds when the snapshot lost its metadata.
    expect(plan.questionSeed, 42);
    expect(plan.audioSeed, 43);
  });

  test('unknown mode or difficulty in the snapshot aborts the replay', () {
    final plan = _resolve(
      pending: _pending(modeId: unknownReplayField),
      log: ReplayLog(answers: [_answer()]),
    );

    expect(plan.source, RunPlanSource.settings);
    expect(plan.abortedReason, ReplayAbortReason.contestUnknown);
  });

  group('challenge resolution', () {
    test('a valid challenge drives the run without any ReplayLog', () {
      final challenge = _challenge();
      final plan = RunPlanResolver.resolve(
        settingsPlan: RunPlan(
          definition: ContestRegistry.byId('CQ-WW-SSB'),
          session: const RunPlanSession(
            modeId: 'search-and-pounce',
            difficultyId: 'advanced',
          ),
          setup: const TrainingSetup(
            seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
            durationMinutes: 20,
            accentId: 'uk',
          ),
        ),
        pendingChallenge: challenge,
      );

      expect(plan.source, RunPlanSource.challenge);
      expect(plan.isChallenge, isTrue);
      expect(plan.isReplay, isFalse);
      expect(plan.contestId, 'CQ-WPX');
      expect(plan.modeId, 'pileup');
      expect(plan.difficultyId, 'standard');
      expect(plan.accentId, 'jp');
      expect(plan.durationMinutes, 15);
      expect(plan.questionSeed, 111222);
      expect(plan.audioSeed, 333444);
      expect(plan.challengeTarget?.score, 9870);
      expect(plan.abortedReason, isNull);
    });

    test('an invalid challenge aborts cleanly back to ordinary settings', () {
      for (final bad in [
        _challenge(contestId: 'FUTURE-CONTEST'),
        _challenge(modeId: 'unknown-mode'),
        _challenge(difficultyId: 'extreme'),
        _challenge(accentId: 'mars'),
        _challenge(durationMinutes: 0),
        _challenge(durationMinutes: 181),
        _challenge(generation: TrainingGeneration.legacy),
        _challenge(
          generation: const TrainingGeneration(
            generatorVersion: 2,
            profile: 'practice',
          ),
        ),
        _challenge(
          generation: const TrainingGeneration(
            generatorVersion: 1,
            profile: 'ranked',
          ),
        ),
      ]) {
        final plan = RunPlanResolver.resolve(
          settingsPlan: RunPlan(
            definition: ContestRegistry.byId('CQ-WW-SSB'),
            session: const RunPlanSession(
              modeId: 'run',
              difficultyId: 'beginner',
            ),
            setup: const TrainingSetup(
              seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
              durationMinutes: 10,
            ),
          ),
          pendingChallenge: bad,
        );

        expect(plan.source, RunPlanSource.settings);
        expect(plan.abortedReason, ReplayAbortReason.challengeInvalid);
        expect(plan.contestId, 'CQ-WW-SSB');
        expect(plan.questionSeed, 1);
        expect(plan.audioSeed, 2);
        expect(plan.challengeTarget, isNull);
      }
    });
  });

  test('an aborted challenge without a contest name falls back to its id', () {
    final plan = RunPlanResolver.resolve(
      settingsPlan: RunPlan(
        definition: ContestRegistry.byId('CQ-WW-SSB'),
        session: const RunPlanSession(modeId: 'run', difficultyId: 'beginner'),
        setup: const TrainingSetup(
          seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
          durationMinutes: 10,
        ),
      ),
      pendingChallenge: _challenge(
        contestId: 'FUTURE-CONTEST',
        contestName: '',
      ),
    );

    expect(plan.abortedReason, ReplayAbortReason.challengeInvalid);
    expect(plan.abortedContestName, 'FUTURE-CONTEST');
  });
}

RunPlan _resolve({required PendingReplay? pending, required ReplayLog? log}) =>
    RunPlanResolver.resolve(
      settingsPlan: RunPlan(
        definition: ContestRegistry.byId('CQ-WW-SSB'),
        session: const RunPlanSession(
          modeId: 'search-and-pounce',
          difficultyId: 'advanced',
        ),
        setup: const TrainingSetup(
          seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
          durationMinutes: 0,
        ),
      ),
      pendingReplay: pending,
      replayLog: log,
    );

PendingReplay _pending({
  String contestId = 'CQ-WPX',
  String modeId = 'run',
  String difficultyId = 'standard',
}) => PendingReplay(
  runId: 'wpx-run',
  session: TrainingSession(
    contestId: contestId,
    contestName: 'CQ WPX',
    modeId: modeId,
    difficultyId: difficultyId,
  ),
  seeds: const TrainingSeeds(questionSeed: 42, audioSeed: 43),
  armedAtUtc: DateTime.utc(2026),
);

TrainingRunEvent _answer() => const TrainingRunEvent(
  elapsedMs: 0,
  type: 'answer',
  answer: TrainingRecordedAnswer(
    callsign: '4X6ZM',
    exchange: '2500',
    pileupCallsigns: ['4X6ZM'],
  ),
  modeId: 'run',
);

RecordedRunHeader _header({
  String contestId = 'CQ-WPX',
  String contestName = 'CQ WPX',
  String modeId = 'run',
  String difficultyId = 'standard',
}) => RecordedRunHeader(
  session: TrainingSession(
    contestId: contestId,
    contestName: contestName,
    modeId: modeId,
    difficultyId: difficultyId,
  ),
  environment: const TrainingRunEnvironment(
    seeds: TrainingSeeds(questionSeed: 42, audioSeed: 43),
  ),
);

PendingChallenge _challenge({
  String contestId = 'CQ-WPX',
  String contestName = 'CQ WPX',
  String modeId = 'pileup',
  String difficultyId = 'standard',
  String accentId = 'jp',
  int durationMinutes = 15,
  TrainingGeneration? generation,
}) => PendingChallenge(
  session: TrainingSession(
    contestId: contestId,
    contestName: contestName,
    modeId: modeId,
    difficultyId: difficultyId,
  ),
  setup: TrainingSetup(
    seeds: const TrainingSeeds(questionSeed: 111222, audioSeed: 333444),
    durationMinutes: durationMinutes,
    accentId: accentId,
    generation: generation,
  ),
  target: const ChallengeTarget(
    result: TrainingRunScore(score: 9870, qsoCount: 33, correctCount: 32),
    effectiveDurationSeconds: 900,
    challengerCallsign: 'BA4YYY',
    sourceAppVersion: '0.4.0',
  ),
  armedAtUtc: DateTime.utc(2026, 12, 10),
);
