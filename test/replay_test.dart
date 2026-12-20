import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_round.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/exchange_manager.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/training/replay_answer_source.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

void main() {
  test('the same question seed reproduces the whole question sequence', () {
    final first = _generate(_loader(), 4242);
    final second = _generate(_loader(), 4242);

    expect(first.length, second.length);
    for (var index = 0; index < first.length; index++) {
      expect(first[index].callSign, second[index].callSign);
      expect(first[index].exchange, second[index].exchange);
      expect(first[index].pileupCallsigns, second[index].pileupCallsigns);
    }
  });

  test('changing the audio seed leaves the question sequence untouched', () {
    final resolved = TrainingDifficulty.standard.resolve(TrainingMode.run);
    final profileA = AudioTrainingEffects(
      AudioTrainingProfile.resolved(
        resolved: resolved,
        seeds: const TrainingSeeds(questionSeed: 3, audioSeed: 3),
        volume: 1,
      ),
    ).apply(_pcm());
    final profileB = AudioTrainingEffects(
      AudioTrainingProfile.resolved(
        resolved: resolved,
        seeds: const TrainingSeeds(questionSeed: 3, audioSeed: 999),
        volume: 1,
      ),
    ).apply(_pcm());

    expect(profileA, isNot(equals(profileB)));
  });

  test('recorded answers replay in order without recomputation', () {
    final events = <TrainingRunEvent>[
      const TrainingRunEvent(
        elapsedMs: 0,
        type: 'answer',
        answer: TrainingRecordedAnswer(
          callsign: 'A1AAA',
          exchange: '12',
          pileupCallsigns: ['A1AAA', 'B2BBB'],
        ),
        modeId: 'pileup',
      ),
      const TrainingRunEvent(
        elapsedMs: 1000,
        type: 'answer',
        answer: TrainingRecordedAnswer(
          callsign: 'C3CCC',
          exchange: '7',
          pileupCallsigns: ['C3CCC'],
        ),
        modeId: 'search-and-pounce',
      ),
    ];

    final source = ReplayAnswerSource.fromEvents(events);

    final first = source.generateAnswer();
    expect(first.callSign, 'A1AAA');
    expect(first.exchange, '12');
    expect(first.pileupCallsigns, ['A1AAA', 'B2BBB']);
    expect(first.mode, TrainingMode.pileup);

    final second = source.generateAnswer();
    expect(second.callSign, 'C3CCC');
    expect(second.isSearchAndPounce, isTrue);
  });

  test('recording source captures every served answer', () {
    final loader = _loader();
    final served = <String>[];
    final source = RecordingAnswerSource(
      _generator(loader, 11),
      (answer) => served.add(answer.callSign),
    );

    final generated = [
      for (var index = 0; index < 5; index++) source.generateAnswer(),
    ];

    expect(served, generated.map((answer) => answer.callSign).toList());
  });

  test('replay ends at the recording boundary without restarting the seed', () {
    final first = _generator(_loader(), 42).generateAnswer();
    final replay = ReplayAnswerSource([first]);
    expect(replay.generateAnswer(), same(first));
    expect(replay.isExhausted, isTrue);
    for (var i = 0; i < 2; i++) {
      expect(
        replay.generateAnswer,
        throwsA(
          isA<AnswerSourceExhausted>().having(
            (end) => end.reason,
            'reason',
            'replay_completed',
          ),
        ),
      );
    }
  });

  test('historical duplicate answers remain exact during replay', () {
    final first = _generator(_loader(), 42).generateAnswer();
    final replay = ReplayAnswerSource([first, first]);
    expect(replay.generateAnswer(), same(first));
    expect(replay.generateAnswer(), same(first));
    expect(replay.generateAnswer, throwsA(isA<AnswerSourceExhausted>()));
  });

  for (final mode in TrainingMode.values) {
    test('${mode.id} draws normalized targets without replacement', () {
      final loader = CallsignLoader()
        ..callSigns.addAll(['4X6ZM', ' 4x6zm ', '', 'K1ABC', 'JA1XYZ']);
      final source = ContestAnswerGenerator(
        callsignLoader: loader,
        contestType: _contestType(),
        profile: AnswerProfile(
          mode: mode,
          difficulty: TrainingDifficulty.advanced.resolve(mode),
        ),
        random: SessionRandom(42),
      );
      final seen = <String>{};
      for (var i = 0; i < 3; i++) {
        final answer = source.generateAnswer();
        expect(seen.intersection(answer.pileupCallsigns.toSet()), isEmpty);
        expect(
          answer.pileupCallsigns.toSet().length,
          answer.pileupCallsigns.length,
        );
        expect(seen.add(answer.callSign), isTrue);
      }
      expect(seen, {'4X6ZM', 'K1ABC', 'JA1XYZ'});
      expect(source.generateAnswer, throwsA(isA<AnswerSourceExhausted>()));
    });
  }

  test('small and empty callsign pools terminate instead of looping', () {
    for (final calls in <List<String>>[
      [],
      ['ONLY1'],
      ['ONLY1', 'ONLY2'],
    ]) {
      final source = _generator(CallsignLoader()..callSigns.addAll(calls), 1);
      for (var i = 0; i < calls.length; i++) {
        expect(
          source.generateAnswer().pileupCallsigns.length,
          calls.length - i,
        );
      }
      expect(source.generateAnswer, throwsA(isA<AnswerSourceExhausted>()));
    }
  });

  group('F1 归还被放弃的台', () {
    test('池非空时旧目标留在 PILE-UP 中但不是主音', () {
      final source = _generator(_loader(), 7);
      final abandoned = source.generateAnswer();

      final next = source.generateAnswer(requeueCallsign: abandoned.callSign);

      expect(next.callSign, isNot(abandoned.callSign));
      expect(next.pileupCallsigns.first, next.callSign);
      expect(
        next.pileupCallsigns.indexOf(abandoned.callSign),
        greaterThanOrEqualTo(1),
      );
      expect(next.pileupCallsigns.toSet().length, next.pileupCallsigns.length);
    });

    test('归还后可在后续轮次重新成为主目标', () {
      final source = _generator(
        CallsignLoader()..callSigns.addAll(['ONLY1', 'ONLY2']),
        7,
      );
      final abandoned = source.generateAnswer();

      final second = source.generateAnswer(requeueCallsign: abandoned.callSign);
      expect(second.callSign, 'ONLY2');
      expect(second.pileupCallsigns, ['ONLY2', 'ONLY1']);

      // The pool now holds only the requeued station again.
      final third = source.generateAnswer();
      expect(third.callSign, 'ONLY1');
      expect(source.generateAnswer, throwsA(isA<AnswerSourceExhausted>()));
    });

    test('池耗尽时归还者降级为主音，而不是结束序列', () {
      final source = _generator(CallsignLoader()..callSigns.add('ONLY1'), 7);
      final abandoned = source.generateAnswer();

      final next = source.generateAnswer(requeueCallsign: abandoned.callSign);

      expect(next.callSign, 'ONLY1');
      expect(next.pileupCallsigns, ['ONLY1']);
      // Without a requeue the pool is still exhausted.
      expect(source.generateAnswer, throwsA(isA<AnswerSourceExhausted>()));
    });

    test('Run 模式下归还只回池，不进入本轮混音列表', () {
      final source = ContestAnswerGenerator(
        callsignLoader: _loader(),
        contestType: _contestType(),
        profile: AnswerProfile(
          mode: TrainingMode.run,
          difficulty: TrainingDifficulty.advanced.resolve(TrainingMode.run),
        ),
        random: SessionRandom(7),
      );
      final abandoned = source.generateAnswer();

      final next = source.generateAnswer(requeueCallsign: abandoned.callSign);
      expect(next.callSign, isNot(abandoned.callSign));
      expect(next.pileupCallsigns, [next.callSign]);

      final later = [
        for (var i = 0; i < 4; i++) source.generateAnswer().callSign,
      ];
      expect(later, contains(abandoned.callSign));
      expect(later.toSet(), hasLength(4));
      expect(source.generateAnswer, throwsA(isA<AnswerSourceExhausted>()));
    });

    test('连续放弃：每次只归还当前目标，列表无重复', () {
      final source = _generator(_loader(), 7);
      final first = source.generateAnswer();
      final second = source.generateAnswer(requeueCallsign: first.callSign);

      final third = source.generateAnswer(requeueCallsign: second.callSign);

      expect(third.callSign, isNot(second.callSign));
      expect(third.pileupCallsigns.first, third.callSign);
      expect(third.pileupCallsigns.skip(1), contains(second.callSign));
      expect(
        third.pileupCallsigns.toSet().length,
        third.pileupCallsigns.length,
      );
    });

    test('归还呼号先归一化再比较与回池', () {
      final source = _generator(_loader(), 7);
      final abandoned = source.generateAnswer();

      final next = source.generateAnswer(
        requeueCallsign: ' ${abandoned.callSign.toLowerCase()} ',
      );

      expect(next.pileupCallsigns.skip(1), contains(abandoned.callSign));
    });

    test('回放忽略归还参数，按录制内容原样播放', () {
      final recorded = ContestAnswer(
        callSign: 'A1AAA',
        exchange: '12',
        pileup: const PileupRound(callsigns: ['A1AAA', 'B2BBB']),
        mode: TrainingMode.pileup,
      );
      final source = ReplayAnswerSource([recorded]);

      final served = source.generateAnswer(requeueCallsign: 'ZZ9ZZZ');

      expect(served.callSign, 'A1AAA');
      expect(served.pileupCallsigns, ['A1AAA', 'B2BBB']);
    });
  });

  group('F1 / F8 整批换新人（replacePileup）', () {
    CallsignLoader pool(int count) => CallsignLoader()
      ..callSigns.addAll([
        for (var index = 0; index < count; index++) 'T${index}ABC',
      ]);

    test('正常池：整批换新与上一批无重叠，且旧批全部回池', () {
      final source = _generator(pool(8), 11);
      final first = source.generateAnswer();
      expect(first.pileupCallsigns, hasLength(4));

      final next = source.generateAnswer(
        requeueCallsign: first.callSign,
        replacePileup: true,
      );

      expect(next.pileupCallsigns, hasLength(4));
      expect(
        next.pileupCallsigns.toSet().intersection(
          first.pileupCallsigns.toSet(),
        ),
        isEmpty,
        reason: 'a whole-batch replacement must not reuse anyone audible now',
      );
      expect(next.callSign, next.pileupCallsigns.first);

      // The abandoned batch went back into the pool, so later rounds can serve
      // it again instead of ending the run.
      final later = [
        for (var index = 0; index < 4; index++) source.generateAnswer(),
      ];
      final served = <String>{
        for (final answer in later) ...answer.pileupCallsigns,
      };
      expect(served.intersection(first.pileupCallsigns.toSet()), isNotEmpty);
    });

    test('小池：先抽全新台排在最前（主叫必新），再用回池的旧台补足', () {
      final source = _generator(pool(6), 5);
      final first = source.generateAnswer();
      expect(first.pileupCallsigns, hasLength(4));

      final next = source.generateAnswer(replacePileup: true);

      expect(next.pileupCallsigns, hasLength(4));
      expect(
        next.pileupCallsigns.toSet().length,
        next.pileupCallsigns.length,
        reason: 'no duplicates in the mixed small-pool batch',
      );
      final freshPrefix = next.pileupCallsigns.take(2);
      expect(
        freshPrefix.toSet().intersection(first.pileupCallsigns.toSet()),
        isEmpty,
        reason: 'the newly drawn callers lead, so the primary is always new',
      );
      expect(
        next.pileupCallsigns.skip(2).toSet(),
        first.pileupCallsigns.toSet().intersection(
          next.pileupCallsigns.skip(2).toSet(),
        ),
        reason:
            'the tail is filled from the abandoned batch returned to the pool',
      );
    });

    test('池完全耗尽：轮换旧批主叫，不抛 AnswerSourceExhausted', () {
      final source = _generator(pool(4), 3);
      final first = source.generateAnswer();
      expect(first.pileupCallsigns, hasLength(4));

      final next = source.generateAnswer(replacePileup: true);

      expect(next.callSign, isNot(first.callSign));
      expect(
        next.pileupCallsigns.toSet(),
        first.pileupCallsigns.toSet(),
        reason: 'with no pool left the batch is rotated instead of ending',
      );
      expect(next.pileupCallsigns.toSet().length, next.pileupCallsigns.length);
    });

    test('单台池：降级保留该台，不结束序列', () {
      final source = _generator(pool(1), 3);
      final first = source.generateAnswer();
      expect(first.pileupCallsigns, ['T0ABC']);

      final next = source.generateAnswer(replacePileup: true);

      expect(next.callSign, 'T0ABC');
      expect(next.pileupCallsigns, ['T0ABC']);
    });

    test('在途放弃：每次抽全新主叫，被放弃台固定在索引 1，不再乒乓', () {
      final source = _generator(pool(12), 9);
      final first = source.generateAnswer();
      final primaries = <String>{first.callSign};

      var previousPrimary = first.callSign;
      for (var index = 0; index < 3; index++) {
        final next = source.generateAnswer(requeueCallsign: previousPrimary);
        expect(
          next.callSign,
          isNot(previousPrimary),
          reason: 'repeated F1 must not ping-pong between two callers',
        );
        expect(
          next.pileupCallsigns[1],
          previousPrimary,
          reason: 'the abandoned caller stays audible in slot 1',
        );
        expect(
          next.pileupCallsigns.toSet().length,
          next.pileupCallsigns.length,
        );
        primaries.add(next.callSign);
        previousPrimary = next.callSign;
      }

      expect(
        primaries,
        hasLength(4),
        reason: 'every abandon brings a new lead',
      );
    });

    test('回放忽略 replacePileup，按录制内容原样播放', () {
      final recorded = ContestAnswer(
        callSign: 'A1AAA',
        exchange: '12',
        pileup: const PileupRound(callsigns: ['A1AAA', 'B2BBB']),
        mode: TrainingMode.pileup,
      );
      final source = ReplayAnswerSource([recorded]);

      final served = source.generateAnswer(replacePileup: true);

      expect(served.callSign, 'A1AAA');
      expect(served.pileupCallsigns, ['A1AAA', 'B2BBB']);
    });
  });

  group('Pile-up 持续队列（规则 4.B）与序列化', () {
    test('通联非主音台后仅消费该台，原主音与其他未通联台保留原序号继续呼叫', () {
      final source = _generator(_loader(), 19);
      final first = source.generateAnswer();
      expect(first.pileupCallsigns, hasLength(4));
      expect(first.pileupExchanges.keys.toSet(), first.pileupCallsigns.toSet());

      final workedNonPrimary = first.pileupCallsigns[1];
      final remainingFromFirst = [
        for (final call in first.pileupCallsigns)
          if (call != workedNonPrimary) call,
      ];

      final second = source.generateAnswer(workedCallsign: workedNonPrimary);
      expect(second.pileupCallsigns, isNot(contains(workedNonPrimary)));
      expect(second.pileupCallsigns.take(3), remainingFromFirst);
      expect(second.pileupCallsigns, hasLength(4));
      for (final call in remainingFromFirst) {
        expect(
          second.pileupExchanges[call],
          first.pileupExchanges[call],
          reason: 'unworked callers keep their original exchange across rounds',
        );
      }
      expect(second.callSign, first.callSign);
      expect(second.exchange, first.exchange);
    });

    test('TrainingRunEvent 序列化保留 pileupExchanges 且兼容无该字段的旧日志', () {
      const event = TrainingRunEvent(
        elapsedMs: 1200,
        type: 'answer',
        answer: TrainingRecordedAnswer(
          callsign: 'AB4LD',
          exchange: '208',
          pileupCallsigns: ['AB4LD', '2M0NZB'],
          pileupExchanges: {'AB4LD': '208', '2M0NZB': '519'},
        ),
        modeId: 'pileup',
      );
      final decoded = TrainingRunEvent.fromJson(event.toJson());
      expect(decoded.pileupExchanges, {'AB4LD': '208', '2M0NZB': '519'});

      final legacy = TrainingRunEvent.fromJson({
        'elapsedMs': 0,
        'type': 'answer',
        'callsign': 'AB4LD',
        'exchange': '208',
        'pileupCallsigns': ['AB4LD', '2M0NZB'],
        'modeId': 'pileup',
      });
      expect(legacy.pileupExchanges, isEmpty);
    });
  });

  test('legacy review json without dual seeds still decodes', () {
    final legacy = jsonEncode({
      'runId': 'run-1',
      'contestId': 'CQ-WPX',
      'contestName': 'CQ WPX SSB',
      'modeId': 'run',
      'difficultyId': 'standard',
      'seed': 7,
      'startedAt': DateTime.utc(2026).toIso8601String(),
      'endedAt': DateTime.utc(2026, 1, 1, 1).toIso8601String(),
      'qsoCount': 3,
      'correctCount': 2,
      'callsignErrors': 1,
      'exchangeErrors': 0,
      'score': 10,
    });

    final review = TrainingRunReview.decode(legacy);
    expect(review.metadata.questionSeed, 7);
    expect(review.metadata.audioSeed, 7);
    expect(review.metadata.appVersion, '');
    expect(review.accuracy, closeTo(2 / 3, 0.0001));
  });
}

CallsignLoader _loader() =>
    CallsignLoader()
      ..callSigns.addAll(const ['A1AAA', 'B2BBB', 'C3CCC', 'D4DDD', 'E5EEE']);

_FixedContestType _contestType() => _FixedContestType();

ContestAnswerGenerator _generator(CallsignLoader loader, int seed) =>
    ContestAnswerGenerator(
      callsignLoader: loader,
      contestType: _contestType(),
      profile: AnswerProfile(
        mode: TrainingMode.pileup,
        difficulty: TrainingDifficulty.advanced.resolve(TrainingMode.pileup),
      ),
      random: SessionRandom(seed),
    );

List<ContestAnswer> _generate(CallsignLoader loader, int seed) {
  final generator = _generator(loader, seed);
  return [
    for (var index = 0; index < loader.callSigns.length; index++)
      generator.generateAnswer(),
  ];
}

Uint8List _pcm() {
  final bytes = Uint8List(60 * 2);
  final data = ByteData.sublistView(bytes);
  for (var index = 0; index < 60; index++) {
    data.setInt16(index * 2, (index * 300) - 9000, Endian.little);
  }
  return bytes;
}

class _FixedExchangeManager implements ExchangeManager {
  @override
  String generateExchange(
    SessionRandom random, {
    required String callerCallsign,
  }) => random.nextExchange(3000).toString();

  @override
  String processExchange(String exchange) => exchange;
}

class _FixedContestType implements ContestType {
  final _exchange = _FixedExchangeManager();

  @override
  RegExp get allowExchangeRegex => RegExp('[0-9]');

  @override
  ExchangeManager get exchangeManager => _exchange;

  @override
  ScoreCalculator get scoreCalculator => throw UnimplementedError();

  @override
  String buildMyExchange(int qsoNumber) => qsoNumber.toString();

  @override
  String formatExchangeForAudio(String exchange) => exchange;
}
