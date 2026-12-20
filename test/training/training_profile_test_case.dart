import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

void main() {
  group('AudioTrainingProfile', () {
    const profile = AudioTrainingProfile(
      difficulty: TrainingDifficulty.standard,
      seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
      volume: 0.5,
    );

    test('the noise bed parameters mirror the difficulty', () {
      expect(profile.isPileup, isFalse);
      expect(profile.qrnRate, TrainingDifficulty.standard.qrnRate);
      expect(profile.qrnPeakDb, TrainingDifficulty.standard.qrnPeakDb);
      expect(
        profile.resolved,
        TrainingDifficulty.standard.resolve(TrainingMode.run),
      );
      final env = profile.resolved.environment;
      expect(env.qrm.beatWhistleDb, isNotNull);
      expect(env.qrm.cwDb, isNotNull);
      expect(env.adjacent?.stationDb, 28);
      expect(profile.bedVolume, profile.noiseBedGain * 0.5);
    });

    test('the pile-up parameters mirror the difficulty', () {
      for (final difficulty in TrainingDifficulty.values) {
        final expected = switch (difficulty) {
          TrainingDifficulty.beginner => (500, 800),
          TrainingDifficulty.standard => (350, 600),
          TrainingDifficulty.advanced => (250, 450),
        };
        expect(difficulty.pileupMinGapMs, expected.$1);
        expect(difficulty.pileupMaxGapMs, expected.$2);
        final mirrored = AudioTrainingProfile(
          difficulty: difficulty,
          volume: 0.5,
          seeds: const TrainingSeeds(questionSeed: 1, audioSeed: 2),
          mode: TrainingMode.pileup,
        );
        expect(mirrored.pileupMinGapMs, expected.$1);
        expect(mirrored.pileupMaxGapMs, expected.$2);
      }
      const pileup = AudioTrainingProfile(
        difficulty: TrainingDifficulty.standard,
        seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
        volume: 0.5,
        mode: TrainingMode.pileup,
      );
      expect(
        pileup.pileupInterfererGains,
        TrainingDifficulty.standard.pileupInterfererGains,
      );
      expect(pileup.pileupHeadroom, TrainingDifficulty.standard.pileupHeadroom);
      expect(
        pileup.pileupSpeedSpread,
        TrainingDifficulty.standard.pileupSpeedSpread,
      );
      expect(pileup.pileupTimbreDb, TrainingDifficulty.standard.pileupTimbreDb);
      expect(
        pileup.pileupLetterGapSamples,
        TrainingDifficulty.standard.pileupLetterGapSamples,
      );
      expect(
        pileup.pileupFrequencyOffsetHz,
        TrainingDifficulty.standard.pileupFrequencyOffsetHz,
      );
      expect(
        pileup.pileupCompetitorSnrDb,
        TrainingDifficulty.standard.pileupCompetitorSnrDb,
      );
      expect(
        profile.resolved.environment.adjacent?.splatterDb,
        TrainingDifficulty.standard
            .resolve(TrainingMode.run)
            .environment
            .adjacent
            ?.splatterDb,
      );
      expect(
        pileup.pileupDesiredBedRms,
        TrainingDifficulty.standard.pileupDesiredBedRms,
      );
    });

    test('pile-up relieves the in-signal noise by the documented margin', () {
      const pileup = AudioTrainingProfile(
        difficulty: TrainingDifficulty.standard,
        seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
        volume: 1,
        mode: TrainingMode.pileup,
      );

      expect(pileup.isPileup, isTrue);
      expect(
        pileup.snrNoiseDb,
        TrainingDifficulty.standard.snrNoiseDb +
            AudioTrainingProfile.pileupSnrNoiseReliefDb,
      );
      expect(pileup.qsbDepth, TrainingDifficulty.standard.qsbDepth);
      expect(pileup.qsbRate, TrainingDifficulty.standard.qsbRate);
    });
  });

  group('applyQsbEnvelope', () {
    test('an unusable envelope returns a copy of the input', () {
      final pcm = Uint8List.fromList(const [1, 0, 2, 0]);

      expect(
        applyQsbEnvelope(
          Uint8List(0),
          const QsbEnvelope(depth: 0.2, rate: 0.5),
        ),
        isEmpty,
      );
      expect(
        applyQsbEnvelope(pcm, const QsbEnvelope(depth: 0, rate: 0.5)),
        pcm,
        reason: 'depth 0 leaves the samples untouched',
      );
      expect(
        applyQsbEnvelope(pcm, const QsbEnvelope(depth: 0.2, rate: 0)),
        pcm,
        reason: 'rate 0 leaves the samples untouched',
      );
    });

    test(
      'a positive envelope attenuates the clip without changing its size',
      () {
        final pcm = Uint8List.fromList(const [100, 0, 100, 0, 100, 0, 100, 0]);

        final shaped = applyQsbEnvelope(
          pcm,
          const QsbEnvelope(depth: 0.5, rate: 1),
        );

        expect(shaped, hasLength(pcm.length));
        expect(shaped, isNot(pcm));
      },
    );
  });

  group('PendingReplay', () {
    test('a replay armed from a review defaults its timestamp to now', () {
      final review = TrainingRunReview(
        metadata: TrainingRunMetadata(
          session: const TrainingSession(
            contestId: 'CQ-WPX',
            contestName: 'CQ WPX',
            modeId: 'run',
            difficultyId: 'standard',
          ),
          environment: const TrainingRunEnvironment(
            seeds: TrainingSeeds(questionSeed: 7, audioSeed: 8),
          ),
          start: TrainingRunStart(
            runId: 'run-1',
            startedAt: DateTime.utc(2026),
          ),
        ),
        tally: const TrainingRunTally(
          score: TrainingRunScore(score: 0, qsoCount: 0, correctCount: 0),
          errors: TrainingRunErrors(callsignErrors: 0, exchangeErrors: 0),
        ),
        timing: TrainingRunTiming(endedAt: DateTime.utc(2026, 1, 1, 1)),
      );

      final before = DateTime.now().toUtc();
      final replay = PendingReplay.fromReview(review);
      final after = DateTime.now().toUtc();

      expect(replay.runId, 'run-1');
      expect(replay.questionSeed, 7);
      expect(replay.hasKnownContest, isTrue);
      expect(replay.armedAtUtc.isBefore(before), isFalse);
      expect(replay.armedAtUtc.isAfter(after), isFalse);
    });

    test('an unreadable field is stored as unknown instead of guessed', () {
      final replay = PendingReplay.fromJson(<String, dynamic>{
        'runId': 'run-1',
        'contestId': '',
        'armedAtUtc': 'not-a-date',
      });

      expect(replay.contestId, unknownReplayField);
      expect(replay.hasKnownContest, isFalse);
      expect(replay.hasKnownMode, isFalse);
      expect(replay.hasKnownDifficulty, isFalse);
      expect(replay.questionSeed, 0);
      expect(replay.audioSeed, 0);
      expect(
        replay.armedAtUtc,
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
    });
  });
}
