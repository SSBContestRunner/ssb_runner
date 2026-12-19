import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/ranked_run_summary.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

RankedRunSummary _summary({String? reviewReason, String? rejectReason}) =>
    RankedRunSummary(
      verdict: RankedVerdict(
        initialStatus: 'quarantined',
        status: 'verified',
        reviewReason: reviewReason,
        rejectReason: rejectReason,
      ),
      score: const RankedScore(
        verifiedScore: 23040,
        verifiedQsoCount: 110,
        normalizedScore: 0.05,
      ),
      pack: const RankedPackIdentity(
        packHash:
            'd5e358ecc5e1fe72f388399e7b37894212bc941e321caf7c04bb55115c3035c3',
        packLength: 512,
      ),
      versions: const RankedVersions(
        contentVersion: '2026-12-15.v1',
        generatorVersion: 1,
        rulesetVersion: 1,
        seedPoolVersion: 1,
      ),
    );

TrainingRunReview _review({RankedRunSummary? ranked}) => TrainingRunReview(
  metadata: TrainingRunMetadata(
    session: const TrainingSession(
      contestId: 'CQ-WPX',
      contestName: 'CQ WPX',
      modeId: 'run',
      difficultyId: 'standard',
    ),
    environment: const TrainingRunEnvironment(
      seeds: TrainingSeeds(questionSeed: 11, audioSeed: 12),
      configuredDurationMinutes: 30,
      generation: TrainingGeneration.current,
    ),
    start: TrainingRunStart(
      runId: 'run-1',
      startedAt: DateTime.utc(2026, 12, 19),
      appVersion: '0.5.0',
    ),
  ),
  tally: const TrainingRunTally(
    score: TrainingRunScore(score: 900, qsoCount: 12, correctCount: 10),
    errors: TrainingRunErrors(callsignErrors: 1, exchangeErrors: 1),
    duplicateCount: 1,
  ),
  timing: TrainingRunTiming(
    endedAt: DateTime.utc(2026, 12, 19, 0, 30),
    endReason: 'duration_elapsed',
  ),
  ranked: ranked,
);

void main() {
  test('ranked summary round-trips every field through JSON', () {
    final summary = _summary(
      reviewReason: 'manual_approved',
      rejectReason: 'timeline_invalid',
    );
    final encoded = summary.toJson();
    final decoded = RankedRunSummary.fromJson(encoded);

    expect(decoded.initialStatus, 'quarantined');
    expect(decoded.status, 'verified');
    expect(decoded.reviewReason, 'manual_approved');
    expect(decoded.rejectReason, 'timeline_invalid');
    expect(decoded.verifiedScore, 23040);
    expect(decoded.verifiedQsoCount, 110);
    expect(decoded.normalizedScore, 0.05);
    expect(decoded.packHash, summary.packHash);
    expect(decoded.packLength, 512);
    expect(decoded.contentVersion, '2026-12-15.v1');
    expect(decoded.generatorVersion, 1);
    expect(decoded.rulesetVersion, 1);
    expect(decoded.seedPoolVersion, 1);
    expect(encoded['reviewReason'], 'manual_approved');
    expect(encoded['rejectReason'], 'timeline_invalid');
  });

  test('absent optional verdict reasons stay absent in JSON', () {
    final encoded = _summary().toJson();
    final decoded = RankedRunSummary.fromJson(encoded);

    expect(encoded.containsKey('reviewReason'), isFalse);
    expect(encoded.containsKey('rejectReason'), isFalse);
    expect(decoded.reviewReason, isNull);
    expect(decoded.rejectReason, isNull);
  });

  test('malformed ranked summaries are rejected, never defaulted', () {
    final base = _summary().toJson();

    expect(
      () => RankedRunSummary.fromJson({...base, 'status': ''}),
      throwsFormatException,
    );
    expect(
      () => RankedRunSummary.fromJson({...base, 'packHash': 12}),
      throwsFormatException,
    );
    expect(
      () => RankedRunSummary.fromJson({...base, 'verifiedScore': 1.5}),
      throwsFormatException,
    );
    expect(
      () => RankedRunSummary.fromJson({...base, 'normalizedScore': 'x'}),
      throwsFormatException,
    );
    expect(
      () => RankedRunSummary.fromJson({...base, 'reviewReason': 5}),
      isNot(throwsA(anything)),
    );
  });

  test('withRanked attaches the verdict without touching raw fields', () {
    final review = _review().withRanked(_summary());
    final decoded = TrainingRunReview.decode(review.encode());

    expect(review.isRanked, isTrue);
    expect(review.initialStatus, 'quarantined');
    expect(review.status, 'verified');
    expect(review.verifiedScore, 23040);
    expect(review.verifiedQsoCount, 110);
    expect(review.normalizedScore, 0.05);
    expect(review.score, 900);
    expect(decoded.isRanked, isTrue);
    expect(decoded.ranked?.packLength, 512);
    expect(decoded.ranked?.contentVersion, '2026-12-15.v1');
    expect(decoded.metadata.generatorVersion, 1);
    expect(decoded.metadata.generationProfile, 'practice');
  });

  test('legacy reviews without a ranked summary stay unranked', () {
    final review = _review();
    final decoded = TrainingRunReview.decode(review.encode());

    expect(review.isRanked, isFalse);
    expect(decoded.isRanked, isFalse);
    expect(decoded.verifiedScore, isNull);
    expect(decoded.status, isNull);
    expect(decoded.encode().contains('"ranked"'), isFalse);
    expect(decoded.metadata.generatorVersion, 1);
  });

  test('TrainingGeneration parses only complete positive identities', () {
    final parsed = TrainingGeneration.fromJson(const {
      'generatorVersion': 3,
      'profile': 'practice',
    });

    expect(parsed?.generatorVersion, 3);
    expect(parsed?.profile, 'practice');
    expect(parsed?.isCurrent, isFalse);
    expect(TrainingGeneration.current.isCurrent, isTrue);
    expect(TrainingGeneration.legacy.isLegacy, isTrue);
    expect(TrainingGeneration.fromJson(const {}), isNull);
    expect(
      TrainingGeneration.fromJson(const {
        'generatorVersion': 0,
        'profile': 'practice',
      }),
      isNull,
    );
    expect(
      TrainingGeneration.fromJson(const {'generatorVersion': 1, 'profile': ''}),
      isNull,
    );
  });
}
