import 'package:ssb_runner/training/listening_review/qso_result.dart';

/// Builds a [QsoResult] in tests without spelling out the nested value objects
/// on every call site.
QsoResult qsoResultFixture({
  int id = 0,
  String call = 'A1AAA',
  bool callCorrect = true,
  String exchange = '001',
  bool exchangeCorrect = true,
  String utc = '00:00',
  String corrections = '',
  String correctCall = '',
  String correctExchange = '',
  String? accentDir,
  String? phonicTypeId,
  List<String>? callPhonicDirs,
  List<String>? exchangePhonicDirs,
  bool hasCorrection = false,
  bool isPureDupe = false,
  bool isLegacy = false,
  bool canReplay = false,
  bool isMarked = false,
  String? exchangeReadText,
  String runId = '',
}) {
  return QsoResult(
    id: id,
    display: QsoResultDisplay(
      call: QsoResultField(data: call, isCorrect: callCorrect),
      exchange: QsoResultField(data: exchange, isCorrect: exchangeCorrect),
      utc: utc,
      corrections: corrections,
    ),
    replay: QsoResultReplay(
      correctCall: correctCall.isEmpty ? call : correctCall,
      correctExchange: correctExchange.isEmpty ? exchange : correctExchange,
      audio: QsoResultAudio(
        accentDir: accentDir,
        phonicTypeId: phonicTypeId,
        callPhonicDirs: callPhonicDirs,
        exchangePhonicDirs: exchangePhonicDirs,
      ),
      flags: QsoResultFlags(
        hasCorrection: hasCorrection,
        isPureDupe: isPureDupe,
        isLegacy: isLegacy,
        canReplay: canReplay,
      ),
    ),
    review: QsoReviewMeta(
      isMarked: isMarked,
      exchangeReadText: exchangeReadText,
      runId: runId,
    ),
  );
}
