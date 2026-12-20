import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/qso_duplicates.dart';
import 'package:ssb_runner/db/app_database.dart';

QsoTableData _qso({
  required int id,
  required String callsign,
  required String callsignCorrect,
}) => QsoTableData(
  id: id,
  utcInSeconds: id,
  runId: 'run-1',
  stationCallsign: 'BI1QJQ',
  callsign: callsign,
  callsignCorrect: callsignCorrect,
  exchange: '1',
  exchangeCorrect: '1',
  isMarked: false,
);

void main() {
  test('truth-callsign dedupe keeps the first row per truth callsign', () {
    final rows = [
      _qso(id: 3, callsign: 'JA1ABC', callsignCorrect: 'JA1ABC'),
      _qso(id: 1, callsign: 'W1AW', callsignCorrect: 'W1AW'),
      _qso(id: 2, callsign: 'JA1ABC', callsignCorrect: 'JA1ABC'),
    ];

    final unique = uniqueQsosByTruthCallsign(rows);

    expect(unique.map((row) => row.id), [1, 2]);
    expect(rows, hasLength(3));
    expect(truthDuplicateKey(rows[0]), 'run-1\u0000JA1ABC');
  });

  test('same typed callsign on different truth calls remains distinct', () {
    final first = _qso(id: 1, callsign: 'W1AW', callsignCorrect: 'K1ABC');
    final second = _qso(id: 2, callsign: 'W1AW', callsignCorrect: 'W1AW');

    expect(truthDuplicateKey(first), isNot(truthDuplicateKey(second)));
    expect(uniqueQsosByTruthCallsign([first, second]), [first, second]);
  });

  test('practice dedupe keeps its typed-callsign behaviour', () {
    final first = _qso(id: 1, callsign: 'W1AW', callsignCorrect: 'K1ABC');
    final second = _qso(id: 2, callsign: 'w1aw', callsignCorrect: 'W1AW');

    expect(uniqueQsos([first]), isNotEmpty);
    expect(uniqueQsos([first, second]), [first]);
    expect(isDuplicateQso([first], second), isTrue);
  });
}
