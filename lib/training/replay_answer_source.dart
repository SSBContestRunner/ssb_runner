import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_round.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Serves recorded answers exactly, including historical duplicates. The end
/// of the recording ends replay; reseeding here would restart at question one.
class ReplayAnswerSource implements AnswerSource {
  new(List<ContestAnswer> answers) : _answers = List.unmodifiable(answers);
  factory fromEvents(List<TrainingRunEvent> events) {
    final answers = events
        .where((event) => event.type == 'answer')
        .map(
          (event) => ContestAnswer(
            callSign: event.callsign,
            exchange: event.exchange,
            pileup: PileupRound(
              callsigns: event.pileupCallsigns,
              exchanges: event.pileupExchanges,
            ),
            mode: TrainingMode.fromId(event.modeId),
          ),
        )
        .toList();
    return ReplayAnswerSource(answers);
  }

  final List<ContestAnswer> _answers;
  int _index = 0;

  int get length => _answers.length;
  bool get isExhausted => _index >= _answers.length;

  @override
  ContestAnswer generateAnswer({
    String? requeueCallsign,
    String? workedCallsign,
    bool replacePileup = false,
  }) {
    // The recording already reflects the requeue, worked caller and any
    // whole-batch replacement: the served pileup list was recorded live for
    // each round, so replay returns it verbatim.
    if (_index < _answers.length) {
      return _answers[_index++];
    }
    throw const AnswerSourceExhausted('replay_completed');
  }
}

/// Records every served answer through `onAnswer` before returning it, for
/// both live generation and replay.
class RecordingAnswerSource implements AnswerSource {
  new(this._inner, this._onAnswer);

  final AnswerSource _inner;
  final void Function(ContestAnswer answer)? _onAnswer;

  @override
  ContestAnswer generateAnswer({
    String? requeueCallsign,
    String? workedCallsign,
    bool replacePileup = false,
  }) {
    final answer = _inner.generateAnswer(
      requeueCallsign: requeueCallsign,
      workedCallsign: workedCallsign,
      replacePileup: replacePileup,
    );
    _onAnswer?.call(answer);
    return answer;
  }
}
