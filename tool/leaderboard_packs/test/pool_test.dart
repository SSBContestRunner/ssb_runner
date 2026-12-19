import 'dart:io';

import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';
import 'package:test/test.dart';

import 'test_support.dart';

void main() {
  group('WPX prefix and DXCC mirror', () {
    test('extractPrefix mirrors the app regex', () {
      expect(extractPrefix('JA1ABC'), 'JA1');
      expect(extractPrefix('W1AW'), 'W1');
      expect(extractPrefix('9A/DF2AJ'), 'DF2');
      expect(extractPrefix('PY0F/AA4NC'), 'PY0');
      expect(extractPrefix('VP2EAD'), 'VP2');
      expect(extractPrefix('AB'), '');
    });

    test('loads the generated DXCC table and resolves slash calls', () {
      final tsv = readGeneratedDxccTsv(repoRoot());
      final rows = parsePrefixRows(tsv);
      expect(rows.length, 4847);
      final table = DxccTable.fromTsv(tsv);
      expect(table.rowCount, 4847);
      expect(table.lookup('JA1ABC')?.continent, 'AS');
      expect(table.lookup('W1AW')?.continent, 'NA');
      expect(table.lookup('9A/DF2AJ')?.continent, 'EU');
      expect(table.lookup('PY0F')?.continent, 'SA');
      expect(table.lookup('DOESNOTEXIST'), isNull);
    });

    test('prefix table parser reports malformed rows', () {
      expect(() => parsePrefixRows('bad|row'), throwsFormatException);
      final parsed = parsePrefixRows('# comment\nAA|1|NA|5|8\n');
      expect(parsed.single.call, 'AA');
      expect(parsed.single.cqz, 5);
      expect(parsed.single.ituz, 8);
    });

    test('prefix table tolerates empty zone fields', () {
      final parsed = parsePrefixRows('AA|1|NA||\n');
      expect(parsed.single.cqz, isNull);
      expect(parsed.single.ituz, isNull);
    });

    test('generated DXCC file reader fails closed on missing files', () {
      final temp = Directory.systemTemp.createTempSync('ssb_pool_');
      addTearDown(() => temp.deleteSync(recursive: true));
      expect(() => readGeneratedDxccTsv(temp.path), throwsStateError);
      final file = File('${temp.path}/lib/dxcc/generated/prefix_data.g.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('const x = 1;');
      expect(() => readGeneratedDxccTsv(temp.path), throwsFormatException);
      file.writeAsStringSync("const x = r'''\nnot a table");
      expect(() => readGeneratedDxccTsv(temp.path), throwsFormatException);
      file.writeAsStringSync("const x = r'''\nno header\n''';");
      expect(() => readGeneratedDxccTsv(temp.path), throwsFormatException);
    });
  });

  group('callsign pool', () {
    test('loads and indexes the real callsign pool without loss', () {
      clearPoolIndexCache();
      final pool = loadPoolIndex(repoRoot());
      expect(pool.totalCount, 70807);
      expect(pool.countFor('AF'), 657);
      expect(pool.countFor('NA'), 26391);
      expect(pool.countFor('EU'), 30852);
      expect(pool.countFor('AS'), 7365);
      expect(pool.countFor('OC'), 2680);
      expect(pool.countFor('SA'), 2862);
      expect(
        pool.countsByContinent.values.reduce((a, b) => a + b),
        pool.totalCount,
      );
      expect(pool.allEntries, hasLength(70807));
      expect(
        pool.dxccIdFor('JA1ABC') ??
            pool.dxccIdFor(pool.allEntries.first.callsign),
        isNotNull,
      );
      for (final continent in <String>['AF', 'AS', 'EU', 'NA', 'OC', 'SA']) {
        expect(pool.entriesByContinent[continent], isNotEmpty);
      }
      expect(identical(pool, loadPoolIndex(repoRoot())), isTrue);
    });

    test('rejects malformed or duplicate pool lines', () {
      final temp = Directory.systemTemp.createTempSync('ssb_pool_');
      addTearDown(() {
        clearPoolIndexCache();
        temp.deleteSync(recursive: true);
      });
      final repo = temp.path;
      final dxcc = File('$repo/lib/dxcc/generated/prefix_data.g.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          "const x = r'''\n#dxcc-tsv v2\nAA|1|NA|5|8\n''';\n",
        );
      final callsigns = File('$repo/assets/callsign/callsigns.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('AA1ABC\n');
      clearPoolIndexCache();
      final pool = loadPoolIndex(repo);
      expect(pool.totalCount, 1);
      expect(pool.countFor('NA'), 1);

      callsigns.writeAsStringSync('AA1ABC\nAA1ABC\n');
      clearPoolIndexCache();
      expect(() => loadPoolIndex(repo), throwsFormatException);

      callsigns.writeAsStringSync('aa1abc\n');
      clearPoolIndexCache();
      expect(() => loadPoolIndex(repo), throwsFormatException);

      callsigns.writeAsStringSync('ZZ9ZZZ\n');
      clearPoolIndexCache();
      expect(() => loadPoolIndex(repo), throwsFormatException);

      dxcc.deleteSync();
      callsigns.writeAsStringSync('AA1ABC\n');
      clearPoolIndexCache();
      expect(() => loadPoolIndex(repo), throwsStateError);

      dxcc.writeAsStringSync(
        "const x = r'''\n#dxcc-tsv v2\nAA|1|XX|5|8\n''';\n",
      );
      clearPoolIndexCache();
      expect(() => loadPoolIndex(repo), throwsFormatException);
    });
  });
}
