import 'package:ssb_runner/common/normalize_callsign.dart';
import 'package:ssb_runner/db/app_database.dart';

/// Training currently has a single band and operating mode per run. Keep the
/// first logged contact for each station; exchanges do not identify stations.
String _duplicateKey(QsoTableData qso) =>
    '${qso.runId}\u0000${normalizeCallsign(qso.callsign)}';

List<QsoTableData> uniqueQsos(List<QsoTableData> qsos) {
  final ordered = [...qsos]..sort((a, b) => a.id.compareTo(b.id));
  final seen = <String>{};
  return ordered.where((qso) => seen.add(_duplicateKey(qso))).toList();
}

bool isDuplicateQso(List<QsoTableData> qsos, QsoTableData qso) => qsos.any(
  (previous) =>
      previous.id < qso.id && _duplicateKey(previous) == _duplicateKey(qso),
);

/// Dedupe key of the verified/ranked definition: the truth callsign, not the
/// typed one.
///
/// The existing [uniqueQsos] and [isDuplicateQso] keep their typed-callsign
/// behaviour for practice feedback; ranked scoring uses the truth callsign so
/// typing the same wrong call across two questions is still penalised twice.
String truthDuplicateKey(QsoTableData qso) =>
    '${qso.runId}\u0000${normalizeCallsign(qso.callsignCorrect)}';

/// Keeps the first QSO of each truth callsign, ordered by row id.
List<QsoTableData> uniqueQsosByTruthCallsign(List<QsoTableData> qsos) {
  final ordered = [...qsos]..sort((a, b) => a.id.compareTo(b.id));
  final seen = <String>{};
  return ordered.where((qso) => seen.add(truthDuplicateKey(qso))).toList();
}
