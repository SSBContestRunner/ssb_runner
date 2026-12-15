import 'package:ssb_runner/common/time_format.dart';
import 'package:ssb_runner/contest_run/qso_duplicates.dart';
import 'package:ssb_runner/db/app_database.dart';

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
  );
}

/// Rows written before the replay metadata existed cannot be replayed.
bool _isLegacy(QsoTableData qso) {
  if (qso.accentDir == null || qso.phonicType == null) {
    return true;
  }
  if (qso.callPhonicDirs == null || qso.exchangePhonicDirs == null) {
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

class QsoResult {
  const new({required this.display, required this.replay, this.id = 0});

  /// What the table renders: the heard values and their correction state.
  final QsoResultDisplay display;

  /// The values and metadata a voice replay needs.
  final QsoResultReplay replay;

  final int id;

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

  /// Serial number announced by the station (correct value when known).
  String get serial =>
      correctExchange.isNotEmpty ? correctExchange : exchange.data;

  /// Callsign used by the replay; empty when the row predates the replay
  /// metadata.
  String get replayCallsign => correctCall;
}

class QsoResultDisplay {
  const new({
    required this.call,
    required this.exchange,
    required this.utc,
    required this.corrections,
  });

  final QsoResultField call;
  final QsoResultField exchange;
  final String utc;
  final String corrections;

  String get rst => '59';
}

class QsoResultReplay {
  const new({
    required this.correctCall,
    required this.correctExchange,
    required this.audio,
    required this.flags,
  });

  final String correctCall;
  final String correctExchange;
  final QsoResultAudio audio;
  final QsoResultFlags flags;
}

class QsoResultAudio {
  const new({
    this.accentDir,
    this.phonicTypeId,
    this.callPhonicDirs,
    this.exchangePhonicDirs,
  });

  final String? accentDir;
  final String? phonicTypeId;
  final List<String>? callPhonicDirs;
  final List<String>? exchangePhonicDirs;
}

class QsoResultFlags {
  const new({
    required this.hasCorrection,
    required this.isPureDupe,
    required this.isLegacy,
    required this.canReplay,
  });

  final bool hasCorrection;
  final bool isPureDupe;
  final bool isLegacy;
  final bool canReplay;
}

class QsoResultField {
  const new({required this.data, required this.isCorrect});

  final String data;
  final bool isCorrect;
}
