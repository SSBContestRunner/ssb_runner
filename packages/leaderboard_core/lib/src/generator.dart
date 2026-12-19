import 'package:leaderboard_core/src/constants.dart';
import 'package:leaderboard_core/src/normalization.dart';
import 'package:leaderboard_core/src/pack.dart';
import 'package:leaderboard_core/src/random.dart';

final RegExp _noncePattern = RegExp(r'^[0-9a-f]{32}$');
final RegExp _prefixPattern = RegExp(r'^[A-Z0-9]{1,16}$');

/// Stream labels for [LeaderboardRandom.derive]. Keeping them separate means a
/// change in one domain's draw count never shifts another domain.
const String kPoolStreamPrefix = 'pool';
const String kPlacementStream = 'placement';
const String kExchangeStream = 'exchange';

/// One callsign candidate supplied to the ranked pack generator.
class PoolEntry {
  const new({
    required this.callsign,
    required this.prefix,
    required this.continent,
  });

  final String callsign;
  final String prefix;
  final String continent;
}

/// Version and fixed contest parameters written into a generated pack.
class PackVersions {
  const new({
    this.contestId = kContestId,
    this.modeId = kModeId,
    this.difficultyId = kDifficultyId,
    this.durationSeconds = kDurationSeconds,
    this.rulesetVersion = kRulesetVersion,
    this.contentVersion = kContentVersion,
    this.generatorVersion = kGeneratorVersion,
    this.seedPoolVersion = kSeedPoolVersion,
  });

  final String contestId;
  final String modeId;
  final String difficultyId;
  final int durationSeconds;
  final int rulesetVersion;
  final String contentVersion;
  final int generatorVersion;
  final int seedPoolVersion;
}

/// Resolves the content latency manifest entry for a truth question.
typedef LatencyResolver = ({int minServeMs, int minAnswerMs}) Function({
  required String callsign,
  required String exchange,
  required String contestId,
});

/// Machine-coded failure raised by the generator before a pack is built.
class LeaderboardGenerationException implements Exception {
  const new(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'LeaderboardGenerationException($code): $message';
}

/// Deterministic ranked balanced pack generator (Protocol v1 + profile L2).
///
/// Layout for a pack length `N` that is a multiple of four:
/// * `N / 4` same-continent items and `3N / 4` cross-continent items;
/// * the cross-continent quota is split over the other five continents by
///   available pool counts with the largest-remainder method;
/// * items are grouped into 4-item micro-blocks, each with exactly one
///   same-continent item at a deterministically drawn position and three
///   cross-continent items. Every 20 items therefore contain exactly 5
///   same-continent items and a 12-item tail contains 3. Every prefix of a
///   multiple of four has exactly `k / 4` same-continent items, and the
///   documented checkpoints (50, 100, 150, 200, 300 and the whole pack) stay
///   within ±1 of `N / 4`.
///
/// All selection uses [LeaderboardRandom] streams derived from
/// `(questionSeed, stationContinent, variantNonce)`; truth strings are
/// pre-normalized and validated by [RankedPack].
class RankedPackGenerator {
  new({
    required List<PoolEntry> pool,
    required this.latencyResolver,
    this.versions = const PackVersions(),
    this.packLength = kDefaultPackLength,
  }) : pool = List.unmodifiable(pool);

  final List<PoolEntry> pool;
  final LatencyResolver latencyResolver;
  final PackVersions versions;
  final int packLength;

  /// Generates the pack for one variant `(questionSeed, stationContinent,
  /// variantNonce)`.
  RankedPack generate({
    required Object questionSeed,
    required String stationContinent,
    required String variantNonce,
  }) {
    _validateInputs(stationContinent, variantNonce);
    final byContinent = _validatedPoolByContinent();
    final shuffled = <String, List<PoolEntry>>{
      for (final continent in kContinentCodes)
        continent: _shuffledPool(
          byContinent[continent]!,
          questionSeed: questionSeed,
          stationContinent: stationContinent,
          variantNonce: variantNonce,
          continent: continent,
        ),
    };
    final groupCount = packLength ~/ kPackLengthStep;
    final sameCount = groupCount;
    final otherCount = groupCount * 3;
    final stationPool = byContinent[stationContinent]!;
    if (stationPool.length < sameCount) {
      throw LeaderboardGenerationException(
        'pool_too_small',
        'continent $stationContinent has ${stationPool.length} callsigns, '
            'needs $sameCount',
      );
    }
    final otherAllocation = _allocateOtherContinents(
      stationContinent: stationContinent,
      otherCount: otherCount,
      poolCounts: <String, int>{
        for (final entry in byContinent.entries) entry.key: entry.value.length,
      },
    );
    final sameSelected = shuffled[stationContinent]!.sublist(0, sameCount);
    final othersSelected = <PoolEntry>[];
    for (final continent in kContinentCodes) {
      if (continent == stationContinent) {
        continue;
      }
      final count = otherAllocation[continent]!;
      othersSelected.addAll(shuffled[continent]!.sublist(0, count));
    }
    final placement = LeaderboardRandom.derive(
      questionSeed: questionSeed,
      stationContinent: stationContinent,
      variantNonce: variantNonce,
      stream: kPlacementStream,
    )..shuffle(othersSelected);
    final ordered = <PoolEntry>[];
    for (var group = 0; group < groupCount; group++) {
      final samePosition = placement.nextInt(kPackLengthStep);
      var otherCursor = group * 3;
      for (var position = 0; position < kPackLengthStep; position++) {
        if (position == samePosition) {
          ordered.add(sameSelected[group]);
        } else {
          ordered.add(othersSelected[otherCursor]);
          otherCursor++;
        }
      }
    }
    final exchanges = LeaderboardRandom.derive(
      questionSeed: questionSeed,
      stationContinent: stationContinent,
      variantNonce: variantNonce,
      stream: kExchangeStream,
    );
    final items = <PackItem>[];
    for (var ordinal = 0; ordinal < ordered.length; ordinal++) {
      final entry = ordered[ordinal];
      final exchange = (exchanges.nextInt(3000) + 1).toString();
      _assertTruth(entry, exchange);
      final latency = latencyResolver(
        callsign: entry.callsign,
        exchange: exchange,
        contestId: versions.contestId,
      );
      if (latency.minAnswerMs < 0 ||
          latency.minAnswerMs >= latency.minServeMs ||
          latency.minServeMs > kMaxLatencyMs) {
        throw LeaderboardGenerationException(
          'latency_invalid',
          'item $ordinal (${entry.callsign}) has invalid latencies: '
              'minAnswerMs=${latency.minAnswerMs}, '
              'minServeMs=${latency.minServeMs}',
        );
      }
      items.add(
        PackItem(
          ordinal: ordinal,
          callsign: entry.callsign,
          exchange: exchange,
          prefix: entry.prefix,
          continent: entry.continent,
          minServeMs: latency.minServeMs,
          minAnswerMs: latency.minAnswerMs,
        ),
      );
    }
    final maxScore = computePackMaxScore(
      stationContinent: stationContinent,
      items: items,
    );
    return RankedPack(
      contestId: versions.contestId,
      modeId: versions.modeId,
      difficultyId: versions.difficultyId,
      durationSeconds: versions.durationSeconds,
      rulesetVersion: versions.rulesetVersion,
      contentVersion: versions.contentVersion,
      generatorVersion: versions.generatorVersion,
      seedPoolVersion: versions.seedPoolVersion,
      stationContinent: stationContinent,
      variantNonce: variantNonce,
      maxScore: maxScore,
      items: items,
    );
  }

  void _validateInputs(String stationContinent, String variantNonce) {
    if (packLength < kPackLengthStep || packLength % kPackLengthStep != 0) {
      throw LeaderboardGenerationException(
        'pack_length_invalid',
        'packLength $packLength must be a positive multiple of '
            '$kPackLengthStep',
      );
    }
    if (!isContinentCode(stationContinent)) {
      throw LeaderboardGenerationException(
        'station_continent_invalid',
        'unknown stationContinent: $stationContinent',
      );
    }
    if (!_noncePattern.hasMatch(variantNonce)) {
      throw const LeaderboardGenerationException(
        'variant_nonce_invalid',
        'variantNonce must be 32 lower-case hex characters',
      );
    }
  }

  Map<String, List<PoolEntry>> _validatedPoolByContinent() {
    final byContinent = <String, List<PoolEntry>>{
      for (final continent in kContinentCodes) continent: <PoolEntry>[],
    };
    final seen = <String>{};
    for (final entry in pool) {
      if (!isContinentCode(entry.continent)) {
        throw LeaderboardGenerationException(
          'pool_invalid',
          'pool entry ${entry.callsign} has invalid continent '
              '${entry.continent}',
        );
      }
      final normalized = normalizeCallsign(entry.callsign);
      if (normalized == null || normalized != entry.callsign) {
        throw LeaderboardGenerationException(
          'pool_invalid',
          'pool callsign is not normalized truth: ${entry.callsign}',
        );
      }
      if (!_prefixPattern.hasMatch(entry.prefix)) {
        throw LeaderboardGenerationException(
          'pool_invalid',
          'pool entry ${entry.callsign} has invalid prefix ${entry.prefix}',
        );
      }
      if (!seen.add(entry.callsign)) {
        throw LeaderboardGenerationException(
          'pool_invalid',
          'duplicate pool callsign: ${entry.callsign}',
        );
      }
      byContinent[entry.continent]!.add(entry);
    }
    for (final list in byContinent.values) {
      list.sort((a, b) => a.callsign.compareTo(b.callsign));
    }
    return byContinent;
  }

  List<PoolEntry> _shuffledPool(
    List<PoolEntry> entries, {
    required Object questionSeed,
    required String stationContinent,
    required String variantNonce,
    required String continent,
  }) {
    final copy = List<PoolEntry>.of(entries);
    LeaderboardRandom.derive(
      questionSeed: questionSeed,
      stationContinent: stationContinent,
      variantNonce: variantNonce,
      stream: '$kPoolStreamPrefix|$continent',
    ).shuffle(copy);
    return copy;
  }

  Map<String, int> _allocateOtherContinents({
    required String stationContinent,
    required int otherCount,
    required Map<String, int> poolCounts,
  }) {
    final others = <String>[
      for (final continent in kContinentCodes)
        if (continent != stationContinent) continent,
    ];
    final weights = <String, int>{
      for (final continent in others) continent: poolCounts[continent]!,
    };
    final totalWeight = weights.values.fold<int>(
      0,
      (sum, value) => sum + value,
    );
    if (totalWeight <= 0) {
      throw const LeaderboardGenerationException(
        'pool_too_small',
        'no cross-continent callsigns are available',
      );
    }
    final allocation = <String, int>{};
    final remainders = <({String continent, int remainder, int order})>[];
    var allocated = 0;
    for (var i = 0; i < others.length; i++) {
      final continent = others[i];
      final numerator = otherCount * weights[continent]!;
      final base = numerator ~/ totalWeight;
      allocation[continent] = base;
      allocated += base;
      remainders.add((
        continent: continent,
        remainder: numerator % totalWeight,
        order: i,
      ));
    }
    remainders.sort((a, b) {
      final byRemainder = b.remainder.compareTo(a.remainder);
      return byRemainder != 0 ? byRemainder : a.order.compareTo(b.order);
    });
    var remaining = otherCount - allocated;
    for (final entry in remainders) {
      if (remaining == 0) {
        break;
      }
      allocation[entry.continent] = allocation[entry.continent]! + 1;
      remaining--;
    }
    for (final continent in others) {
      final count = allocation[continent]!;
      if (count > poolCounts[continent]!) {
        throw LeaderboardGenerationException(
          'pool_too_small',
          'continent $continent has ${poolCounts[continent]} callsigns, '
              'needs $count',
        );
      }
    }
    return allocation;
  }

  void _assertTruth(PoolEntry entry, String exchange) {
    final normalizedCallsign = normalizeCallsign(entry.callsign);
    if (normalizedCallsign != entry.callsign) {
      throw const LeaderboardGenerationException(
        'pool_invalid',
        'generated callsign is not normalized truth',
      );
    }
    final normalizedExchange = normalizeExchange(exchange, versions.contestId);
    if (normalizedExchange != exchange) {
      throw LeaderboardGenerationException(
        'pool_invalid',
        'generated exchange $exchange is not normalized truth',
      );
    }
  }
}

/// Convenience wrapper around [RankedPackGenerator.generate].
RankedPack generateRankedPack({
  required List<PoolEntry> pool,
  required LatencyResolver latencyResolver,
  required Object questionSeed,
  required String stationContinent,
  required String variantNonce,
  PackVersions versions = const PackVersions(),
  int packLength = kDefaultPackLength,
}) {
  return RankedPackGenerator(
    pool: pool,
    latencyResolver: latencyResolver,
    versions: versions,
    packLength: packLength,
  ).generate(
    questionSeed: questionSeed,
    stationContinent: stationContinent,
    variantNonce: variantNonce,
  );
}

/// Balance report for the same-continent quota of one pack.
class SameContinentBalance {
  const new({
    required this.packLength,
    required this.sameContinentCount,
    required this.expectedWholeCount,
    required this.maxPrefixDeviation,
    required this.checkpoints,
    required this.blockSizesValid,
    required this.multipleOfFourPrefixesExact,
  });

  final int packLength;
  final int sameContinentCount;
  final double expectedWholeCount;

  /// Maximum `|count - k/4|` across the documented checkpoints.
  final double maxPrefixDeviation;

  /// `prefixLength -> (actual, expected)` for each checked prefix.
  final Map<int, ({int actual, double expected})> checkpoints;

  /// Every full 20-item block has 5 same-continent items and every tail block
  /// has `length / 4`.
  final bool blockSizesValid;

  /// Every prefix whose length is a multiple of four has exactly `k / 4`.
  final bool multipleOfFourPrefixesExact;

  bool get wholeShareExact => sameContinentCount * 4 == packLength;
  bool get withinOneAtCheckpoints => maxPrefixDeviation <= 1.0;
  bool get balanced =>
      wholeShareExact &&
      withinOneAtCheckpoints &&
      blockSizesValid &&
      multipleOfFourPrefixesExact;
}

/// Checks the deterministic block/prefix same-continent layout of [pack].
SameContinentBalance checkSameContinentBalance(RankedPack pack) {
  final same = <bool>[
    for (final item in pack.items) item.continent == pack.stationContinent,
  ];
  final n = same.length;
  final total = same.where((value) => value).length;
  var maxDeviation = 0.0;
  final checkpoints = <int, ({int actual, double expected})>{};
  final prefixLengths = <int>{
    for (var k = kPackLengthStep; k <= n; k += kPackLengthStep) k,
    for (final k in const <int>[50, 100, 150, 200, 300])
      if (k <= n) k,
    n,
  }.toList()..sort();
  var count = 0;
  var cursor = 0;
  var multipleOfFourExact = true;
  for (final k in prefixLengths) {
    while (cursor < k) {
      if (same[cursor]) {
        count++;
      }
      cursor++;
    }
    final expected = k / kPackLengthStep;
    final deviation = (count - expected).abs();
    if (deviation > maxDeviation) {
      maxDeviation = deviation;
    }
    if (k % kPackLengthStep == 0 && count * kPackLengthStep != k) {
      multipleOfFourExact = false;
    }
    checkpoints[k] = (actual: count, expected: expected);
  }
  var blockSizesValid = true;
  for (var start = 0; start < n; start += 20) {
    final end = start + 20 <= n ? start + 20 : n;
    var blockSame = 0;
    for (var i = start; i < end; i++) {
      if (same[i]) {
        blockSame++;
      }
    }
    final length = end - start;
    if (length % kPackLengthStep != 0 ||
        blockSame * kPackLengthStep != length) {
      blockSizesValid = false;
    }
  }
  return SameContinentBalance(
    packLength: n,
    sameContinentCount: total,
    expectedWholeCount: n / kPackLengthStep,
    maxPrefixDeviation: maxDeviation,
    checkpoints: checkpoints,
    blockSizesValid: blockSizesValid,
    multipleOfFourPrefixesExact: multipleOfFourExact,
  );
}

/// Earliest time the last pack item can legally be served: the sum of
/// `minServeMs` of all preceding items. A pack covers a 1800 s run when this
/// value is at least [kDurationMs].
int fastestLegalLastServeMs(RankedPack pack) {
  var total = 0;
  for (var i = 0; i + 1 < pack.packLength; i++) {
    total += pack.items[i].minServeMs;
  }
  return total;
}

/// Whether the pack cannot be exhausted before [durationMs] even on the
/// fastest legal timeline.
bool packCoversDuration(RankedPack pack, {int durationMs = kDurationMs}) =>
    fastestLegalLastServeMs(pack) >= durationMs;
