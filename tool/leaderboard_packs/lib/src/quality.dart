import 'dart:math' as math;

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/src/callsign_pool.dart';

/// Quality bandwidth version 1 tolerances (Protocol plan §3.3).
const int kQualityBandwidthVersion = 1;
const double kMaxScoreRelativeTolerance = 0.02;
const double kUniquePrefixRelativeTolerance = 0.025;
const double kExpectedBaseRelativeTolerance = 0.01;
const double kSameContinentShareTarget = 0.25;

/// Measured quality vector of one accepted variant.
class QualityVector {
  const new({
    required this.packLength,
    required this.maxScore,
    required this.uniquePrefixCount,
    required this.expectedBase,
    required this.baseSum,
    required this.sameContinentShare,
    required this.sameContinentCount,
    required this.averageCallsignLength,
    required this.averageExchangeLength,
    required this.uniqueDxccCount,
    required this.prefixDistribution,
    required this.dxccDistribution,
    required this.continentDistribution,
  });

  final int packLength;
  final int maxScore;
  final int uniquePrefixCount;

  /// Expected base points per question (`1 * sameShare + 3 * otherShare`).
  final double expectedBase;
  final int baseSum;
  final double sameContinentShare;
  final int sameContinentCount;
  final double averageCallsignLength;
  final double averageExchangeLength;
  final int uniqueDxccCount;
  final Map<String, int> prefixDistribution;
  final Map<String, int> dxccDistribution;
  final Map<String, int> continentDistribution;

  Map<String, Object?> toJson() => <String, Object?>{
    'packLength': packLength,
    'maxScore': maxScore,
    'uniquePrefixCount': uniquePrefixCount,
    'expectedBase': expectedBase,
    'baseSum': baseSum,
    'sameContinentShare': sameContinentShare,
    'sameContinentCount': sameContinentCount,
    'averageCallsignLength': averageCallsignLength,
    'averageExchangeLength': averageExchangeLength,
    'uniqueDxccCount': uniqueDxccCount,
    'prefixDistribution': prefixDistribution,
    'dxccDistribution': dxccDistribution,
    'continentDistribution': continentDistribution,
  };
}

/// Computes the measured quality vector for [pack].
QualityVector computeQualityVector({
  required RankedPack pack,
  required PoolIndex pool,
}) {
  final prefixes = <String, int>{};
  final dxcc = <String, int>{};
  final continents = <String, int>{
    for (final continent in kContinentCodes) continent: 0,
  };
  var baseSum = 0;
  var sameCount = 0;
  var callsignLength = 0;
  var exchangeLength = 0;
  for (final item in pack.items) {
    prefixes[item.prefix] = (prefixes[item.prefix] ?? 0) + 1;
    final dxccId = pool.dxccIdFor(item.callsign);
    if (dxccId == null) {
      throw StateError(
        'Pack callsign ${item.callsign} is missing from the callsign pool',
      );
    }
    final dxccKey = dxccId.toString();
    dxcc[dxccKey] = (dxcc[dxccKey] ?? 0) + 1;
    continents[item.continent] = (continents[item.continent] ?? 0) + 1;
    final base = basePointsFor(
      itemContinent: item.continent,
      stationContinent: pack.stationContinent,
    );
    baseSum += base;
    if (base == 1) {
      sameCount++;
    }
    callsignLength += item.callsign.runes.length;
    exchangeLength += item.exchange.length;
  }
  final length = pack.packLength;
  return QualityVector(
    packLength: length,
    maxScore: pack.maxScore,
    uniquePrefixCount: prefixes.length,
    expectedBase: baseSum / length,
    baseSum: baseSum,
    sameContinentShare: sameCount / length,
    sameContinentCount: sameCount,
    averageCallsignLength: callsignLength / length,
    averageExchangeLength: exchangeLength / length,
    uniqueDxccCount: dxcc.length,
    prefixDistribution: _sortedMap(prefixes),
    dxccDistribution: _sortedMap(
      dxcc,
      compare: (a, b) => int.parse(a).compareTo(int.parse(b)),
    ),
    continentDistribution: <String, int>{
      for (final continent in kContinentCodes)
        continent: continents[continent] ?? 0,
    },
  );
}

Map<String, int> _sortedMap(
  Map<String, int> source, {
  int Function(String, String)? compare,
}) {
  final keys = source.keys.toList()..sort(compare ?? (a, b) => a.compareTo(b));
  return <String, int>{for (final key in keys) key: source[key]!};
}

/// Global absolute quality band (version 1).
class QualityBandwidth {
  const new({
    this.version = kQualityBandwidthVersion,
    this.maxScoreRelativeTolerance = kMaxScoreRelativeTolerance,
    this.uniquePrefixRelativeTolerance = kUniquePrefixRelativeTolerance,
    this.expectedBaseRelativeTolerance = kExpectedBaseRelativeTolerance,
    this.sameContinentShare = kSameContinentShareTarget,
  });

  final int version;
  final double maxScoreRelativeTolerance;
  final double uniquePrefixRelativeTolerance;
  final double expectedBaseRelativeTolerance;
  final double sameContinentShare;

  Map<String, Object?> toJson() => <String, Object?>{
    'version': version,
    'maxScoreRelativeTolerance': maxScoreRelativeTolerance,
    'uniquePrefixRelativeTolerance': uniquePrefixRelativeTolerance,
    'expectedBaseRelativeTolerance': expectedBaseRelativeTolerance,
    'sameContinentShare': sameContinentShare,
  };
}

/// Absolute band reference derived from the global qualified pool.
class QualityBaseline {
  const new({
    required this.maxScoreMedian,
    required this.uniquePrefixCountMedian,
    required this.expectedBase,
    required this.sampleCount,
    required this.source,
  });

  factory fromJson(Map<String, Object?> json) {
    final maxScore = json['maxScoreMedian'];
    final prefixes = json['uniquePrefixCountMedian'];
    final base = json['expectedBase'];
    final sampleCount = json['sampleCount'];
    final source = json['source'];
    if (maxScore is! num ||
        prefixes is! num ||
        base is! num ||
        sampleCount is! int ||
        source is! String) {
      throw const FormatException('Invalid quality baseline JSON');
    }
    return QualityBaseline(
      maxScoreMedian: maxScore.toDouble(),
      uniquePrefixCountMedian: prefixes.toDouble(),
      expectedBase: base.toDouble(),
      sampleCount: sampleCount,
      source: source,
    );
  }

  final double maxScoreMedian;
  final double uniquePrefixCountMedian;
  final double expectedBase;
  final int sampleCount;

  /// `batch_candidates`, `history_stats` or `combined`.
  final String source;

  Map<String, Object?> toJson() => <String, Object?>{
    'maxScoreMedian': maxScoreMedian,
    'uniquePrefixCountMedian': uniquePrefixCountMedian,
    'expectedBase': expectedBase,
    'sampleCount': sampleCount,
    'source': source,
  };
}

/// Historical available-pool statistics merged into the global baseline.
class HistoryPoolStats {
  const new({
    required this.sampleCount,
    required this.maxScoreMedian,
    required this.uniquePrefixCountMedian,
    required this.expectedBase,
  });

  factory fromJson(Map<String, Object?> json) {
    final sampleCount = json['sampleCount'];
    final maxScore = json['maxScoreMedian'];
    final prefixes = json['uniquePrefixCountMedian'];
    final base = json['expectedBase'];
    if (sampleCount is! int ||
        maxScore is! num ||
        prefixes is! num ||
        base is! num) {
      throw const FormatException('Invalid history pool stats JSON');
    }
    return HistoryPoolStats(
      sampleCount: sampleCount,
      maxScoreMedian: maxScore.toDouble(),
      uniquePrefixCountMedian: prefixes.toDouble(),
      expectedBase: base.toDouble(),
    );
  }

  final int sampleCount;
  final double maxScoreMedian;
  final double uniquePrefixCountMedian;
  final double expectedBase;

  Map<String, Object?> toJson() => <String, Object?>{
    'sampleCount': sampleCount,
    'maxScoreMedian': maxScoreMedian,
    'uniquePrefixCountMedian': uniquePrefixCountMedian,
    'expectedBase': expectedBase,
  };
}

/// Rejection reasons of the absolute bandwidth for one quality vector.
List<String> evaluateQualityBandwidth({
  required QualityVector vector,
  required QualityBaseline baseline,
  QualityBandwidth bandwidth = const QualityBandwidth(),
}) {
  final reasons = <String>[];
  if (baseline.maxScoreMedian <= 0 ||
      baseline.uniquePrefixCountMedian <= 0 ||
      baseline.expectedBase <= 0) {
    return const <String>['quality_baseline_invalid'];
  }
  if ((vector.maxScore - baseline.maxScoreMedian).abs() >
      bandwidth.maxScoreRelativeTolerance * baseline.maxScoreMedian) {
    reasons.add('max_score_out_of_band');
  }
  if ((vector.uniquePrefixCount - baseline.uniquePrefixCountMedian).abs() >
      bandwidth.uniquePrefixRelativeTolerance *
          baseline.uniquePrefixCountMedian) {
    reasons.add('unique_prefix_count_out_of_band');
  }
  if ((vector.expectedBase - baseline.expectedBase).abs() >
      bandwidth.expectedBaseRelativeTolerance * baseline.expectedBase) {
    reasons.add('expected_base_out_of_band');
  }
  if ((vector.sameContinentShare - bandwidth.sameContinentShare).abs() >
          1e-12 ||
      vector.sameContinentCount * 4 != vector.packLength) {
    reasons.add('same_continent_share_invalid');
  }
  return reasons;
}

/// Computes a baseline from measured batch candidates.
QualityBaseline baselineFromCandidates(
  List<QualityVector> vectors, {
  HistoryPoolStats? history,
}) {
  if (vectors.isEmpty) {
    if (history != null && history.sampleCount > 0) {
      return QualityBaseline(
        maxScoreMedian: history.maxScoreMedian,
        uniquePrefixCountMedian: history.uniquePrefixCountMedian,
        expectedBase: history.expectedBase,
        sampleCount: history.sampleCount,
        source: 'history_stats',
      );
    }
    throw StateError('Cannot compute a quality baseline from an empty pool');
  }
  final maxScores = vectors.map((v) => v.maxScore.toDouble()).toList();
  final prefixes = vectors.map((v) => v.uniquePrefixCount.toDouble()).toList();
  final bases = vectors.map((v) => v.expectedBase).toList();
  final batchMax = _median(maxScores);
  final batchPrefix = _median(prefixes);
  final batchBase = _median(bases);
  if (history == null || history.sampleCount <= 0) {
    return QualityBaseline(
      maxScoreMedian: batchMax,
      uniquePrefixCountMedian: batchPrefix,
      expectedBase: batchBase,
      sampleCount: vectors.length,
      source: 'batch_candidates',
    );
  }
  return QualityBaseline(
    maxScoreMedian: _weightedMedianTwo(
      history.maxScoreMedian,
      history.sampleCount,
      batchMax,
      vectors.length,
    ),
    uniquePrefixCountMedian: _weightedMedianTwo(
      history.uniquePrefixCountMedian,
      history.sampleCount,
      batchPrefix,
      vectors.length,
    ),
    expectedBase: _weightedMedianTwo(
      history.expectedBase,
      history.sampleCount,
      batchBase,
      vectors.length,
    ),
    sampleCount: history.sampleCount + vectors.length,
    source: 'combined',
  );
}

double _median(List<double> values) {
  final sorted = List<double>.of(values)..sort();
  final middle = sorted.length ~/ 2;
  if (sorted.length.isOdd) {
    return sorted[middle];
  }
  return (sorted[middle - 1] + sorted[middle]) / 2;
}

double _weightedMedianTwo(
  num first,
  int firstWeight,
  num second,
  int secondWeight,
) {
  if (firstWeight <= 0) {
    return second.toDouble();
  }
  if (secondWeight <= 0) {
    return first.toDouble();
  }
  final low = math.min(first, second).toDouble();
  final high = math.max(first, second).toDouble();
  final total = firstWeight + secondWeight;
  final lowWeight = first <= second ? firstWeight : secondWeight;
  final highWeight = first <= second ? secondWeight : firstWeight;
  if (lowWeight * 2 > total) {
    return low;
  }
  if (highWeight * 2 > total) {
    return high;
  }
  return (low + high) / 2;
}
