import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/leaderboard_packs.dart';
import 'package:test/test.dart';

import 'test_support.dart';

void main() {
  final manifest = fixtureManifest();
  final pool = syntheticPoolIndex();
  final resolver = contentLatencyResolver(manifest);

  RankedPack generate(
    String continent, {
    String nonce = 'abababababababababababababababab',
  }) => RankedPackGenerator(
    pool: pool.toPoolEntries(),
    latencyResolver: resolver,
    packLength: 16,
  ).generate(questionSeed: 7, stationContinent: continent, variantNonce: nonce);

  group('quality vectors and bandwidth', () {
    test('computes every required measured component', () {
      final pack = generate('AS');
      final vector = computeQualityVector(pack: pack, pool: pool);
      expect(vector.packLength, 16);
      expect(vector.maxScore, pack.maxScore);
      expect(vector.maxScore, 240);
      expect(vector.uniquePrefixCount, 6);
      expect(vector.expectedBase, 2.5);
      expect(vector.baseSum, 40);
      expect(vector.sameContinentShare, 0.25);
      expect(vector.sameContinentCount, 4);
      expect(vector.averageCallsignLength, greaterThan(4));
      expect(vector.averageExchangeLength, greaterThan(0));
      expect(vector.uniqueDxccCount, 6);
      expect(vector.prefixDistribution.keys, hasLength(6));
      expect(vector.dxccDistribution.keys, hasLength(6));
      expect(vector.continentDistribution['AS'], 4);
      expect(vector.continentDistribution.values.reduce((a, b) => a + b), 16);
      final json = vector.toJson();
      expect(json['maxScore'], 240);
      expect(json['prefixDistribution'], isA<Map<String, Object?>>());
    });

    test('accepts variants inside the absolute band', () {
      final pack = generate('NA');
      final vector = computeQualityVector(pack: pack, pool: pool);
      expect(
        evaluateQualityBandwidth(vector: vector, baseline: kSyntheticBaseline),
        isEmpty,
      );
    });

    test('reports every out-of-band reason', () {
      final pack = generate('EU');
      final vector = computeQualityVector(pack: pack, pool: pool);
      const badBaseline = QualityBaseline(
        maxScoreMedian: 100,
        uniquePrefixCountMedian: 100,
        expectedBase: 1,
        sampleCount: 1,
        source: 'test',
      );
      expect(
        evaluateQualityBandwidth(vector: vector, baseline: badBaseline),
        containsAll(<String>[
          'max_score_out_of_band',
          'unique_prefix_count_out_of_band',
          'expected_base_out_of_band',
        ]),
      );
      const invalidBaseline = QualityBaseline(
        maxScoreMedian: 0,
        uniquePrefixCountMedian: 0,
        expectedBase: 0,
        sampleCount: 0,
        source: 'test',
      );
      expect(
        evaluateQualityBandwidth(vector: vector, baseline: invalidBaseline),
        <String>['quality_baseline_invalid'],
      );
    });

    test('same continent share must be exactly 25 percent', () {
      final pack = generate('OC');
      final vector = computeQualityVector(pack: pack, pool: pool);
      final badShare = QualityVector(
        packLength: vector.packLength,
        maxScore: vector.maxScore,
        uniquePrefixCount: vector.uniquePrefixCount,
        expectedBase: vector.expectedBase,
        baseSum: vector.baseSum,
        sameContinentShare: 0.3,
        sameContinentCount: 5,
        averageCallsignLength: vector.averageCallsignLength,
        averageExchangeLength: vector.averageExchangeLength,
        uniqueDxccCount: vector.uniqueDxccCount,
        prefixDistribution: vector.prefixDistribution,
        dxccDistribution: vector.dxccDistribution,
        continentDistribution: vector.continentDistribution,
      );
      expect(
        evaluateQualityBandwidth(
          vector: badShare,
          baseline: kSyntheticBaseline,
        ),
        contains('same_continent_share_invalid'),
      );
    });

    test('baseline uses the median and merges history stats', () {
      final vectors = <QualityVector>[
        for (final continent in kContinentCodes)
          computeQualityVector(pack: generate(continent), pool: pool),
      ];
      final baseline = baselineFromCandidates(vectors);
      expect(baseline.source, 'batch_candidates');
      expect(baseline.sampleCount, 6);
      expect(baseline.maxScoreMedian, 240);
      expect(baseline.uniquePrefixCountMedian, 6);
      expect(baseline.expectedBase, 2.5);

      const history = HistoryPoolStats(
        sampleCount: 100,
        maxScoreMedian: 250,
        uniquePrefixCountMedian: 7,
        expectedBase: 2.55,
      );
      final combined = baselineFromCandidates(vectors, history: history);
      expect(combined.source, 'combined');
      expect(combined.sampleCount, 106);
      expect(combined.maxScoreMedian, greaterThanOrEqualTo(240));
      expect(combined.maxScoreMedian, lessThanOrEqualTo(250));

      final historyOnly = baselineFromCandidates(
        const <QualityVector>[],
        history: history,
      );
      expect(historyOnly.source, 'history_stats');
      expect(historyOnly.sampleCount, 100);
      expect(
        () => baselineFromCandidates(const <QualityVector>[]),
        throwsStateError,
      );
    });

    test('baseline JSON round-trips', () {
      final baseline = QualityBaseline.fromJson(kSyntheticBaseline.toJson());
      expect(baseline.toJson(), kSyntheticBaseline.toJson());
      expect(
        () => QualityBaseline.fromJson(<String, Object?>{'maxScoreMedian': 1}),
        throwsFormatException,
      );
      final stats = HistoryPoolStats.fromJson(
        const HistoryPoolStats(
          sampleCount: 2,
          maxScoreMedian: 100,
          uniquePrefixCountMedian: 10,
          expectedBase: 2.5,
        ).toJson(),
      );
      expect(stats.sampleCount, 2);
      expect(
        () => HistoryPoolStats.fromJson(<String, Object?>{'sampleCount': 2}),
        throwsFormatException,
      );
    });

    test('bandwidth JSON and version defaults are stable', () {
      const bandwidth = QualityBandwidth();
      expect(bandwidth.version, kQualityBandwidthVersion);
      expect(bandwidth.maxScoreRelativeTolerance, 0.02);
      expect(bandwidth.uniquePrefixRelativeTolerance, 0.025);
      expect(bandwidth.expectedBaseRelativeTolerance, 0.01);
      expect(bandwidth.toJson()['version'], 1);
    });
  });
}
