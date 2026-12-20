import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/pileup_timing.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_profile.dart';

const _a = 'K1ABC';
const _b = 'JA1XYZ';
const _c = 'DL2DEF';
const _d = 'G3ABC';

void main() {
  group('SessionRandom.pileupGapsMs', () {
    test('matches the fixed input table', () {
      expect(
        SessionRandom.pileupGapsMs(
          const PileupGapRequest(
            audioSeed: 42,
            difficultyId: 'beginner',
            roundGeneration: 0,
            callsigns: [_a, _b],
          ),
          gapRangeMs: (min: 500, max: 800),
        ),
        const [782],
      );
      expect(
        SessionRandom.pileupGapsMs(
          const PileupGapRequest(
            audioSeed: 42,
            difficultyId: 'standard',
            roundGeneration: 0,
            callsigns: [_a, _b, _c],
          ),
          gapRangeMs: (min: 350, max: 600),
        ),
        const [357, 449],
      );
      expect(
        SessionRandom.pileupGapsMs(
          const PileupGapRequest(
            audioSeed: 42,
            difficultyId: 'standard',
            roundGeneration: 1,
            callsigns: [_a, _b, _c],
          ),
          gapRangeMs: (min: 350, max: 600),
        ),
        const [514, 404],
      );
      expect(
        SessionRandom.pileupGapsMs(
          const PileupGapRequest(
            audioSeed: 43,
            difficultyId: 'standard',
            roundGeneration: 0,
            callsigns: [_a, _b, _c],
          ),
          gapRangeMs: (min: 350, max: 600),
        ),
        const [406, 362],
      );
      expect(
        SessionRandom.pileupGapsMs(
          const PileupGapRequest(
            audioSeed: 42,
            difficultyId: 'standard',
            roundGeneration: 0,
            callsigns: [_b, _c],
          ),
          gapRangeMs: (min: 350, max: 600),
        ),
        const [549],
      );
      expect(
        SessionRandom.pileupGapsMs(
          const PileupGapRequest(
            audioSeed: 42,
            difficultyId: 'advanced',
            roundGeneration: 0,
            callsigns: [_a, _b, _c, _d],
          ),
          gapRangeMs: (min: 250, max: 450),
        ),
        const [371, 395, 306],
      );
    });

    test('empty and single groups draw no gaps', () {
      expect(
        SessionRandom.pileupGapsMs(
          const PileupGapRequest(
            audioSeed: 42,
            difficultyId: 'standard',
            roundGeneration: 0,
            callsigns: [],
          ),
          gapRangeMs: (min: 350, max: 600),
        ),
        isEmpty,
      );
      expect(
        SessionRandom.pileupGapsMs(
          const PileupGapRequest(
            audioSeed: 42,
            difficultyId: 'standard',
            roundGeneration: 0,
            callsigns: [_a],
          ),
          gapRangeMs: (min: 350, max: 600),
        ),
        isEmpty,
      );
    });

    test('fewer callers than the full group still get one gap per pair', () {
      final gaps = SessionRandom.pileupGapsMs(
        const PileupGapRequest(
          audioSeed: 42,
          difficultyId: 'advanced',
          roundGeneration: 7,
          callsigns: [_b, _d],
        ),
        gapRangeMs: (min: 250, max: 450),
      );
      expect(gaps, hasLength(1));
      expect(gaps.single, inInclusiveRange(250, 450));
    });

    test('minimum and maximum bounds are inclusive', () {
      expect(
        SessionRandom.pileupGapsMs(
          const PileupGapRequest(
            audioSeed: 42,
            difficultyId: 'standard',
            roundGeneration: 0,
            callsigns: [_a, _b, _c],
          ),
          gapRangeMs: (min: 350, max: 350),
        ),
        const [350, 350],
      );
      expect(
        SessionRandom.pileupGapsMs(
          const PileupGapRequest(
            audioSeed: 42,
            difficultyId: 'standard',
            roundGeneration: 0,
            callsigns: [_a, _b, _c],
          ),
          gapRangeMs: (min: 600, max: 600),
        ),
        const [600, 600],
      );
    });

    test('repeated and interleaved calls are reproducible', () {
      List<int> draw() => SessionRandom.pileupGapsMs(
        const PileupGapRequest(
          audioSeed: 42,
          difficultyId: 'standard',
          roundGeneration: 0,
          callsigns: [_a, _b, _c],
        ),
        gapRangeMs: (min: 350, max: 600),
      );

      final first = draw();
      SessionRandom.pileupGapsMs(
        const PileupGapRequest(
          audioSeed: 99,
          difficultyId: 'advanced',
          roundGeneration: 5,
          callsigns: [_d, _b],
        ),
        gapRangeMs: (min: 250, max: 450),
      );
      final second = draw();

      expect(second, first);
      expect(second, const [357, 449]);
    });

    test('reordering callers derives a different schedule', () {
      final forward = SessionRandom.pileupGapsMs(
        const PileupGapRequest(
          audioSeed: 42,
          difficultyId: 'standard',
          roundGeneration: 0,
          callsigns: [_a, _b, _c],
        ),
        gapRangeMs: (min: 350, max: 600),
      );
      final reverse = SessionRandom.pileupGapsMs(
        const PileupGapRequest(
          audioSeed: 42,
          difficultyId: 'standard',
          roundGeneration: 0,
          callsigns: [_c, _b, _a],
        ),
        gapRangeMs: (min: 350, max: 600),
      );

      expect(forward, const [357, 449]);
      expect(reverse, isNot(forward));
    });

    test('derivation does not consume any of the four session streams', () {
      final plain = SessionRandom(12345);
      final mixed = SessionRandom(12345);

      final plainCalls = [
        plain.nextCallsignIndex(30),
        plain.nextCallsignIndex(30),
      ];
      final plainExchanges = [
        plain.nextExchange(3000),
        plain.nextExchange(3000),
      ];
      final plainPhonics = [plain.nextPhonicType(5), plain.nextPhonicType(5)];
      final plainAudio = [plain.nextAudioUnit(), plain.nextAudioUnit()];

      final mixedCalls = <int>[];
      final mixedExchanges = <int>[];
      final mixedPhonics = <int>[];
      final mixedAudio = <double>[];
      SessionRandom.pileupGapsMs(
        const PileupGapRequest(
          audioSeed: 42,
          difficultyId: 'standard',
          roundGeneration: 0,
          callsigns: [_a, _b, _c],
        ),
        gapRangeMs: (min: 350, max: 600),
      );
      for (var index = 0; index < 2; index++) {
        mixedCalls.add(mixed.nextCallsignIndex(30));
        SessionRandom.pileupGapsMs(
          PileupGapRequest(
            audioSeed: 43,
            difficultyId: 'beginner',
            roundGeneration: index,
            callsigns: const [_a, _b],
          ),
          gapRangeMs: (min: 500, max: 800),
        );
        mixedExchanges.add(mixed.nextExchange(3000));
        mixedPhonics.add(mixed.nextPhonicType(5));
        mixedAudio.add(mixed.nextAudioUnit());
      }

      expect(mixedCalls, plainCalls);
      expect(mixedExchanges, plainExchanges);
      expect(mixedPhonics, plainPhonics);
      expect(mixedAudio, plainAudio);
    });
  });

  group('planPileupTiming', () {
    test('empty and single station inputs return aligned trivial plans', () {
      final empty = planPileupTiming(
        stationSamples: const [],
        drawnGapsMs: const [],
        minGapMs: 350,
        playbackRate: 1.08,
      );
      expect(empty.startMs, isEmpty);
      expect(empty.offsetSamples, isEmpty);
      expect(empty.compressed, isFalse);
      expect(empty.estimatedDurationMs, 0);

      final single = planPileupTiming(
        stationSamples: const [51840],
        drawnGapsMs: const [],
        minGapMs: 350,
        playbackRate: 1.08,
      );
      expect(single.startMs, const [0]);
      expect(single.offsetSamples, const [0]);
      expect(single.compressed, isFalse);
      expect(single.estimatedDurationMs, 2000);
    });

    test('wrong gap counts throw ArgumentError', () {
      expect(
        () => planPileupTiming(
          stationSamples: const [51840, 51840],
          drawnGapsMs: const [350, 400],
          minGapMs: 350,
          playbackRate: 1.08,
        ),
        throwsArgumentError,
      );
      expect(
        () => planPileupTiming(
          stationSamples: const [51840, 51840, 51840],
          drawnGapsMs: const [350],
          minGapMs: 350,
          playbackRate: 1.08,
        ),
        throwsArgumentError,
      );
      expect(
        () => planPileupTiming(
          stationSamples: const [51840],
          drawnGapsMs: const [350],
          minGapMs: 350,
          playbackRate: 1.08,
        ),
        throwsArgumentError,
      );
    });

    test('matches the fixed expected start times and sample offsets', () {
      const rows =
          <
            ({
              String difficulty,
              int seed,
              int round,
              List<String> calls,
              int minGap,
              int maxGap,
              int samples,
              double rate,
              List<int> gaps,
              List<int> starts,
              List<int> offsets,
            })
          >[
            (
              difficulty: 'beginner',
              seed: 42,
              round: 0,
              calls: [_a, _b],
              minGap: 500,
              maxGap: 800,
              samples: 48000,
              rate: 1,
              gaps: [782],
              starts: [0, 782],
              offsets: [0, 18768],
            ),
            (
              difficulty: 'standard',
              seed: 42,
              round: 0,
              calls: [_a, _b, _c],
              minGap: 350,
              maxGap: 600,
              samples: 51840,
              rate: 1.08,
              gaps: [357, 449],
              starts: [0, 357, 806],
              offsets: [0, 9253, 20892],
            ),
            (
              difficulty: 'standard',
              seed: 42,
              round: 1,
              calls: [_a, _b, _c],
              minGap: 350,
              maxGap: 600,
              samples: 51840,
              rate: 1.08,
              gaps: [514, 404],
              starts: [0, 514, 918],
              offsets: [0, 13323, 23795],
            ),
            (
              difficulty: 'standard',
              seed: 43,
              round: 0,
              calls: [_a, _b, _c],
              minGap: 350,
              maxGap: 600,
              samples: 51840,
              rate: 1.08,
              gaps: [406, 362],
              starts: [0, 406, 768],
              offsets: [0, 10524, 19907],
            ),
            (
              difficulty: 'standard',
              seed: 42,
              round: 0,
              calls: [_b, _c],
              minGap: 350,
              maxGap: 600,
              samples: 51840,
              rate: 1.08,
              gaps: [549],
              starts: [0, 549],
              offsets: [0, 14230],
            ),
            (
              difficulty: 'advanced',
              seed: 42,
              round: 0,
              calls: [_a, _b, _c, _d],
              minGap: 250,
              maxGap: 450,
              samples: 56640,
              rate: 1.18,
              gaps: [371, 395, 306],
              starts: [0, 371, 766, 1072],
              offsets: [0, 10507, 21693, 30359],
            ),
          ];

      for (final row in rows) {
        final gaps = SessionRandom.pileupGapsMs(
          PileupGapRequest(
            audioSeed: row.seed,
            difficultyId: row.difficulty,
            roundGeneration: row.round,
            callsigns: row.calls,
          ),
          gapRangeMs: (min: row.minGap, max: row.maxGap),
        );
        expect(gaps, row.gaps, reason: '${row.difficulty} gaps');
        final plan = planPileupTiming(
          stationSamples: List<int>.filled(row.calls.length, row.samples),
          drawnGapsMs: gaps,
          minGapMs: row.minGap,
          playbackRate: row.rate,
        );
        expect(plan.startMs, row.starts, reason: '${row.difficulty} starts');
        expect(plan.offsetSamples, row.offsets);
        expect(plan.compressed, isFalse);
        expect(plan.estimatedDurationMs, row.starts.last + 2000);
      }
    });

    test('a fast first station is not trimmed or dropped', () {
      final plan = planPileupTiming(
        stationSamples: const [129600, 51840, 51840],
        drawnGapsMs: const [600, 600],
        minGapMs: 350,
        playbackRate: 1.08,
      );

      expect(plan.startMs, const [0, 600, 1200]);
      expect(plan.offsetSamples, const [0, 15552, 31104]);
      expect(plan.compressed, isFalse);
      expect(plan.estimatedDurationMs, 5000);
    });

    test('every documented soft-target case is preserved', () {
      const samples = <int>[51840, 51840, 51840];
      final ordinary = planPileupTiming(
        stationSamples: samples,
        drawnGapsMs: const [420, 540],
        minGapMs: 350,
        playbackRate: 1.08,
      );
      expect(ordinary.startMs, const [0, 420, 960]);
      expect(ordinary.offsetSamples, const [0, 10886, 24883]);
      expect(ordinary.compressed, isFalse);
      expect(ordinary.estimatedDurationMs, 2960);

      final lateLong = planPileupTiming(
        stationSamples: const [51840, 51840, 95904],
        drawnGapsMs: const [600, 600],
        minGapMs: 350,
        playbackRate: 1.08,
      );
      expect(lateLong.startMs, const [0, 450, 800]);
      expect(lateLong.compressed, isTrue);
      expect(lateLong.estimatedDurationMs, 4500);

      final middleLong = planPileupTiming(
        stationSamples: const [51840, 106272, 51840],
        drawnGapsMs: const [600, 600],
        minGapMs: 350,
        playbackRate: 1.08,
      );
      expect(middleLong.startMs, const [0, 400, 1000]);
      expect(middleLong.compressed, isTrue);
      expect(middleLong.estimatedDurationMs, 4500);

      final overBudget = planPileupTiming(
        stationSamples: const [51840, 51840, 103680],
        drawnGapsMs: const [600, 600],
        minGapMs: 350,
        playbackRate: 1.08,
      );
      expect(overBudget.startMs, const [0, 350, 700]);
      expect(overBudget.compressed, isTrue);
      expect(overBudget.estimatedDurationMs, 4700);
    });

    test('inclusive minimum and maximum gaps produce valid schedules', () {
      final atMinimum = planPileupTiming(
        stationSamples: const [51840, 51840, 51840],
        drawnGapsMs: const [350, 350],
        minGapMs: 350,
        playbackRate: 1.08,
      );
      expect(atMinimum.startMs, const [0, 350, 700]);
      expect(atMinimum.compressed, isFalse);
      expect(atMinimum.estimatedDurationMs, 2700);

      final atMaximum = planPileupTiming(
        stationSamples: const [51840, 51840, 51840],
        drawnGapsMs: const [600, 600],
        minGapMs: 350,
        playbackRate: 1.08,
      );
      expect(atMaximum.startMs, const [0, 600, 1200]);
      expect(atMaximum.compressed, isFalse);
      expect(atMaximum.estimatedDurationMs, 3200);
    });

    test('repeated and interleaved planning is reproducible', () {
      PileupTimingPlan plan() => planPileupTiming(
        stationSamples: const [51840, 51840, 51840],
        drawnGapsMs: const [420, 540],
        minGapMs: 350,
        playbackRate: 1.08,
      );

      final first = plan();
      planPileupTiming(
        stationSamples: const [56640, 56640, 56640, 56640],
        drawnGapsMs: const [371, 395, 306],
        minGapMs: 250,
        playbackRate: 1.18,
      );
      final second = plan();

      expect(second.startMs, first.startMs);
      expect(second.offsetSamples, first.offsetSamples);
      expect(second.compressed, first.compressed);
      expect(second.estimatedDurationMs, first.estimatedDurationMs);
    });

    test('every difficulty stays inside its bounds across 100 rounds', () {
      const fullCalls = <TrainingDifficulty, List<String>>{
        TrainingDifficulty.beginner: [_a, _b],
        TrainingDifficulty.standard: [_a, _b, _c],
        TrainingDifficulty.advanced: [_a, _b, _c, _d],
      };
      const samples = <TrainingDifficulty, int>{
        TrainingDifficulty.beginner: 48000,
        TrainingDifficulty.standard: 51840,
        TrainingDifficulty.advanced: 56640,
      };
      const maxStarts = <TrainingDifficulty, int>{
        TrainingDifficulty.beginner: 800,
        TrainingDifficulty.standard: 1200,
        TrainingDifficulty.advanced: 1350,
      };

      for (final difficulty in TrainingDifficulty.values) {
        final calls = fullCalls[difficulty]!;
        final distinct = <int>{};
        for (var round = 0; round < 100; round++) {
          final gaps = SessionRandom.pileupGapsMs(
            PileupGapRequest(
              audioSeed: 42,
              difficultyId: difficulty.id,
              roundGeneration: round,
              callsigns: calls,
            ),
            gapRangeMs: (
              min: difficulty.pileupMinGapMs,
              max: difficulty.pileupMaxGapMs,
            ),
          );
          expect(gaps, hasLength(calls.length - 1));
          for (final gap in gaps) {
            expect(
              gap,
              inInclusiveRange(
                difficulty.pileupMinGapMs,
                difficulty.pileupMaxGapMs,
              ),
            );
            distinct.add(gap);
          }
          final plan = planPileupTiming(
            stationSamples: List<int>.filled(
              calls.length,
              samples[difficulty]!,
            ),
            drawnGapsMs: gaps,
            minGapMs: difficulty.pileupMinGapMs,
            playbackRate: difficulty.playbackRate,
          );
          expect(plan.startMs.first, 0);
          expect(plan.offsetSamples.first, 0);
          expect(plan.compressed, isFalse);
          expect(plan.startMs.last, lessThanOrEqualTo(maxStarts[difficulty]!));
          for (var index = 1; index < calls.length; index++) {
            final actualGap = plan.startMs[index] - plan.startMs[index - 1];
            expect(actualGap, gaps[index - 1]);
            expect(
              actualGap,
              inInclusiveRange(
                difficulty.pileupMinGapMs,
                difficulty.pileupMaxGapMs,
              ),
            );
            expect(
              (plan.offsetSamples[index] / difficulty.playbackRate -
                      plan.startMs[index] * 24)
                  .abs(),
              lessThanOrEqualTo(1),
            );
          }
        }
        expect(distinct.length, greaterThan(1));
      }
    });
  });

  group('receive-chain timing', () {
    test('the overall playback resampler moves a known pulse to startMs', () {
      for (final startMs in const [420, 960]) {
        const rate = 1.08;
        final offset = (startMs * 24 * rate).round();
        final pcm = Uint8List((offset + 64) * 2);
        ByteData.sublistView(pcm).setInt16(offset * 2, 20000, Endian.little);

        final resampled = resamplePcmLinear(pcm, rate);
        final output = ByteData.sublistView(resampled);
        var peakIndex = 0;
        var peak = 0;
        for (var index = 0; index < resampled.length ~/ 2; index++) {
          final magnitude = output.getInt16(index * 2, Endian.little).abs();
          if (magnitude > peak) {
            peak = magnitude;
            peakIndex = index;
          }
        }

        expect(peak, greaterThan(0));
        expect((peakIndex - startMs * 24).abs(), lessThanOrEqualTo(1));
      }
    });
  });

  group('overlap regression', () {
    test(
      'Standard seed 42 averages below 60 percent overlap over 100 rounds',
      () {
        const calls = [_a, _b, _c];
        const samples = 51840;
        const minGapMs = 350;
        const maxGapMs = 600;
        const rate = 1.08;

        const baselineOverlap = (samples - 7758) / samples;
        expect(baselineOverlap, closeTo(0.8503, 0.0001));

        var totalOverlap = 0.0;
        var totalLastOffset = 0;
        var latestStartMs = 0;
        for (var round = 0; round < 100; round++) {
          final gaps = SessionRandom.pileupGapsMs(
            PileupGapRequest(
              audioSeed: 42,
              difficultyId: 'standard',
              roundGeneration: round,
              callsigns: calls,
            ),
            gapRangeMs: (min: minGapMs, max: maxGapMs),
          );
          final plan = planPileupTiming(
            stationSamples: List<int>.filled(calls.length, samples),
            drawnGapsMs: gaps,
            minGapMs: minGapMs,
            playbackRate: rate,
          );
          expect(plan.startMs.first, 0);
          expect(plan.compressed, isFalse);
          latestStartMs = max(latestStartMs, plan.startMs.last);
          for (var index = 1; index < plan.startMs.length; index++) {
            expect(
              plan.startMs[index] - plan.startMs[index - 1],
              greaterThanOrEqualTo(minGapMs),
            );
            expect(
              plan.startMs[index] - plan.startMs[index - 1],
              lessThanOrEqualTo(maxGapMs),
            );
          }
          final lastOffset = plan.offsetSamples.last;
          totalLastOffset += lastOffset;
          totalOverlap += max(0, samples - lastOffset) / samples;
        }

        expect(totalLastOffset / 100, closeTo(24518.46, 0.001));
        expect(totalOverlap / 100, closeTo(0.5270, 0.0001));
        expect(totalOverlap / 100, lessThan(0.60));
        expect(latestStartMs, lessThanOrEqualTo(1200));
      },
    );
  });
}
