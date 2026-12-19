import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:test/test.dart';

import 'test_support.dart';

void main() {
  final vectors = loadVectors();
  final small = packFromVectors(vectors, 'small');
  const issuedAt = 1767225600000;
  const startedAt = 1767225601000;
  const expiresAt = 1767227490000;
  const now = 1767227401000;

  TimelineInput input({
    int? start = startedAt,
    int finish = kDurationMs,
    int currentTime = now,
    List<ServedEvent> served = const <ServedEvent>[
      ServedEvent(ordinal: 0, atMs: 1200),
    ],
    List<AnswerEvent> answers = const <AnswerEvent>[],
    String? ticketPackHash,
    String? payloadPackHash,
    int durationMs = kDurationMs,
  }) {
    return TimelineInput(
      issuedAt: issuedAt,
      startedAt: start,
      expiresAt: expiresAt,
      now: currentTime,
      finishedAtMs: finish,
      served: served,
      answers: answers,
      pack: small,
      ticketPackHash: ticketPackHash,
      payloadPackHash: payloadPackHash,
      durationMs: durationMs,
    );
  }

  group('timeline extra cases', () {
    test('accepts matching pack hashes', () {
      final result = validateTimeline(
        input(ticketPackHash: small.packHash, payloadPackHash: small.packHash),
      );
      expect(result.ok, isTrue);
      expect(result.code, isNull);
    });

    test('rejects payload/ticket pack hash mismatch', () {
      final result = validateTimeline(
        input(ticketPackHash: small.packHash, payloadPackHash: 'f' * 64),
      );
      expect(result.ok, isFalse);
      expect(result.code, kTimelineCodePackHashMismatch);
    });

    test('rejects ticket hash that disagrees with the loaded pack', () {
      final result = validateTimeline(input(ticketPackHash: 'f' * 64));
      expect(result.code, kTimelineCodeServerIntegrity);
    });

    test('rejects payload hash that disagrees with the loaded pack', () {
      final result = validateTimeline(input(payloadPackHash: 'f' * 64));
      expect(result.code, kTimelineCodePackHashMismatch);
    });

    test('rejects empty served list', () {
      final result = validateTimeline(input(served: const <ServedEvent>[]));
      expect(result.code, kTimelineCodeEventInvalid);
    });

    test('rejects served longer than the pack', () {
      final served = <ServedEvent>[
        for (var i = 0; i < 7; i++)
          ServedEvent(ordinal: i, atMs: 1200 + i * 2000),
      ];
      final result = validateTimeline(input(served: served));
      expect(result.code, kTimelineCodeEventInvalid);
    });

    test('accepts the exact wall clock lower bound', () {
      final result = validateTimeline(
        input(
          currentTime: startedAt + kDurationMs - kClockToleranceMs,
          answers: const <AnswerEvent>[AnswerEvent(ordinal: 0, atMs: 1800)],
        ),
      );
      expect(result.ok, isTrue);
    });

    test('rejects unsorted or duplicate answer ordinals', () {
      final duplicate = validateTimeline(
        input(
          served: const <ServedEvent>[
            ServedEvent(ordinal: 0, atMs: 1200),
            ServedEvent(ordinal: 1, atMs: 3000),
          ],
          answers: const <AnswerEvent>[
            AnswerEvent(ordinal: 0, atMs: 1800),
            AnswerEvent(ordinal: 0, atMs: 2500),
          ],
        ),
      );
      expect(duplicate.code, kTimelineCodeEventInvalid);
      final descending = validateTimeline(
        input(
          served: const <ServedEvent>[
            ServedEvent(ordinal: 0, atMs: 1200),
            ServedEvent(ordinal: 1, atMs: 3000),
          ],
          answers: const <AnswerEvent>[
            AnswerEvent(ordinal: 1, atMs: 3700),
            AnswerEvent(ordinal: 0, atMs: 2000),
          ],
        ),
      );
      expect(descending.code, kTimelineCodeEventInvalid);
    });

    test('rejects negative served timestamps and invalid finishedAtMs', () {
      final negative = validateTimeline(
        input(served: const <ServedEvent>[ServedEvent(ordinal: 0, atMs: -1)]),
      );
      expect(negative.code, kTimelineCodeEventInvalid);
      final wrongFinish = validateTimeline(input(finish: kDurationMs + 1));
      expect(wrongFinish.code, kTimelineCodeTimelineInvalid);
    });

    test('rejects served gap with missing pack item bound', () {
      final result = validateTimeline(
        input(
          served: const <ServedEvent>[
            ServedEvent(ordinal: 0, atMs: 1200),
            ServedEvent(ordinal: 1, atMs: 2399),
          ],
        ),
      );
      expect(result.code, kTimelineCodeTimelineInvalid);
    });

    test('server_integrity for start anchor outside the grace window', () {
      expect(
        validateTimeline(input(start: issuedAt - 1)).code,
        kTimelineCodeServerIntegrity,
      );
      expect(
        validateTimeline(input(start: issuedAt + kStartGraceMs + 1)).code,
        kTimelineCodeServerIntegrity,
      );
      expect(
        validateTimeline(
          input(
            start: issuedAt + kStartGraceMs,
            currentTime: issuedAt + kStartGraceMs + kDurationMs,
          ),
        ).ok,
        isTrue,
      );
    });
  });
}
