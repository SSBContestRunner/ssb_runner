import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/contest_run/qso_duplicates.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/exchange_manager.dart';
import 'package:ssb_runner/contest_type/received_exchange.dart';
import 'package:ssb_runner/contest_type/score_calculator.dart';
import 'package:ssb_runner/contest_type/station_exchange_format.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/training/session_random.dart';

/// [ContestType] for every contest whose exchange is a zone, prefecture,
/// state/province or power.
///
/// The components arrive ready to use because the numeric contest definitions
/// build them; one constructor carrying all nine values would break the strict
/// quality gates (docs/design/quality_gates_strict.md §3).
class NumericContestType implements ContestType {
  const new({
    required this.allowExchangeRegex,
    required this.exchangeManager,
    required this.scoreCalculator,
    required this.builder,
  });

  @override
  final RegExp allowExchangeRegex;
  @override
  final NumericExchangeManager exchangeManager;
  @override
  final NumericScoreCalculator scoreCalculator;
  final StationExchangeBuilder builder;

  @override
  String buildMyExchange(int qsoNumber) => builder.buildMyExchange(qsoNumber);

  @override
  String formatExchangeForAudio(String exchange) =>
      builder.formatExchangeForAudio(exchange);
}

/// Generates the incoming station's exchange and normalises the received one.
class NumericExchangeManager implements ExchangeManager {
  const new({required this.receivedExchange, required this.dxccManager});

  final ReceivedExchange receivedExchange;
  final DxccManager dxccManager;

  @override
  String generateExchange(
    SessionRandom random, {
    required String callerCallsign,
  }) => receivedExchange(
    random: random,
    callerCallsign: callerCallsign,
    dxccManager: dxccManager,
  );

  @override
  String processExchange(String exchange) =>
      exchange.replaceFirst(RegExp('^0+(?=.)'), '');
}

/// Scores a numeric contest: per-QSO points times DXCC and exchange
/// multipliers, with the shared log-check correctness rule.
class NumericScoreCalculator implements ScoreCalculator {
  const new({
    required this.stationCallsign,
    required this.dxccManager,
    required this.pointsFor,
    required this.callsignErrorPenaltyMultiple,
  });

  @override
  final String stationCallsign;
  final DxccManager dxccManager;
  final int Function(QsoTableData qso, DxccManager dxcc, String station)
  pointsFor;
  final int callsignErrorPenaltyMultiple;

  @override
  CorrectnessType calculateCorrectness(QsoTableData qso) =>
      calculateLogCheckCorrectness(
        qso,
        callsignPenaltyMultiple: callsignErrorPenaltyMultiple,
      );

  @override
  ScoreData calculateScore(List<QsoTableData> qsos) {
    final unique = uniqueQsos(qsos);
    final multipliers = <String>{};
    var points = 0;
    for (final qso in unique) {
      points += pointsFor(qso, dxccManager, stationCallsign);
      final dxccId = dxccManager.findCallsignDxccId(qso.callsign);
      if (dxccId >= 0) {
        multipliers.add('dxcc-$dxccId');
      }
      multipliers.add('exchange-${qso.exchangeCorrect}');
    }
    return ScoreData(
      count: unique.length,
      multiple: multipliers.length,
      score: points * multipliers.length,
    );
  }
}
