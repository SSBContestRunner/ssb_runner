import 'package:ssb_runner/common/time_format.dart';
import 'package:ssb_runner/contest_run/qso_duplicates.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';

/// Maps database rows to the view model, marking duplicates and corrections
/// against the rows that count for the run.
List<QsoResult> qsoResultsFromRecords(
  List<QsoTableData> qsos, {
  bool sessionIdle = true,
}) {
  final countedIds = uniqueQsos(qsos).map((qso) => qso.id).toSet();
  return [
    for (final qso in qsos)
      _resultFor(qso, countedIds, sessionIdle: sessionIdle),
  ];
}

QsoResult _resultFor(
  QsoTableData qso,
  Set<int> countedIds, {
  required bool sessionIdle,
}) {
  final callWrong = qso.callsign != qso.callsignCorrect;
  final exchangeWrong = qso.exchange != qso.exchangeCorrect;
  final hasCorrection = callWrong || exchangeWrong;
  final isDupe = !countedIds.contains(qso.id);
  final isLegacy = _isLegacy(qso);

  return QsoResult(
    id: qso.id,
    display: QsoResultDisplay(
      call: QsoResultField(data: qso.callsign, isCorrect: !callWrong),
      exchange: QsoResultField(data: qso.exchange, isCorrect: !exchangeWrong),
      utc: formatDuration(Duration(seconds: qso.utcInSeconds)),
      corrections: _correctionsFor(
        qso,
        isDupe: isDupe,
        callWrong: callWrong,
        exchangeWrong: exchangeWrong,
      ),
    ),
    replay: QsoResultReplay(
      correctCall: qso.callsignCorrect,
      correctExchange: qso.exchangeCorrect,
      audio: QsoResultAudio(
        accentDir: qso.accentDir,
        phonicTypeId: qso.phonicType,
        callPhonicDirs: _parsePhonicDirs(qso.callPhonicDirs),
        exchangePhonicDirs: _parsePhonicDirs(qso.exchangePhonicDirs),
      ),
      flags: QsoResultFlags(
        hasCorrection: hasCorrection,
        isPureDupe: isDupe && !hasCorrection,
        isLegacy: isLegacy,
        canReplay: sessionIdle && hasCorrection && !isLegacy,
      ),
    ),
    review: QsoReviewMeta(
      isMarked: qso.isMarked,
      exchangeReadText: qso.exchangeReadText,
      runId: qso.runId,
    ),
  );
}

/// Rows written before the replay metadata existed cannot be replayed when
/// they lack the accent or phonic context entirely.
bool _isLegacy(QsoTableData qso) {
  if (qso.accentDir == null || qso.phonicType == null) {
    return true;
  }
  if (qso.callPhonicDirs == null && qso.exchangePhonicDirs == null) {
    return true;
  }
  return qso.callsignCorrect.trim().isEmpty ||
      qso.exchangeCorrect.trim().isEmpty;
}

String _correctionsFor(
  QsoTableData qso, {
  required bool isDupe,
  required bool callWrong,
  required bool exchangeWrong,
}) {
  return [
    if (isDupe) 'DUPE',
    if (callWrong) qso.callsignCorrect,
    if (exchangeWrong) qso.exchangeCorrect,
  ].join(' ');
}

List<String>? _parsePhonicDirs(String? raw) {
  if (raw == null || raw.isEmpty) {
    return null;
  }
  return raw.split(',');
}
