import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';
import 'package:test/test.dart';

import 'test_support.dart';

({int minServeMs, int minAnswerMs}) _negativeLatency({
  required String callsign,
  required String exchange,
  required String contestId,
}) => (minServeMs: 1000, minAnswerMs: -1);

({int minServeMs, int minAnswerMs}) _equalLatency({
  required String callsign,
  required String exchange,
  required String contestId,
}) => (minServeMs: 1000, minAnswerMs: 1000);

({int minServeMs, int minAnswerMs}) _tooLargeLatency({
  required String callsign,
  required String exchange,
  required String contestId,
}) => (minServeMs: 600001, minAnswerMs: 2000);

AcceptedVariant _variant(String continent, String nonce, {String seed = '42'}) {
  final manifest = fixtureManifest();
  final pool = syntheticPoolIndex();
  final pack =
      RankedPackGenerator(
        pool: pool.toPoolEntries(),
        latencyResolver: contentLatencyResolver(manifest),
        packLength: 16,
      ).generate(
        questionSeed: seed,
        stationContinent: continent,
        variantNonce: nonce,
      );
  return AcceptedVariant(
    candidateIndex: 0,
    seed: seed,
    variantNonce: nonce,
    pack: pack,
    quality: computeQualityVector(pack: pack, pool: pool),
  );
}

void main() {
  group('pick_rank generator', () {
    test('retries zero and duplicates to stay unique and non-empty', () {
      final values = <int>[0, 5, 5, 7, 0xFFFFFFFF, 7, 9];
      var index = 0;
      final generator = PickRankGenerator(nextUint32: () => values[index++]);
      expect(generator.next(), 5);
      expect(generator.next(), 7);
      expect(generator.next(), 0x7FFFFFFF);
      expect(generator.next(), 9);
      expect(generator.used, <int>{5, 7, 0x7FFFFFFF, 9});
    });

    test('fails when it cannot draw a unique value', () {
      final generator = PickRankGenerator(nextUint32: () => 0, maxAttempts: 5);
      expect(generator.next, throwsStateError);
    });
  });

  group('seed pool metadata', () {
    test('builds rows for all six continents with unique pick ranks', () {
      final variants = <AcceptedVariant>[
        for (var i = 0; i < kContinentCodes.length; i++)
          _variant(kContinentCodes[i], (i + 1).toString().padLeft(2, '0') * 16),
      ];
      var nextRank = 500;
      final generator = PickRankGenerator(nextUint32: () => nextRank++);
      final rows = buildSeedPoolRows(
        accepted: variants,
        poolEpoch: 3,
        manifestVersion: 2,
        pickRankGenerator: generator,
      );
      expect(rows, hasLength(6));
      expect(rows.map((row) => row.poolEpoch).toSet(), <int>{3});
      expect(rows.map((row) => row.manifestVersion).toSet(), <int>{2});
      expect(rows.map((row) => row.pickRank).toSet(), hasLength(6));
      expect(rows.every((row) => row.pickRank > 0), isTrue);
      expect(rows.every((row) => row.status == 'available'), isTrue);
      expect(
        rows.map((row) => row.stationContinent).toSet(),
        kContinentCodes.toSet(),
      );
      for (final row in rows) {
        expect(row.packObjectKey, startsWith('packs/sha256/'));
        expect(row.packObjectKey, hasLength('packs/sha256/'.length + 64));
        expect(row.packLength, 16);
        expect(row.maxScore, 240);
        expect(row.seed, '42');
      }
      final validation = validateSeedPoolDryRun(rows);
      expect(validation.valid, isTrue);
      expect(validation.issues, isEmpty);
      expect(
        validation.continentCounts.values.every((count) => count == 1),
        isTrue,
      );
      expect(validation.uniquePickRankCount, 6);
      expect(validation.uniquePackHashCount, 6);
    });

    test('rejects packHash conflicts and duplicate seed/continent pairs', () {
      final variants = <AcceptedVariant>[
        for (var i = 0; i < kContinentCodes.length; i++)
          _variant(kContinentCodes[i], (i + 1).toString().padLeft(2, '0') * 16),
      ];
      var nextRank = 100;
      final generator = PickRankGenerator(nextUint32: () => nextRank++);
      final history = <String>{variants.first.packHash};
      expect(
        () => buildSeedPoolRows(
          accepted: variants,
          poolEpoch: 1,
          manifestVersion: 1,
          pickRankGenerator: generator,
          historyPackHashes: history,
        ),
        throwsA(
          isA<SeedPoolMetadataException>().having(
            (error) => error.code,
            'code',
            'pack_hash_conflict',
          ),
        ),
      );
      expect(
        () => buildSeedPoolRows(
          accepted: variants,
          poolEpoch: 1,
          manifestVersion: 1,
          pickRankGenerator: generator,
        ),
        returnsNormally,
      );
      expect(
        () => buildSeedPoolRows(
          accepted: <AcceptedVariant>[
            ...variants,
            AcceptedVariant(
              candidateIndex: 1,
              seed: variants.first.seed,
              variantNonce: 'ff' * 16,
              pack: variants.first.pack,
              quality: variants.first.quality,
            ),
          ],
          poolEpoch: 1,
          manifestVersion: 1,
          pickRankGenerator: generator,
        ),
        throwsA(
          isA<SeedPoolMetadataException>().having(
            (error) => error.code,
            'code',
            'pack_hash_conflict',
          ),
        ),
      );
    });
  });

  group('seed pool dry-run validation', () {
    late List<Map<String, Object?>> validRows;

    setUp(() {
      final variants = <AcceptedVariant>[
        for (var i = 0; i < kContinentCodes.length; i++)
          _variant(kContinentCodes[i], (i + 1).toString().padLeft(2, '0') * 16),
      ];
      var nextRank = 200;
      final generator = PickRankGenerator(nextUint32: () => nextRank++);
      validRows = <Map<String, Object?>>[
        for (final row in buildSeedPoolRows(
          accepted: variants,
          poolEpoch: 1,
          manifestVersion: 1,
          pickRankGenerator: generator,
        ))
          row.toJson(),
      ];
    });

    test('accepts valid rows', () {
      final result = validateSeedPoolDryRunRows(validRows.cast<Object?>());
      expect(result.valid, isTrue);
      expect(result.rowCount, 6);
      expect(result.uniquePickRankCount, 6);
    });

    test('flags missing and duplicate pick_rank values', () {
      final missing = <Object?>[
        for (final row in validRows) Map<String, Object?>.of(row),
      ];
      (missing.first! as Map<String, Object?>).remove('pickRank');
      final missingResult = validateSeedPoolDryRunRows(missing);
      expect(missingResult.valid, isFalse);
      expect(
        missingResult.issues.map((issue) => issue.code),
        contains('missing_pick_rank'),
      );

      final duplicate = <Object?>[
        for (final row in validRows) Map<String, Object?>.of(row),
      ];
      (duplicate[1]! as Map<String, Object?>)['pickRank'] =
          (duplicate[0]! as Map<String, Object?>)['pickRank'];
      final duplicateResult = validateSeedPoolDryRunRows(duplicate);
      expect(duplicateResult.valid, isFalse);
      expect(
        duplicateResult.issues.map((issue) => issue.code),
        contains('duplicate_pick_rank'),
      );

      final invalid = <Object?>[
        for (final row in validRows) Map<String, Object?>.of(row),
      ];
      (invalid.first! as Map<String, Object?>)['pickRank'] = 0;
      expect(
        validateSeedPoolDryRunRows(invalid).issues.map((issue) => issue.code),
        contains('invalid_pick_rank'),
      );
    });

    test('flags pack hash conflicts, duplicates and missing continents', () {
      final history = validateSeedPoolDryRunRows(
        validRows.cast<Object?>(),
        historyPackHashes: <String>{validRows.first['packHash']! as String},
      );
      expect(history.valid, isFalse);
      expect(
        history.issues.map((issue) => issue.code),
        contains('history_pack_hash_conflict'),
      );

      final duplicate = <Object?>[
        ...validRows.cast<Object?>(),
        Map<String, Object?>.of(validRows.first)..['pickRank'] = 99999,
      ];
      final duplicateResult = validateSeedPoolDryRunRows(duplicate);
      expect(
        duplicateResult.issues.map((issue) => issue.code),
        contains('duplicate_pack_hash'),
      );

      final onlyAf = validRows
          .where((row) => row['stationContinent'] == 'AF')
          .cast<Object?>()
          .toList();
      final missing = validateSeedPoolDryRunRows(onlyAf);
      expect(missing.valid, isFalse);
      expect(
        missing.issues.where((issue) => issue.code == 'missing_continent'),
        hasLength(5),
      );
      expect(
        validateSeedPoolDryRunRows(onlyAf, requireAllContinents: false).valid,
        isTrue,
      );
    });

    test('flags malformed rows and fields', () {
      final bad = <Object?>[
        'not a row',
        <String, Object?>{
          'seed': 'not-decimal',
          'poolEpoch': 0,
          'stationContinent': 'XX',
          'variantNonce': 'short',
          'contestId': '',
          'modeId': '',
          'difficultyId': '',
          'contentVersion': '',
          'generatorVersion': 0,
          'rulesetVersion': 0,
          'seedPoolVersion': 0,
          'manifestVersion': 0,
          'packHash': 'bad',
          'packObjectKey': 'bad',
          'packLength': 0,
          'maxScore': -1,
          'pickRank': null,
          'status': 'issued',
          'quality': 'bad',
        },
      ];
      final result = validateSeedPoolDryRunRows(bad);
      expect(result.valid, isFalse);
      final codes = result.issues.map((issue) => issue.code).toSet();
      expect(
        codes,
        containsAll(<String>[
          'invalid_row',
          'invalid_field',
          'invalid_continent',
          'missing_pick_rank',
          'missing_continent',
        ]),
      );
      final duplicateSeed = <Object?>[
        for (final row in validRows) Map<String, Object?>.of(row),
      ];
      (duplicateSeed[1]! as Map<String, Object?>)['seed'] =
          (duplicateSeed[0]! as Map<String, Object?>)['seed'];
      (duplicateSeed[1]! as Map<String, Object?>)['stationContinent'] =
          (duplicateSeed[0]! as Map<String, Object?>)['stationContinent'];
      expect(
        validateSeedPoolDryRunRows(duplicateSeed).issues
            .map((issue) => issue.code),
        contains('duplicate_seed_continent'),
      );
      expect(
        validateSeedPoolDryRunRows(const <Object?>[]).issues
            .map((issue) => issue.code),
        contains('empty_batch'),
      );
    });
  });

  group('new-pack truth and duplicate guards', () {
    test('non-normalized truth and duplicate truth callsigns are rejected', () {
      final vectors = readJsonMap(fixturePath('v1/vectors.json'));
      final packs = asMap(vectors['packs']);
      final small = asMap(packs['small']);
      final badCallsign = Map<String, Object?>.of(small);
      final items = <Object?>[
        for (final item in asList(small['items']))
          Map<String, Object?>.of(asMap(item)),
      ];
      (items.first! as Map<String, Object?>)['callsign'] = 'ja1abc';
      badCallsign['items'] = items;
      expect(() => RankedPack.fromJson(badCallsign), throwsFormatException);

      final badExchange = Map<String, Object?>.of(small);
      final exchangeItems = <Object?>[
        for (final item in asList(small['items']))
          Map<String, Object?>.of(asMap(item)),
      ];
      (exchangeItems.first! as Map<String, Object?>)['exchange'] = '001';
      badExchange['items'] = exchangeItems;
      expect(() => RankedPack.fromJson(badExchange), throwsFormatException);

      final legacy = RankedPack.fromJson(asMap(packs['legacy']));
      expect(legacy.hasUniqueTruthCallsigns, isFalse);
      expect(() => ensureUniqueTruthCallsigns(legacy), throwsFormatException);
      final smallPack = RankedPack.fromJson(small);
      expect(() => ensureUniqueTruthCallsigns(smallPack), returnsNormally);
    });

    test('generator rejects negative and inverted latency bounds', () {
      final pool = syntheticPoolIndex();
      final invalidResolvers = <LatencyResolver>[
        _negativeLatency,
        _equalLatency,
        _tooLargeLatency,
      ];
      for (final resolver in invalidResolvers) {
        expect(
          () =>
              RankedPackGenerator(
                pool: pool.toPoolEntries(),
                latencyResolver: resolver,
                packLength: 16,
              ).generate(
                questionSeed: 1,
                stationContinent: 'AS',
                variantNonce: 'abababababababababababababababab',
              ),
          throwsA(
            isA<LeaderboardGenerationException>().having(
              (error) => error.code,
              'code',
              'latency_invalid',
            ),
          ),
        );
      }
    });
  });
}
