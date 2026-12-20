import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/exchange_manager.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_profile.dart';

void main() {
  test('an exhausted pool still serves the abandoned station in Run mode', () {
    final generator = _generator(
      calls: const ['K1ABC'],
      mode: TrainingMode.run,
    );
    expect(generator.generateAnswer().callSign, 'K1ABC');

    final replayed = generator.generateAnswer(requeueCallsign: 'k1abc');

    expect(replayed.callSign, 'K1ABC');
    expect(replayed.mode, TrainingMode.run);
    expect(replayed.pileupCallsigns, ['K1ABC']);
    expect(replayed.pileupExchanges, {'K1ABC': replayed.exchange});
    expect(replayed.isSearchAndPounce, isFalse);
  });

  test('an exhausted pool without an abandoned station ends the sequence', () {
    final generator = _generator(calls: const ['K1ABC'], mode: TrainingMode.run)
      ..generateAnswer();

    expect(
      generator.generateAnswer,
      throwsA(
        isA<AnswerSourceExhausted>()
            .having((e) => e.reason, 'reason', 'callsign_pool_exhausted')
            .having(
              (e) => e.toString(),
              'toString',
              contains('callsign_pool_exhausted'),
            ),
      ),
    );
  });

  test(
    'a requeued caller outside the active pile-up joins as an interferer',
    () {
      final generator = _generator(
        calls: const ['K1ABC', 'K2ABC', 'K3ABC'],
        mode: TrainingMode.pileup,
      );
      final first = generator.generateAnswer();
      expect(first.pileupCallsigns, hasLength(2));

      final next = generator.generateAnswer(requeueCallsign: 'X9XX');

      expect(next.pileupCallsigns, hasLength(2));
      expect(
        next.pileupCallsigns[1],
        'X9XX',
        reason: 'the abandoned caller stays audible behind a fresh primary',
      );
      expect(next.callSign, next.pileupCallsigns.first);
      expect(next.callSign, isNot(first.callSign));
      expect(next.pileupExchanges.keys, next.pileupCallsigns);
    },
  );

  test('working a non-primary caller removes only that caller', () {
    final generator = _generator(
      calls: const ['K1ABC', 'K2ABC', 'K3ABC', 'K4ABC'],
      mode: TrainingMode.pileup,
    );
    final first = generator.generateAnswer();
    expect(first.pileupCallsigns.length, greaterThanOrEqualTo(2));

    final worked = first.pileupCallsigns[1];
    final others = [
      for (final call in first.pileupCallsigns)
        if (call != worked) call,
    ];

    final next = generator.generateAnswer(workedCallsign: worked);

    expect(next.pileupCallsigns, isNot(contains(worked)));
    for (final call in others) {
      expect(next.pileupCallsigns, contains(call));
    }
  });

  test('a requeued caller already in the active pile-up is reused, not '
      'duplicated', () {
    final generator = _generator(
      calls: const ['K1ABC', 'K2ABC', 'K3ABC'],
      mode: TrainingMode.pileup,
    );
    final first = generator.generateAnswer();

    final next = generator.generateAnswer(
      requeueCallsign: first.pileupCallsigns[1],
    );

    expect(
      next.pileupCallsigns.toSet(),
      hasLength(next.pileupCallsigns.length),
    );
  });

  test('discard skip consumes the abandoned callsign without requeue', () {
    final generator = _generator(
      calls: const ['K1ABC', 'K2ABC'],
      mode: TrainingMode.run,
      skipPolicy: SkipPolicy.discard,
    );
    final first = generator.generateAnswer();

    final second = generator.generateAnswer(requeueCallsign: first.callSign);

    expect(second.callSign, isNot(first.callSign));
    expect(generator.generateAnswer, throwsA(isA<AnswerSourceExhausted>()));
  });

  test('discard skip in a single-call pool ends instead of reusing', () {
    final generator = _generator(
      calls: const ['K1ABC'],
      mode: TrainingMode.run,
      skipPolicy: SkipPolicy.discard,
    )..generateAnswer();

    expect(
      () => generator.generateAnswer(requeueCallsign: 'K1ABC'),
      throwsA(isA<AnswerSourceExhausted>()),
    );
  });

  test('discard skip in pile-up drops the whole active batch', () {
    final generator = _generator(
      calls: const ['K1ABC', 'K2ABC', 'K3ABC', 'K4ABC'],
      mode: TrainingMode.pileup,
      skipPolicy: SkipPolicy.discard,
    );
    final first = generator.generateAnswer();

    final next = generator.generateAnswer(
      requeueCallsign: first.pileupCallsigns.first,
    );

    for (final call in first.pileupCallsigns) {
      expect(next.pileupCallsigns, isNot(contains(call)));
    }
    expect(
      next.pileupCallsigns.toSet(),
      hasLength(next.pileupCallsigns.length),
    );
    expect(
      () =>
          generator.generateAnswer(requeueCallsign: next.pileupCallsigns.first),
      throwsA(isA<AnswerSourceExhausted>()),
    );
  });

  test('discard skip with replacePileup never returns old callers', () {
    final generator = _generator(
      calls: const ['K1ABC', 'K2ABC', 'K3ABC', 'K4ABC'],
      mode: TrainingMode.pileup,
      skipPolicy: SkipPolicy.discard,
    );
    final first = generator.generateAnswer();

    final next = generator.generateAnswer(replacePileup: true);

    expect(first.pileupCallsigns, hasLength(2));
    for (final call in first.pileupCallsigns) {
      expect(next.pileupCallsigns, isNot(contains(call)));
    }
  });
}

ContestAnswerGenerator _generator({
  required List<String> calls,
  required TrainingMode mode,
  SkipPolicy skipPolicy = SkipPolicy.requeue,
}) {
  final loader = CallsignLoader()..callSigns.addAll(calls);
  return ContestAnswerGenerator(
    callsignLoader: loader,
    contestType: _FixedContestType(),
    profile: AnswerProfile(
      mode: mode,
      difficulty: TrainingDifficulty.beginner.resolve(mode),
      skipPolicy: skipPolicy,
    ),
    random: SessionRandom(7),
  );
}

class _FixedContestType implements ContestType {
  final _exchange = _FixedExchangeManager();

  @override
  RegExp get allowExchangeRegex => RegExp('[0-9]');

  @override
  ExchangeManager get exchangeManager => _exchange;

  @override
  ScoreCalculator get scoreCalculator => _FixedScoreCalculator();

  @override
  String buildMyExchange(int qsoNumber) => qsoNumber.toString();

  @override
  String formatExchangeForAudio(String exchange) => exchange;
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

class _FixedScoreCalculator implements ScoreCalculator {
  @override
  String get stationCallsign => 'A1AAA';

  @override
  CorrectnessType calculateCorrectness(QsoTableData submitQso) => Correct();

  @override
  ScoreData calculateScore(List<QsoTableData> qsos) => ScoreData.initial();
}
