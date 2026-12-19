import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:test/test.dart';

import 'test_support.dart';

void main() {
  final vectors = loadVectors();
  final small = packFromVectors(vectors, 'small');

  group('settleVerified unit cases', () {
    test('invalid callsign normalization counts as NIL, not a penalty', () {
      final result = settleVerified(
        pack: small,
        stationContinent: 'AS',
        served: const <ServedEvent>[ServedEvent(ordinal: 0, atMs: 1200)],
        answers: const <AnswerEvent>[
          AnswerEvent(ordinal: 0, atMs: 1800, callsign: 'JA1!', exchange: '1'),
        ],
      );
      expect(result.verifiedScore, 0);
      expect(result.penalizedBase, 0);
      expect(result.penalizedCount, 0);
      expect(result.nilCount, 1);
      expect(result.dedupedAnswerOrdinals, <int>[0]);
      expect(result.maxScoreForServed, 1);
    });

    test('invalid exchange normalization on a correct callsign is NIL', () {
      final result = settleVerified(
        pack: small,
        stationContinent: 'AS',
        served: const <ServedEvent>[ServedEvent(ordinal: 0, atMs: 1200)],
        answers: const <AnswerEvent>[
          AnswerEvent(
            ordinal: 0,
            atMs: 1800,
            callsign: 'JA1ABC',
            exchange: '12A',
          ),
        ],
      );
      expect(result.verifiedScore, 0);
      expect(result.penalizedBase, 0);
      expect(result.nilCount, 1);
      expect(result.verifiedQsoCount, 0);
    });

    test('preserves normalization equivalence and prefix multipliers', () {
      final result = settleVerified(
        pack: small,
        stationContinent: 'AS',
        served: const <ServedEvent>[
          ServedEvent(ordinal: 0, atMs: 1200),
          ServedEvent(ordinal: 3, atMs: 3000),
          ServedEvent(ordinal: 5, atMs: 5000),
        ],
        answers: const <AnswerEvent>[
          AnswerEvent(
            ordinal: 0,
            atMs: 1800,
            callsign: ' ja1abc ',
            exchange: '001',
          ),
          AnswerEvent(
            ordinal: 3,
            atMs: 3600,
            callsign: 'JA2XYZ',
            exchange: '4',
          ),
          AnswerEvent(
            ordinal: 5,
            atMs: 5600,
            callsign: 'K1ABC',
            exchange: '0006',
          ),
        ],
      );
      // Same continent: JA1ABC and JA2XYZ are same-continent (base 1 each),
      // K1ABC is cross-continent (base 3); distinct prefixes JA1, JA2, K1 = 3.
      expect(result.correctBase, 5);
      expect(result.correctMultipliers, 3);
      expect(result.verifiedScore, 15);
      expect(result.verifiedQsoCount, 3);
      expect(result.maxScoreForServed, 15);
      expect(result.hasIntegrityFailure, isFalse);
    });

    test('upper bound helper matches the absolute ceiling', () {
      expect(absoluteScoreUpperBound(packLength: 6), 108);
      expect(absoluteScoreUpperBound(packLength: 6, servedCount: 2), 12);
      expect(() => absoluteScoreUpperBound(packLength: -1), throwsRangeError);
      expect(
        () => absoluteScoreUpperBound(packLength: 6, servedCount: -1),
        throwsRangeError,
      );
    });

    test('flags integrity failures and validates inputs', () {
      final cross = settleVerified(
        pack: small,
        stationContinent: 'EU',
        served: const <ServedEvent>[
          ServedEvent(ordinal: 0, atMs: 1200),
          ServedEvent(ordinal: 1, atMs: 3000),
          ServedEvent(ordinal: 2, atMs: 5000),
          ServedEvent(ordinal: 3, atMs: 7000),
          ServedEvent(ordinal: 4, atMs: 9000),
          ServedEvent(ordinal: 5, atMs: 11000),
        ],
        answers: const <AnswerEvent>[
          AnswerEvent(
            ordinal: 0,
            atMs: 1800,
            callsign: 'JA1ABC',
            exchange: '1',
          ),
          AnswerEvent(ordinal: 1, atMs: 3700, callsign: 'W1AW', exchange: '2'),
          AnswerEvent(
            ordinal: 2,
            atMs: 5500,
            callsign: 'DL1ABC',
            exchange: '3',
          ),
          AnswerEvent(
            ordinal: 3,
            atMs: 7650,
            callsign: 'JA2XYZ',
            exchange: '4',
          ),
          AnswerEvent(
            ordinal: 4,
            atMs: 9550,
            callsign: 'VK2ABC',
            exchange: '5',
          ),
          AnswerEvent(
            ordinal: 5,
            atMs: 11620,
            callsign: 'K1ABC',
            exchange: '6',
          ),
        ],
      );
      expect(cross.verifiedScore, 96);
      expect(cross.maxScoreForServed, 96);
      expect(cross.servedBoundExceedsPackMaxScore, isTrue);
      expect(cross.scoreExceedsServedBound, isFalse);
      expect(cross.exceedsAbsoluteUpperBound, isFalse);
      expect(cross.hasIntegrityFailure, isTrue);

      expect(
        () => settleVerified(
          pack: small,
          stationContinent: 'XX',
          served: const <ServedEvent>[],
          answers: const <AnswerEvent>[],
        ),
        throwsArgumentError,
      );
      expect(
        () => settleVerified(
          pack: small,
          stationContinent: 'AS',
          served: const <ServedEvent>[ServedEvent(ordinal: 9, atMs: 0)],
          answers: const <AnswerEvent>[],
        ),
        throwsArgumentError,
      );
      expect(
        () => settleVerified(
          pack: small,
          stationContinent: 'AS',
          served: const <ServedEvent>[ServedEvent(ordinal: 0, atMs: 0)],
          answers: const <AnswerEvent>[AnswerEvent(ordinal: 9, atMs: 1)],
        ),
        throwsArgumentError,
      );
    });
  });
}
