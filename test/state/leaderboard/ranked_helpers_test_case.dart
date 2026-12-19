import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_pow.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_time_anchor.dart';

void main() {
  group('ranked PoW', () {
    test('difficulty 0 solves at counter 0', () {
      final solution = solveRankedPow(challenge: 'tok', difficultyBits: 0);
      expect(solution.nonce, '0');
      expect(solution.attempts, 1);
      expect(
        verifyRankedPow(challenge: 'tok', nonce: '0', difficultyBits: 0),
        isTrue,
      );
    });

    test('difficulty 1 and 4 produce verifiable solutions', () {
      for (final bits in <int>[1, 4]) {
        final solution = solveRankedPow(
          challenge: 'abc.def',
          difficultyBits: bits,
        );
        expect(solution.attempts, greaterThan(0));
        expect(
          verifyRankedPow(
            challenge: 'abc.def',
            nonce: solution.nonce,
            difficultyBits: bits,
          ),
          isTrue,
        );
      }
      expect(
        verifyRankedPow(challenge: 'abc.def', nonce: '1', difficultyBits: 256),
        isFalse,
      );
    });

    test('verifies a digest whose first byte is zero', () {
      String? nonce;
      for (var counter = 0; counter < 4096; counter++) {
        final digest = sha256.convert(utf8.encode('zero-token:$counter')).bytes;
        if (digest.first == 0) {
          nonce = counter.toString();
          break;
        }
      }
      expect(nonce, isNotNull);
      expect(
        verifyRankedPow(
          challenge: 'zero-token',
          nonce: nonce!,
          difficultyBits: 8,
        ),
        isTrue,
      );
    });

    test('exhausts the attempt budget', () {
      expect(
        () => solveRankedPow(
          challenge: 'tok',
          difficultyBits: 256,
          maxAttempts: 2,
        ),
        throwsA(
          isA<RankedPowException>().having(
            (error) => error.error,
            'error',
            RankedPowError.exhausted,
          ),
        ),
      );
    });

    test('rejects malformed challenges, difficulty and nonce', () {
      for (final challenge in <String>['', ' ', 'bad token', 'line\nfeed']) {
        expect(
          () => solveRankedPow(challenge: challenge, difficultyBits: 1),
          throwsA(
            isA<RankedPowException>().having(
              (error) => error.error,
              'error',
              RankedPowError.invalidChallenge,
            ),
          ),
        );
      }
      expect(
        () => solveRankedPow(challenge: 'a' * 4097, difficultyBits: 1),
        throwsA(
          isA<RankedPowException>().having(
            (error) => error.error,
            'error',
            RankedPowError.invalidChallenge,
          ),
        ),
      );
      expect(
        () => solveRankedPow(challenge: 'tok', difficultyBits: -1),
        throwsA(
          isA<RankedPowException>().having(
            (error) => error.error,
            'error',
            RankedPowError.invalidDifficulty,
          ),
        ),
      );
      expect(
        () => solveRankedPow(challenge: 'tok', difficultyBits: 257),
        throwsA(
          isA<RankedPowException>().having(
            (error) => error.error,
            'error',
            RankedPowError.invalidDifficulty,
          ),
        ),
      );
      expect(kMaxPowDifficultyBits, 256);
      expect(kDefaultPowMaxAttempts, greaterThan(1000));
      expect(
        () =>
            solveRankedPow(challenge: 'tok', difficultyBits: 1, maxAttempts: 0),
        throwsA(isA<RankedPowException>()),
      );
      expect(
        () => verifyRankedPow(
          challenge: 'tok',
          nonce: 'not-a-number',
          difficultyBits: 1,
        ),
        throwsA(
          isA<RankedPowException>().having(
            (error) => error.error,
            'error',
            RankedPowError.invalidNonce,
          ),
        ),
      );
      expect(
        () => verifyRankedPow(challenge: '', nonce: '0', difficultyBits: 0),
        throwsA(isA<RankedPowException>()),
      );
      const exception = RankedPowException(RankedPowError.invalidNonce, 'bad');
      expect(exception.toString(), contains('invalidNonce'));
    });
  });

  group('RankedTimeAnchor', () {
    test('maps the midpoint and rounds uncertainty up', () {
      final anchor = RankedTimeAnchor(
        server: const RankedServerStart(startedAt: 5000, serverNow: 5080),
        monotonic: const RankedMonotonicSample(
          sendMonoMs: 1000,
          recvMonoMs: 1200,
        ),
      );
      expect(anchor.rttMs, 200);
      expect(anchor.midpointMonoMs, 1100);
      expect(anchor.localAnchorMs, 1020);
      expect(anchor.uncertaintyMs, 100);
      expect(anchor.withinTolerance, isTrue);
      expect(anchor.elapsedAt(1500), 480);
      expect(anchor.atMsFor(1500), 480);
      expect(anchor.atMsFor(1000), 0);
      expect(anchor.monoMsForServerMs(6000), 2020);
      expect(anchor.startedAt, 5000);
      expect(anchor.serverNow, 5080);
      expect(anchor.sendMonoMs, 1000);
      expect(anchor.recvMonoMs, 1200);
    });

    test('zero RTT anchor and 65000/65001 first window boundary', () {
      final anchor = RankedTimeAnchor(
        server: const RankedServerStart(startedAt: 1000, serverNow: 1000),
        monotonic: const RankedMonotonicSample(
          sendMonoMs: 500,
          recvMonoMs: 500,
        ),
      );
      expect(anchor.rttMs, 0);
      expect(anchor.uncertaintyMs, 0);
      expect(anchor.localAnchorMs, 500);
      expect(anchor.canServeFirstQuestion(500 + 65000), isTrue);
      expect(anchor.canServeFirstQuestion(500 + 65001), isFalse);
      expect(anchor.canServeFirstQuestion(499), isFalse);
    });

    test('RTT 2000 crossing counts timer precision in the budget', () {
      final anchor = RankedTimeAnchor(
        server: const RankedServerStart(startedAt: 1000, serverNow: 1040),
        monotonic: const RankedMonotonicSample(
          sendMonoMs: 1000,
          recvMonoMs: 3000,
        ),
        timerPrecisionMs: 5,
      );
      expect(anchor.rttMs, 2000);
      expect(anchor.localAnchorMs, 1960);
      expect(anchor.uncertaintyMs, 1005);
      expect(anchor.withinTolerance, isTrue);
    });

    test('budget above 5000 fails tolerance and first-window margin', () {
      final over = RankedTimeAnchor(
        server: const RankedServerStart(startedAt: 1000, serverNow: 1000),
        monotonic: const RankedMonotonicSample(
          sendMonoMs: 1000,
          recvMonoMs: 11001,
        ),
      );
      expect(over.uncertaintyMs, 5001);
      expect(over.withinTolerance, isFalse);
      final tight = RankedTimeAnchor(
        server: const RankedServerStart(startedAt: 1000, serverNow: 1000),
        monotonic: const RankedMonotonicSample(
          sendMonoMs: 1000,
          recvMonoMs: 3000,
        ),
      );
      expect(tight.uncertaintyMs, 1000);
      expect(tight.canServeFirstQuestion(2000 + 64000), isTrue);
      expect(tight.canServeFirstQuestion(2000 + 64001), isFalse);
    });

    test(
      'rejects negative rtt, negative precision and inverted server time',
      () {
        expect(
          () => RankedTimeAnchor(
            server: const RankedServerStart(startedAt: 10, serverNow: 10),
            monotonic: const RankedMonotonicSample(
              sendMonoMs: 20,
              recvMonoMs: 10,
            ),
          ),
          throwsA(
            isA<RankedTimeAnchorException>().having(
              (error) => error.error,
              'error',
              RankedTimeAnchorError.negativeRoundTrip,
            ),
          ),
        );
        expect(
          () => RankedTimeAnchor(
            server: const RankedServerStart(startedAt: 10, serverNow: 10),
            monotonic: const RankedMonotonicSample(
              sendMonoMs: 10,
              recvMonoMs: 10,
            ),
            timerPrecisionMs: -1,
          ),
          throwsA(
            isA<RankedTimeAnchorException>().having(
              (error) => error.error,
              'error',
              RankedTimeAnchorError.negativePrecision,
            ),
          ),
        );
        expect(
          () => RankedTimeAnchor(
            server: const RankedServerStart(startedAt: 20, serverNow: 10),
            monotonic: const RankedMonotonicSample(
              sendMonoMs: 10,
              recvMonoMs: 10,
            ),
          ),
          throwsA(
            isA<RankedTimeAnchorException>().having(
              (error) => error.error,
              'error',
              RankedTimeAnchorError.invalidServerTime,
            ),
          ),
        );
        expect(
          () => RankedTimeAnchor(
            server: const RankedServerStart(startedAt: -1, serverNow: 10),
            monotonic: const RankedMonotonicSample(
              sendMonoMs: 10,
              recvMonoMs: 10,
            ),
          ),
          throwsA(isA<RankedTimeAnchorException>()),
        );
        expect(
          const RankedTimeAnchorException(
            RankedTimeAnchorError.negativeRoundTrip,
            'bad',
          ).toString(),
          contains('negativeRoundTrip'),
        );
        expect(kClockToleranceMs, 5000);
      },
    );
  });
}
