import 'package:drift/drift.dart' show LazyDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/contest_type/cq_wpx/cq_wpx_score_calculator.dart';
import 'package:ssb_runner/contest_type/received_exchange.dart';
import 'package:ssb_runner/contest_type/station_exchange.dart';
import 'package:ssb_runner/contest_type/station_exchange_validation.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/training/session_random.dart';

final AppDatabase _unusedDatabase = AppDatabase(
  LazyDatabase(
    () async => throw StateError('The DXCC table must not be touched here.'),
  ),
);

/// Continent / DXCC table that the scoring rules can be exercised against
/// without loading the real prefix data.
class _MapDxccManager extends DxccManager {
  new({
    this._dxccIds = const {},
    this._continents = const {},
    this._cqZones = const {},
  }) : super(database: _unusedDatabase);

  final Map<String, int> _dxccIds;
  final Map<String, String> _continents;
  final Map<String, int?> _cqZones;

  @override
  int findCallsignDxccId(String callsign) => _dxccIds[callsign] ?? -1;

  @override
  String findCallSignContinent(String callsign) => _continents[callsign] ?? '';

  @override
  int? findCallsignCqZone(String callsign) => _cqZones[callsign];
}

QsoTableData _qso(String call) => QsoTableData(
  id: 1,
  utcInSeconds: 1,
  runId: 'run-1',
  stationCallsign: 'A1AAA',
  callsign: call,
  callsignCorrect: call,
  exchange: '24',
  exchangeCorrect: '24',

  isMarked: false,
);

void main() {
  group('contest definitions expose their metadata and points', () {
    test('every definition provides a distinct, non-empty label set', () {
      final ids = <String>{};
      for (final definition in ContestRegistry.all) {
        ids.add(definition.id);
        expect(definition.name, isNotEmpty, reason: definition.id);
        expect(definition.exchangeLabel, isNotEmpty, reason: definition.id);
        expect(definition.scoringNotice, isNotEmpty, reason: definition.id);
        expect(definition.rulesSummary, isNotEmpty, reason: definition.id);
      }
      expect(ids, hasLength(ContestRegistry.all.length));
    });

    test('CQ WW scores the same DXCC as zero, the same continent as one and '
        'the rest as three', () {
      const definition = CqWwSsbDefinition();
      final dxcc = _MapDxccManager(
        dxccIds: const {
          'K1ABC': 291,
          'W2ABC': 291,
          'DL1ABC': 230,
          'F1ABC': 227,
        },
        continents: const {
          'K1ABC': 'NA',
          'W2ABC': 'NA',
          'DL1ABC': 'EU',
          'F1ABC': 'EU',
        },
      );

      expect(definition.pointsFor(_qso('W2ABC'), dxcc, 'K1ABC'), 0);
      expect(definition.pointsFor(_qso('F1ABC'), dxcc, 'DL1ABC'), 1);
      expect(definition.pointsFor(_qso('F1ABC'), dxcc, 'K1ABC'), 3);
    });

    test('IARU, ARRL and JIDX award their documented base points', () {
      final dxcc = _MapDxccManager(
        continents: const {'K1ABC': 'NA', 'DL1ABC': 'EU'},
      );

      expect(
        const IaruHfDefinition().pointsFor(_qso('DL1ABC'), dxcc, 'K1ABC'),
        3,
      );
      expect(
        const IaruHfDefinition().pointsFor(_qso('K1ABC'), dxcc, 'K1ABC'),
        1,
      );
      expect(
        const ArrlDxDefinition().pointsFor(_qso('DL1ABC'), dxcc, 'W1ABC'),
        3,
      );
      expect(
        const JidxSsbDefinition().pointsFor(_qso('JA1ABC'), dxcc, 'K1ABC'),
        1,
      );
    });

    test('ARRL accepts letters in the exchange, the zone contests do not', () {
      expect(
        const ArrlDxDefinition().allowExchangeRegex.hasMatch('CT'),
        isTrue,
      );
      expect(
        const IaruHfDefinition().allowExchangeRegex.hasMatch('CT'),
        isFalse,
      );
    });

    test(
      'a numeric contest strips the leading zero of a received exchange',
      () {
        final type = ContestRegistry.byId('IARU-HF').create(
          stationCallsign: 'A1AAA',
          dxccManager: _MapDxccManager(),
          stationExchange: StationExchangeConfig.empty,
        );

        expect(type.exchangeManager.processExchange('06'), '6');
        expect(type.exchangeManager.processExchange('60'), '60');
        expect(type.exchangeManager.processExchange('0'), '0');
      },
    );
  });

  group('received exchange generation', () {
    test(
      'JIDX prefectures widen to the full set when the call area is unknown',
      () {
        expect(jidxPrefecturesFor('JD1ABC'), [48, 49, 50]);
        expect(jidxPrefecturesFor('JA1ABC'), [10, 11, 12, 13, 14, 15, 16, 17]);
        expect(
          jidxPrefecturesFor('PIRATE'),
          List<int>.generate(50, (i) => i + 1),
        );
      },
    );

    test(
      'CQ zone prefers the prefix table and falls back to a random zone',
      () {
        final known = _MapDxccManager(cqZones: const {'DL1ABC': 14});
        expect(
          receivedCqZone(
            random: SessionRandom(3),
            callerCallsign: 'DL1ABC',
            dxccManager: known,
          ),
          '14',
        );

        final exchange = receivedCqZone(
          random: SessionRandom(3),
          callerCallsign: 'ZZ9ZZZ',
          dxccManager: _MapDxccManager(),
        );

        expect(int.parse(exchange), inInclusiveRange(1, 40));
      },
    );

    test('ARRL DX maps Canadian calls to their province or territory', () {
      final dxcc = _MapDxccManager(
        dxccIds: const {
          'VO1ABC': 1,
          'VO2ABC': 1,
          'VY1ABC': 1,
          'VY2ABC': 1,
          'VY0ABC': 1,
          'VE3ABC': 1,
          'VE': 1,
        },
      );
      String provinceFor(String call) => receivedArrlDx(
        random: SessionRandom(5),
        callerCallsign: call,
        dxccManager: dxcc,
      );

      expect(provinceFor('VO1ABC'), 'NF');
      expect(provinceFor('VO2ABC'), 'LB');
      expect(provinceFor('VY1ABC'), 'YT');
      expect(provinceFor('VY2ABC'), 'PE');
      expect(provinceFor('VY0ABC'), 'NU');
      expect(provinceFor('VE3ABC'), 'ON');
      expect(arrlCanadaProvinces, contains(provinceFor('VE')));
    });
  });

  group('station exchange validation', () {
    const numeric = StationExchangeField(
      id: 'zone',
      text: StationExchangeText('Zone'),
      value: StationExchangeValue(min: 1, max: 40),
    );

    MyExchangePlan planFor(StationExchangeField field) =>
        MyExchangePlan(fields: [field], sendsSerial: false);

    StationExchangeContext contextOf(String value) => StationExchangeContext(
      config: StationExchangeConfig({'zone': value}),
      stationCallsign: 'A1AAA',
      dxccManager: _MapDxccManager(),
    );

    test('a non-numeric value is reported as invalid', () {
      expect(
        validateStationExchange(
          plan: planFor(numeric),
          context: contextOf('AB'),
        ),
        isA<StationExchangeInvalid>(),
      );
    });

    test('a value below the minimum is reported with the full range', () {
      final error = validateStationExchange(
        plan: planFor(numeric),
        context: contextOf('0'),
      );

      expect(error, isA<StationExchangeOutOfRange>());
      final range = error! as StationExchangeOutOfRange;
      expect(range.min, 1);
      expect(range.max, 40);
    });
  });

  group('WPX scoring', () {
    test('the calculator exposes the station callsign and a unique multiplier '
        'count', () {
      final dxcc = _MapDxccManager(
        continents: const {'A1AAA': 'AS', 'JA1ABC': 'AS', 'DL1ABC': 'EU'},
      );
      final calculator = WpxScoreCalculator(
        stationCallsign: 'A1AAA',
        dxccManager: dxcc,
      );

      expect(calculator.stationCallsign, 'A1AAA');
      final score = calculator.calculateScore([_qso('JA1ABC'), _qso('DL1ABC')]);
      expect(score.count, 2);
      expect(score.multiple, 2);
      expect(
        score.score,
        8,
        reason: '1 point same continent + 3 DX, x 2 prefixes',
      );
    });
  });

  test('ScoreData.copyWith keeps the untouched fields', () {
    final initial = ScoreData.initial();

    expect(initial.count, 0);
    expect(initial.multiple, 0);
    expect(initial.score, 0);

    final updated = initial.copyWith(count: 3, score: 12);
    expect(updated.count, 3);
    expect(updated.multiple, 0);
    expect(updated.score, 12);
  });
}
