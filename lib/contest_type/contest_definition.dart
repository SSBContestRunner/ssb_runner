import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/cq_wpx/cq_wpx.dart';
import 'package:ssb_runner/contest_type/numeric_contest_type.dart';
import 'package:ssb_runner/contest_type/received_exchange.dart';
import 'package:ssb_runner/contest_type/station_exchange.dart';
import 'package:ssb_runner/contest_type/station_exchange_format.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';

part 'cq_and_arrl_definitions.dart';
part 'iaru_and_jidx_definitions.dart';

/// Metadata and factory for one contest.  The selector consumes this registry;
/// contest code is never selected by a UI string or a hard-coded `if` chain.
abstract class ContestDefinition {
  const new();
  String get id;
  String get name;
  String get exchangeLabel;
  String get scoringNotice;

  /// English fallback for the "Contest rules" help dialog, used when the
  /// localized copy is missing. Keep it in sync with [myExchangePlan] and the
  /// `contestRules*` ARB entries.
  String get rulesSummary;

  /// Declares which station-configured fields the operator's exchange needs,
  /// resolved for the given station callsign (ARRL/JIDX switch on DXCC).
  MyExchangePlan myExchangePlan({
    required String stationCallsign,
    required DxccManager dxccManager,
  });

  /// The exchange spoken over the air for this contest's rules, without
  /// depending on the operator's current station configuration.
  String formatReceivedExchangeForAudio(String exchange);

  ContestType create({
    required String stationCallsign,
    required DxccManager dxccManager,
    required StationExchangeConfig stationExchange,
  });
}

class ContestRegistry {
  static const all = <ContestDefinition>[
    CqWpxDefinition(),
    CqWwSsbDefinition(),
    ArrlDxDefinition(),
    IaruHfDefinition(),
    JidxSsbDefinition(),
  ];

  /// Legacy ids accepted when reading persisted data. Add entries here when a
  /// contest id is renamed so old reviews and recordings still resolve.
  static const legacyAliases = <String, String>{};

  static ContestDefinition? byIdOrNull(String? id) {
    for (final definition in all) {
      if (definition.id == id) return definition;
    }
    return null;
  }

  /// Canonical contest id for a persisted value, or `null` when unknown.
  /// Resolving through this function keeps a faded legacy id from silently
  /// falling back to the first registry entry.
  static String? canonicalId(String? id) {
    if (id == null || id.isEmpty) return null;
    final mapped = legacyAliases[id] ?? id;
    return byIdOrNull(mapped)?.id;
  }

  /// UI-facing lookup. Unknown ids keep the historical default; persisted ids
  /// go through [canonicalId] in the run-plan resolver instead.
  static ContestDefinition byId(String? id) => byIdOrNull(id) ?? all.first;
}

/// Base for every contest whose exchange is a zone, prefecture, state/province
/// or power: the subclass supplies the exchange text, the received-exchange
/// generator and the points rule, and [create] wires the shared pieces.
abstract class NumericContestDefinition extends ContestDefinition {
  const new();
  int get exchangeAudioDigits;
  int pointsFor(QsoTableData qso, DxccManager dxcc, String station);

  /// Busted callsign penalty. Every supported contest removes the QSO and
  /// charges two times its QSO point value; see each contest's log-check rule.
  int get callsignErrorPenaltyMultiple => 2;

  /// Builds the exchange an incoming station sends, from its own callsign.
  ReceivedExchange get receivedExchange;

  /// Characters the operator may type for the received exchange.
  RegExp get allowExchangeRegex => RegExp('[0-9]');

  @override
  String formatReceivedExchangeForAudio(String exchange) =>
      formatExchangeForAudioDigits(exchange, exchangeAudioDigits);

  @override
  ContestType create({
    required String stationCallsign,
    required DxccManager dxccManager,
    required StationExchangeConfig stationExchange,
  }) => NumericContestType(
    allowExchangeRegex: allowExchangeRegex,
    exchangeManager: NumericExchangeManager(
      receivedExchange: receivedExchange,
      dxccManager: dxccManager,
    ),
    scoreCalculator: NumericScoreCalculator(
      stationCallsign: stationCallsign,
      dxccManager: dxccManager,
      pointsFor: pointsFor,
      callsignErrorPenaltyMultiple: callsignErrorPenaltyMultiple,
    ),
    builder: StationExchangeBuilder(
      plan: myExchangePlan(
        stationCallsign: stationCallsign,
        dxccManager: dxccManager,
      ),
      context: StationExchangeContext(
        config: stationExchange,
        stationCallsign: stationCallsign,
        dxccManager: dxccManager,
      ),
      exchangeAudioDigits: exchangeAudioDigits,
    ),
  );
}

/// CQ zone field, derived from the station callsign when the operator has not
/// configured one.
StationExchangeField cqZoneField() => StationExchangeField(
  id: 'cqZone',
  text: const StationExchangeText('CQ Zone'),
  value: const StationExchangeValue(min: 1, max: 40, audioDigits: 2),
  callbacks: StationExchangeCallbacks(
    derive: (stationCallsign, dxccManager) =>
        dxccManager.findCallsignCqZone(stationCallsign)?.toString(),
  ),
);
