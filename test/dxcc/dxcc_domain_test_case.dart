import 'package:drift/drift.dart' show LazyDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/cty_xml.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/dxcc/prefix_data.dart';
import 'package:ssb_runner/dxcc/prefix_row.dart';

final AppDatabase _brokenDatabase = AppDatabase(
  LazyDatabase(
    () async => throw StateError('The prefix table must not be touched here.'),
  ),
);

void main() {
  test('the XML parser tolerates a document without prefixes', () {
    expect(
      parseDxccXml(
        '<dxcc><entities><entity><adif>1</adif></entity></entities>'
        '</dxcc>',
      ),
      isEmpty,
    );
  });

  test('the XML parser tolerates a document without entities', () {
    expect(
      parseDxccXml(
        '<dxcc><prefixes><prefix><call>K</call><adif>291</adif></prefix>'
        '</prefixes></dxcc>',
      ),
      isEmpty,
    );
  });

  test('a malformed prefix row is rejected instead of silently accepted', () {
    expect(() => parsePrefixRows('K|291|NA'), throwsA(isA<FormatException>()));
  });

  test('the prefix row prints its fields for diagnostics', () {
    expect(
      const PrefixRow(
        call: 'K',
        dxccId: 291,
        continent: 'NA',
        zones: (cqz: 5, ituz: 8),
      ).toString(),
      'PrefixRow(K, 291, NA, 5, 8)',
    );
  });

  group('DxccManager', () {
    test('an unusable cache still leaves the bundled table usable', () async {
      final manager = DxccManager(database: _brokenDatabase);

      await manager.loadDxcc();

      expect(manager.findCallsignDxccId('K1ABC'), isNot(-1));
      expect(manager.findCallSignContinent('K1ABC'), isNotEmpty);
      expect(manager.findCallsignCqZone('K1ABC'), isNotNull);
    });

    test(
      'reloading replaces the in-memory table and keeps the first duplicate',
      () {
        final manager = DxccManager(database: _brokenDatabase)
          ..reload(const [
            PrefixRow(
              call: 'K',
              dxccId: 291,
              continent: 'NA',
              zones: (cqz: 5, ituz: 8),
            ),
            PrefixRow(
              call: 'K',
              dxccId: 999,
              continent: 'XX',
              zones: (cqz: 1, ituz: 1),
            ),
          ]);

        expect(manager.findCallsignDxccId('K1ABC'), 291);
        expect(manager.findCallSignContinent('K1ABC'), 'NA');
        expect(manager.findCallsignDxccId('ZZ9ZZZ'), -1);
        expect(manager.findCallsignItuZone('ZZ9ZZZ'), isNull);
        expect(manager.findCallSignContinent('ZZ9ZZZ'), isEmpty);
      },
    );
  });
}
