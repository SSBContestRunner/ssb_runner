import 'package:drift/drift.dart' show LazyDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/contest_type/station_exchange.dart';
import 'package:ssb_runner/contest_type/station_exchange_format.dart';
import 'package:ssb_runner/contest_type/station_exchange_validation.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';

/// Shared by every fake so the process only ever holds one database instance.
final AppDatabase _unusedDatabase = AppDatabase(
  LazyDatabase(
    () async => throw StateError('The DXCC table must not be touched here.'),
  ),
);

class _FakeDxccManager extends DxccManager {
  new() : super(database: _unusedDatabase);

  @override
  int? findCallsignCqZone(String callsign) => 24;

  @override
  int? findCallsignItuZone(String callsign) => null;
}

const _cqZoneField = StationExchangeField(
  id: 'cqZone',
  text: StationExchangeText('CQ Zone'),
  value: StationExchangeValue(min: 1, max: 40, audioDigits: 2),
);

/// Station inputs for [config] as `BI1QJQ`, the callsign every test uses.
StationExchangeContext _context(
  StationExchangeConfig config,
  DxccManager dxccManager, {
  String callsign = 'BI1QJQ',
}) => StationExchangeContext(
  config: config,
  stationCallsign: callsign,
  dxccManager: dxccManager,
);

void main() {
  test('explicit config wins, then derived default, then null', () {
    final dxcc = _FakeDxccManager();
    expect(
      _context(
        const StationExchangeConfig({'cqZone': '23'}),
        dxcc,
      ).valueOf(_cqZoneField),
      '23',
    );
    expect(
      _context(StationExchangeConfig.empty, dxcc).valueOf(_cqZoneField),
      null,
      reason: 'no derive callback on this field',
    );

    final derived = StationExchangeField(
      id: 'cqZone',
      text: const StationExchangeText('CQ Zone'),
      value: const StationExchangeValue(min: 1, max: 40, audioDigits: 2),
      callbacks: StationExchangeCallbacks(
        derive: (callsign, manager) =>
            manager.findCallsignCqZone(callsign)?.toString(),
      ),
    );
    expect(_context(StationExchangeConfig.empty, dxcc).valueOf(derived), '24');
  });

  test('validateStationExchange enforces the start gate', () {
    final dxcc = _FakeDxccManager();
    const plan = MyExchangePlan(fields: [_cqZoneField], sendsSerial: false);

    final missing = validateStationExchange(
      plan: plan,
      context: _context(StationExchangeConfig.empty, dxcc),
    );
    expect(missing, isA<StationExchangeMissing>());
    expect(missing!.field.id, 'cqZone');

    final outOfRange = validateStationExchange(
      plan: plan,
      context: _context(const StationExchangeConfig({'cqZone': '99'}), dxcc),
    );
    expect(outOfRange, isA<StationExchangeOutOfRange>());
    expect((outOfRange! as StationExchangeOutOfRange).min, _cqZoneField.min);
    expect((outOfRange as StationExchangeOutOfRange).max, _cqZoneField.max);
    expect(
      validateStationExchange(
        plan: plan,
        context: _context(const StationExchangeConfig({'cqZone': '5'}), dxcc),
      ),
      isNull,
    );
  });

  test('serial plans need no configuration', () {
    expect(
      validateStationExchange(
        plan: const MyExchangePlan(fields: [], sendsSerial: true),
        context: _context(StationExchangeConfig.empty, _FakeDxccManager()),
      ),
      isNull,
    );
  });

  test('formatExchangeNumber strips and pads', () {
    expect(formatExchangeNumber('007', 3), '007');
    expect(formatExchangeNumber('7', 3), '007');
    expect(formatExchangeNumber('5', 2), '05');
    expect(formatExchangeNumber('100', 0), '100');
    expect(formatExchangeNumber('0100', 0), '100');
  });

  test('buildMyExchangeText matches each contest spoken form', () {
    final dxcc = _FakeDxccManager();

    expect(
      buildMyExchangeText(
        plan: const MyExchangePlan(fields: [], sendsSerial: true),
        context: _context(StationExchangeConfig.empty, dxcc, callsign: ''),
        qsoNumber: 7,
      ),
      '007',
      reason: 'CQ WPX serial',
    );
    expect(
      buildMyExchangeText(
        plan: const MyExchangePlan(fields: [_cqZoneField], sendsSerial: false),
        context: _context(const StationExchangeConfig({'cqZone': '5'}), dxcc),
        qsoNumber: 1,
      ),
      '05',
      reason: 'CQ WW / JIDX: configured 5 is read as zero-five',
    );
    expect(
      buildMyExchangeText(
        plan: const MyExchangePlan(
          fields: [
            StationExchangeField(
              id: 'ituZone',
              text: StationExchangeText('ITU Zone'),
              value: StationExchangeValue(min: 1, max: 90, audioDigits: 2),
            ),
          ],
          sendsSerial: false,
        ),
        context: _context(StationExchangeConfig.empty, dxcc),
        qsoNumber: 1,
      ),
      '',
      reason: 'IARU without an explicit or derivable zone',
    );
    expect(
      buildMyExchangeText(
        plan: const MyExchangePlan(
          fields: [
            StationExchangeField(
              id: 'power',
              text: StationExchangeText('Power'),
              value: StationExchangeValue(min: 1, max: 1500),
            ),
          ],
          sendsSerial: false,
        ),
        context: _context(const StationExchangeConfig({'power': '100'}), dxcc),
        qsoNumber: 1,
      ),
      '100',
      reason: 'ARRL DX: power is read as entered',
    );
    expect(
      buildMyExchangeText(
        plan: const MyExchangePlan(
          fields: [
            StationExchangeField(
              id: 'stateProvince',
              text: StationExchangeText('State/Province'),
              value: StationExchangeValue(numeric: false),
            ),
          ],
          sendsSerial: false,
        ),
        context: _context(
          const StationExchangeConfig({'stateProvince': 'TX'}),
          dxcc,
        ),
        qsoNumber: 1,
      ),
      'TX',
      reason: 'ARRL DX: letters pass through',
    );
    expect(
      buildMyExchangeText(
        plan: const MyExchangePlan(
          fields: [
            StationExchangeField(
              id: 'prefecture',
              text: StationExchangeText('Prefecture'),
              value: StationExchangeValue(min: 1, max: 50, audioDigits: 2),
            ),
          ],
          sendsSerial: false,
        ),
        context: _context(
          const StationExchangeConfig({'prefecture': '10'}),
          dxcc,
        ),
        qsoNumber: 1,
      ),
      '10',
    );
  });

  test('StationExchangeBuilder delegates to buildMyExchangeText', () {
    final dxcc = _FakeDxccManager();
    const plan = MyExchangePlan(fields: [_cqZoneField], sendsSerial: false);
    final context = _context(
      const StationExchangeConfig({'cqZone': '5'}),
      dxcc,
    );
    final builder = StationExchangeBuilder(
      plan: plan,
      context: context,
      exchangeAudioDigits: 2,
    );

    expect(
      builder.buildMyExchange(1),
      buildMyExchangeText(plan: plan, context: context, qsoNumber: 1),
    );
  });

  test('StationExchangeConfig JSON round-trips and drops empty values', () {
    final config = StationExchangeConfig.empty.withValue('cqZone', '24');
    final decoded = StationExchangeConfig.fromJson(config.toJson());
    expect(decoded['cqZone'], '24');

    final cleared = config.withValue('cqZone', '');
    expect(cleared['cqZone'], isNull);

    expect(StationExchangeConfig.fromJson(const {}).values, isEmpty);
  });

  test('isJapanDxcc covers Japan and its islands', () {
    expect(isJapanDxcc(339), isTrue);
    expect(isJapanDxcc(192), isTrue);
    expect(isJapanDxcc(177), isTrue);
    expect(isJapanDxcc(318), isFalse);
  });
}
