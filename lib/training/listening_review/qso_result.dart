import 'package:ssb_runner/training/listening_review/qso_result_fields.dart';

export 'package:ssb_runner/training/listening_review/qso_result_fields.dart';

/// Review-only metadata that does not belong to the score display.
class QsoReviewMeta {
  const new({this.isMarked = false, this.exchangeReadText, this.runId = ''});

  final bool isMarked;
  final String? exchangeReadText;
  final String runId;
}

class QsoResult {
  const new({
    required this.display,
    required this.replay,
    this.id = 0,
    this.review = const QsoReviewMeta(),
  });

  /// What the table renders: the heard values and their correction state.
  final QsoResultDisplay display;

  /// The values and metadata a voice replay needs.
  final QsoResultReplay replay;

  final int id;
  final QsoReviewMeta review;

  QsoResultField get call => display.call;

  QsoResultField get exchange => display.exchange;

  String get utc => display.utc;

  String get corrections => display.corrections;

  String get rst => display.rst;

  String get correctCall => replay.correctCall;

  String get correctExchange => replay.correctExchange;

  String? get accentDir => replay.audio.accentDir;

  String? get phonicTypeId => replay.audio.phonicTypeId;

  List<String>? get callPhonicDirs => replay.audio.callPhonicDirs;

  List<String>? get exchangePhonicDirs => replay.audio.exchangePhonicDirs;

  bool get hasCorrection => replay.flags.hasCorrection;

  bool get isPureDupe => replay.flags.isPureDupe;

  bool get isLegacy => replay.flags.isLegacy;

  bool get canReplay => replay.flags.canReplay;

  bool get isMarked => review.isMarked;

  String? get exchangeReadText => review.exchangeReadText;

  String get runId => review.runId;

  bool get hasError => !call.isCorrect || !exchange.isCorrect;

  /// Serial number announced by the station (correct value when known).
  String get serial =>
      correctExchange.isNotEmpty ? correctExchange : exchange.data;

  /// Callsign used by the replay; empty when the row predates the replay
  /// metadata.
  String get replayCallsign => correctCall;

  QsoResult copyWithReview({bool? isMarked, String? exchangeReadText}) =>
      QsoResult(
        id: id,
        display: display,
        replay: replay,
        review: QsoReviewMeta(
          isMarked: isMarked ?? review.isMarked,
          exchangeReadText: exchangeReadText ?? review.exchangeReadText,
          runId: review.runId,
        ),
      );
}
