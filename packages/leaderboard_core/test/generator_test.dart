import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:test/test.dart';

const String _asNonce = '5f2c9a7d41b8e6039c4d7a1e8b2f6c05';
const String _euNonce = '00112233445566778899aabbccddeeff';
const Map<String, String> _prefixes = <String, String>{
  'AF': '5A',
  'AS': 'JA1',
  'EU': 'DL1',
  'NA': 'K1',
  'OC': 'VK2',
  'SA': 'PY1',
};

List<PoolEntry> _syntheticPool({int perContinent = 200}) {
  final entries = <PoolEntry>[];
  for (final continent in kContinentCodes) {
    final prefix = _prefixes[continent]!;
    for (var index = 0; index < perContinent; index++) {
      final suffix = index.toString().padLeft(3, '0');
      entries.add(
        PoolEntry(
          callsign: '$prefix${suffix}A',
          prefix: prefix,
          continent: continent,
        ),
      );
    }
  }
  return entries;
}

({int minServeMs, int minAnswerMs}) _fixedLatency({
  required String callsign,
  required String exchange,
  required String contestId,
}) {
  return (
    minServeMs: 4000 + callsign.length * 10 + exchange.length * 20,
    minAnswerMs: 3000 + callsign.length * 10 + exchange.length * 20,
  );
}

void main() {
  final pool = _syntheticPool();

  group('ranked generator golden sequences', () {
    test('AS sequence matches the independent golden values', () {
      final pack =
          RankedPackGenerator(
            pool: pool,
            latencyResolver: _fixedLatency,
            packLength: 8,
          ).generate(
            questionSeed: 123456789,
            stationContinent: 'AS',
            variantNonce: _asNonce,
          );
      expect(
        <String>[for (final item in pack.items) _formatPackItem(item)],
        <String>[
          '0:VK2171A:2393:VK2:OC',
          '1:K1093A:1021:K1:NA',
          '2:JA1142A:2796:JA1:AS',
          '3:DL1091A:1534:DL1:EU',
          '4:5A107A:54:5A:AF',
          '5:PY1192A:2181:PY1:SA',
          '6:JA1027A:1650:JA1:AS',
          '7:5A151A:1632:5A:AF',
        ],
      );
      expect(extractContinentCodes(pack), <String>[
        'OC',
        'NA',
        'AS',
        'EU',
        'AF',
        'SA',
        'AS',
        'AF',
      ]);
    });

    test('EU sequence matches the independent golden values', () {
      final pack =
          RankedPackGenerator(
            pool: pool,
            latencyResolver: _fixedLatency,
            packLength: 8,
          ).generate(
            questionSeed: 123456789,
            stationContinent: 'EU',
            variantNonce: _euNonce,
          );
      expect(
        <String>[
          for (final item in pack.items) '${item.callsign}:${item.exchange}',
        ],
        <String>[
          'DL1158A:683',
          '5A104A:1153',
          'PY1002A:682',
          '5A195A:96',
          'VK2077A:2064',
          'K1040A:1266',
          'JA1131A:778',
          'DL1046A:1819',
        ],
      );
    });

    test(
      'same inputs reproduce identical packs; nonce changes every field',
      () {
        RankedPack generate(String nonce) =>
            RankedPackGenerator(
              pool: pool,
              latencyResolver: _fixedLatency,
              packLength: 20,
            ).generate(
              questionSeed: 987654321,
              stationContinent: 'NA',
              variantNonce: nonce,
            );
        final first = generate('11111111111111111111111111111111');
        final repeated = generate('11111111111111111111111111111111');
        final other = generate('22222222222222222222222222222222');
        expect(first.encodeBytes(), repeated.encodeBytes());
        expect(first.packHash, repeated.packHash);
        expect(first.packHash, isNot(other.packHash));
        expect(
          first.items.map((item) => item.callsign).toList(),
          isNot(other.items.map((item) => item.callsign).toList()),
        );
      },
    );
  });

  group('ranked generator invariants', () {
    test('builds a balanced 512 pack with all six continents', () {
      final resolverCalls = <String>[];
      ({int minServeMs, int minAnswerMs}) recordLatency({
        required String callsign,
        required String exchange,
        required String contestId,
      }) {
        resolverCalls.add('$callsign|$exchange|$contestId');
        return _fixedLatency(
          callsign: callsign,
          exchange: exchange,
          contestId: contestId,
        );
      }

      // Default packLength is kDefaultPackLength (512).
      final pack =
          RankedPackGenerator(
            pool: pool,
            latencyResolver: recordLatency,
          ).generate(
            questionSeed: 123456789,
            stationContinent: 'AS',
            variantNonce: _asNonce,
          );
      expect(pack.packLength, 512);
      expect(pack.hasUniqueTruthCallsigns, isTrue);
      expect(resolverCalls, hasLength(512));
      expect(resolverCalls.every((call) => call.endsWith('|CQ-WPX')), isTrue);
      for (var i = 0; i < pack.items.length; i++) {
        final item = pack.items[i];
        expect(item.ordinal, i);
        expect(normalizeCallsign(item.callsign), item.callsign);
        expect(normalizeExchange(item.exchange, kContestId), item.exchange);
        expect(item.minAnswerMs, inInclusiveRange(0, item.minServeMs - 1));
        expect(item.minServeMs, lessThanOrEqualTo(kMaxLatencyMs));
      }
      final sameCount = pack.items
          .where((item) => item.continent == 'AS')
          .length;
      expect(sameCount, 128);
      expect(
        pack.maxScore,
        computePackMaxScore(stationContinent: 'AS', items: pack.items),
      );
      final balance = checkSameContinentBalance(pack);
      expect(balance.balanced, isTrue);
      expect(balance.wholeShareExact, isTrue);
      expect(balance.blockSizesValid, isTrue);
      expect(balance.multipleOfFourPrefixesExact, isTrue);
      expect(balance.maxPrefixDeviation, lessThanOrEqualTo(1));
      for (final checkpoint in const <int>[50, 100, 150, 200, 300]) {
        final entry = balance.checkpoints[checkpoint]!;
        expect(
          (entry.actual - entry.expected).abs(),
          lessThanOrEqualTo(1),
          reason: 'checkpoint $checkpoint',
        );
      }
      for (var start = 0; start < 500; start += 20) {
        final blockSame = pack.items
            .sublist(start, start + 20)
            .where((item) => item.continent == 'AS')
            .length;
        expect(blockSame, 5, reason: 'block at $start');
      }
      final tailSame = pack.items
          .sublist(500)
          .where((item) => item.continent == 'AS')
          .length;
      expect(tailSame, 3);
      expect(fastestLegalLastServeMs(pack), greaterThanOrEqualTo(kDurationMs));
      expect(packCoversDuration(pack), isTrue);
    });

    test('rejects invalid generator inputs', () {
      LeaderboardGenerationException? captureFailure(void Function() action) {
        try {
          action();
        } on LeaderboardGenerationException catch (error) {
          return error;
        }
        return null;
      }

      final base = RankedPackGenerator(
        pool: pool,
        latencyResolver: _fixedLatency,
        packLength: 8,
      );
      expect(
        captureFailure(
          () => base.generate(
            questionSeed: 1,
            stationContinent: 'AS',
            variantNonce: 'zz',
          ),
        )?.code,
        'variant_nonce_invalid',
      );
      expect(
        captureFailure(
          () => base.generate(
            questionSeed: 1,
            stationContinent: 'XX',
            variantNonce: _asNonce,
          ),
        )?.code,
        'station_continent_invalid',
      );
      expect(
        captureFailure(
          () =>
              RankedPackGenerator(
                pool: pool,
                latencyResolver: _fixedLatency,
                packLength: 10,
              ).generate(
                questionSeed: 1,
                stationContinent: 'AS',
                variantNonce: _asNonce,
              ),
        )?.code,
        'pack_length_invalid',
      );
      expect(
        captureFailure(
          () =>
              RankedPackGenerator(
                pool: _syntheticPool(perContinent: 4),
                latencyResolver: _fixedLatency,
                packLength: 20,
              ).generate(
                questionSeed: 1,
                stationContinent: 'AS',
                variantNonce: _asNonce,
              ),
        )?.code,
        'pool_too_small',
      );
      expect(
        captureFailure(
          () =>
              RankedPackGenerator(
                pool: <PoolEntry>[
                  ...pool,
                  const PoolEntry(
                    callsign: 'JA1000A',
                    prefix: 'JA1',
                    continent: 'AS',
                  ),
                ],
                latencyResolver: _fixedLatency,
                packLength: 8,
              ).generate(
                questionSeed: 1,
                stationContinent: 'AS',
                variantNonce: _asNonce,
              ),
        )?.code,
        'pool_invalid',
      );
      expect(
        captureFailure(
          () =>
              RankedPackGenerator(
                pool: <PoolEntry>[
                  ...pool,
                  const PoolEntry(
                    callsign: 'ja1zzz',
                    prefix: 'JA1',
                    continent: 'AS',
                  ),
                ],
                latencyResolver: _fixedLatency,
                packLength: 8,
              ).generate(
                questionSeed: 1,
                stationContinent: 'AS',
                variantNonce: _asNonce,
              ),
        )?.code,
        'pool_invalid',
      );
      final badResolvers = <LatencyResolver>[
        _equalLatency,
        _negativeLatency,
        _tooLargeLatency,
      ];
      for (final resolver in badResolvers) {
        expect(
          captureFailure(
            () =>
                RankedPackGenerator(
                  pool: pool,
                  latencyResolver: resolver,
                  packLength: 8,
                ).generate(
                  questionSeed: 1,
                  stationContinent: 'AS',
                  variantNonce: _asNonce,
                ),
          )?.code,
          'latency_invalid',
        );
      }
    });
  });
}

List<String> extractContinentCodes(RankedPack pack) => <String>[
  for (final item in pack.items) item.continent,
];

String _formatPackItem(PackItem item) =>
    '${item.ordinal}:${item.callsign}:${item.exchange}:${item.prefix}:'
    '${item.continent}';

({int minServeMs, int minAnswerMs}) _equalLatency({
  required String callsign,
  required String exchange,
  required String contestId,
}) => (minServeMs: 1000, minAnswerMs: 1000);

({int minServeMs, int minAnswerMs}) _negativeLatency({
  required String callsign,
  required String exchange,
  required String contestId,
}) => (minServeMs: 1000, minAnswerMs: -1);

({int minServeMs, int minAnswerMs}) _tooLargeLatency({
  required String callsign,
  required String exchange,
  required String contestId,
}) => (minServeMs: 600001, minAnswerMs: 10);
