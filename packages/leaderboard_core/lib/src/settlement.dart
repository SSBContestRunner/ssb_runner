import 'package:leaderboard_core/src/constants.dart';
import 'package:leaderboard_core/src/events.dart';
import 'package:leaderboard_core/src/normalization.dart';
import 'package:leaderboard_core/src/pack.dart';

/// Independent absolute score ceiling derived only from the number of items.
///
/// A correct item is worth at most 3 base points and there can be at most one
/// multiplier per item, so any legal verified score satisfies
/// `score <= 3 * n * n`. When [servedCount] is given, the bound applies to the
/// served subset; otherwise the whole [packLength] is used.
int absoluteScoreUpperBound({required int packLength, int? servedCount}) {
  if (packLength < 0) {
    throw RangeError.value(packLength, 'packLength');
  }
  final scope = servedCount ?? packLength;
  if (scope < 0) {
    throw RangeError.value(scope, 'servedCount');
  }
  return 3 * scope * scope;
}

/// Verified settlement of one run (Protocol v1 §4).
///
/// Deduplication happens strictly before correctness:
/// 1. `served` is scanned ascending; the first occurrence of each truth
///    callsign keeps its ordinal, later duplicate truth callsigns are dropped.
/// 2. `answers` is scanned ascending; answers referencing a dropped ordinal are
///    discarded, then the first answer for each truth callsign is kept.
///
/// Only fully correct answers (callsign and exchange both equal the normalized
/// truth) add base points and prefixes. A normalized callsign that differs from
/// the truth is a wrong callsign and adds `base` to the penalty pool (exchange
/// is ignored). A correct callsign with a wrong or un-normalizable exchange is
/// NIL. A structurally invalid callsign cannot be classified as a wrong
/// callsign; it is counted as NIL here because structure errors are rejected
/// before settlement.
SettlementResult settleVerified({
  required RankedPack pack,
  required String stationContinent,
  required List<ServedEvent> served,
  required List<AnswerEvent> answers,
}) {
  if (!isContinentCode(stationContinent)) {
    throw ArgumentError.value(
      stationContinent,
      'stationContinent',
      'must be one of ${kContinentCodes.join(', ')}',
    );
  }
  final keptServed = _dedupeServed(pack, served);
  final dedupedAnswers = _dedupeAnswers(pack, answers, keptServed.toSet());

  var correctBase = 0;
  var penalizedBase = 0;
  var penalizedCount = 0;
  var nilCount = 0;
  var verifiedQsoCount = 0;
  final correctPrefixes = <String>{};
  final dedupedAnswerOrdinals = <int>[];
  for (final answer in dedupedAnswers) {
    dedupedAnswerOrdinals.add(answer.ordinal);
    final item = pack.items[answer.ordinal];
    final base = basePointsFor(
      itemContinent: item.continent,
      stationContinent: stationContinent,
    );
    final normalizedCall = normalizeCallsign(answer.callsign);
    final normalizedExchange = normalizeExchange(
      answer.exchange,
      pack.contestId,
    );
    if (normalizedCall == item.callsign &&
        normalizedExchange == item.exchange) {
      correctBase += base;
      verifiedQsoCount += 1;
      correctPrefixes.add(item.prefix);
      continue;
    }
    if (normalizedCall != null && normalizedCall != item.callsign) {
      penalizedBase += base;
      penalizedCount += 1;
      continue;
    }
    nilCount += 1;
  }

  final correctMultipliers = correctPrefixes.length;
  final rawScore = correctBase * correctMultipliers - 2 * penalizedBase;
  final verifiedScore = rawScore > 0 ? rawScore : 0;

  var servedBase = 0;
  final servedPrefixes = <String>{};
  for (final ordinal in keptServed) {
    final item = pack.items[ordinal];
    servedBase += basePointsFor(
      itemContinent: item.continent,
      stationContinent: stationContinent,
    );
    servedPrefixes.add(item.prefix);
  }
  final maxScoreForServed = servedBase * servedPrefixes.length;
  final upperBound = absoluteScoreUpperBound(
    packLength: pack.packLength,
    servedCount: keptServed.length,
  );
  return SettlementResult(
    verifiedScore: verifiedScore,
    verifiedQsoCount: verifiedQsoCount,
    normalizedScore: verifiedScore / pack.maxScore,
    maxScoreForServed: maxScoreForServed,
    packMaxScore: pack.maxScore,
    correctBase: correctBase,
    correctMultipliers: correctMultipliers,
    penalizedBase: penalizedBase,
    penalizedCount: penalizedCount,
    nilCount: nilCount,
    dedupedServedOrdinals: List.unmodifiable(keptServed),
    dedupedAnswerOrdinals: List.unmodifiable(dedupedAnswerOrdinals),
    absoluteUpperBound: upperBound,
  );
}

List<int> _dedupeServed(RankedPack pack, List<ServedEvent> served) {
  final sorted = List<ServedEvent>.of(served)
    ..sort((a, b) => a.ordinal.compareTo(b.ordinal));
  final kept = <int>[];
  final seenTruthCallsigns = <String>{};
  for (final event in sorted) {
    if (event.ordinal < 0 || event.ordinal >= pack.packLength) {
      throw ArgumentError.value(
        event.ordinal,
        'served.ordinal',
        'outside 0..${pack.packLength - 1}',
      );
    }
    final truthCallsign = pack.items[event.ordinal].callsign;
    if (seenTruthCallsigns.add(truthCallsign)) {
      kept.add(event.ordinal);
    }
  }
  return kept;
}

List<AnswerEvent> _dedupeAnswers(
  RankedPack pack,
  List<AnswerEvent> answers,
  Set<int> keptServedOrdinals,
) {
  final sorted = List<AnswerEvent>.of(answers)
    ..sort((a, b) => a.ordinal.compareTo(b.ordinal));
  final kept = <AnswerEvent>[];
  final seenTruthCallsigns = <String>{};
  for (final answer in sorted) {
    if (answer.ordinal < 0 || answer.ordinal >= pack.packLength) {
      throw ArgumentError.value(
        answer.ordinal,
        'answer.ordinal',
        'outside 0..${pack.packLength - 1}',
      );
    }
    if (!keptServedOrdinals.contains(answer.ordinal)) {
      continue;
    }
    if (seenTruthCallsigns.add(pack.items[answer.ordinal].callsign)) {
      kept.add(answer);
    }
  }
  return kept;
}

/// Result of verified settlement including bound flags for server integrity.
class SettlementResult {
  const new({
    required this.verifiedScore,
    required this.verifiedQsoCount,
    required this.normalizedScore,
    required this.maxScoreForServed,
    required this.packMaxScore,
    required this.correctBase,
    required this.correctMultipliers,
    required this.penalizedBase,
    required this.penalizedCount,
    required this.nilCount,
    required this.dedupedServedOrdinals,
    required this.dedupedAnswerOrdinals,
    required this.absoluteUpperBound,
  });

  final int verifiedScore;
  final int verifiedQsoCount;

  /// `verifiedScore / pack.maxScore`; denominator is the full pack maximum.
  final double normalizedScore;

  /// Upper bound of an all-correct run over the deduplicated served subset.
  final int maxScoreForServed;

  /// The full pack maximum from the ticket's pack.
  final int packMaxScore;
  final int correctBase;
  final int correctMultipliers;
  final int penalizedBase;
  final int penalizedCount;
  final int nilCount;
  final List<int> dedupedServedOrdinals;
  final List<int> dedupedAnswerOrdinals;

  /// Independent absolute ceiling `3 * n * n` for the served subset.
  final int absoluteUpperBound;

  bool get scoreExceedsServedBound => verifiedScore > maxScoreForServed;
  bool get servedBoundExceedsPackMaxScore => maxScoreForServed > packMaxScore;
  bool get exceedsAbsoluteUpperBound =>
      verifiedScore > absoluteUpperBound ||
      maxScoreForServed > absoluteUpperBound;

  /// True when any server-side score bound failed and must map to
  /// `503 not_committed` / package integrity handling rather than a player
  /// rejection.
  bool get hasIntegrityFailure =>
      scoreExceedsServedBound ||
      servedBoundExceedsPackMaxScore ||
      exceedsAbsoluteUpperBound;
}
