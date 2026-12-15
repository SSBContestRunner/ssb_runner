import 'dart:math';

import 'package:ssb_runner/common/calculate_list_diff.dart';
import 'package:ssb_runner/common/callsign_parts.dart';
import 'package:ssb_runner/common/constants.dart';

/// Outcome of matching an operator's (possibly partial) callsign against the
/// callers currently audible in a round.
sealed class PileupMatchResult {
  const new();
}

/// The submitted callsign exactly matches one caller.
class PileupMatchExact extends PileupMatchResult {
  const new(this.callsign, {this.basis = 'exact'});

  final String callsign;

  /// Stable identifier of the rule that produced the match, for diagnostics.
  final String basis;
}

/// The submitted partial callsign uniquely identifies one caller.
class PileupMatchPartial extends PileupMatchResult {
  const new(this.callsign, {this.basis = 'partial'});

  final String callsign;

  /// Stable identifier of the rule that produced the match, for diagnostics.
  final String basis;
}

/// Multiple callers match at the highest matching tier, so the operator must
/// disambiguate instead of locking onto a guess.
class PileupMatchAmbiguous extends PileupMatchResult {
  const new(this.candidates, {this.bases = const {}});

  final List<String> candidates;

  /// Rule identifier per candidate in [candidates], for diagnostics.
  final Map<String, String> bases;
}

/// No caller matches the submitted text.
class PileupMatchNone extends PileupMatchResult {
  const new();
}

/// How the round restricts matching.
class PileupScope {
  const new({this.isMultiStation, this.isNarrowedSubset = false});

  /// Whether this round is a real pile-up, including when only one caller
  /// remains selectable. When null the scene is inferred from the candidate
  /// count, which keeps single-caller callers working unchanged.
  final bool? isMultiStation;

  /// Whether the passed list is an already-narrowed replay subset. It no longer
  /// changes single-character eligibility (the list itself is the search
  /// scope) and it keeps an outside primary from being added to the subset.
  final bool isNarrowedSubset;
}

/// Resolves which caller (if any) [submit] targets among [pileupCallsigns].
///
/// A single-station round delegates to [shouldRepeatCallsign], which recognizes
/// prefixes, suffixes, and bounded mismatches.
///
/// In a multi-station pile-up the tiers run in order and the first tier with
/// hits decides:
/// 1. Exact full callsign.
/// 2. Single-character input matches the first character of the full callsign,
///    the first character of the core (slash-stripped) callsign, or the last
///    letter of the core callsign. The union is taken, so `P` selects both
///    `S50P` (last letter) and `PY2PIC` (first letter). A digit may match the
///    first character (e.g. `9` -> `9A44FF`). No middle substring, fuzzy match
///    or digit-tail guess runs for a single character, so `/P` never makes `P`
///    match `2E0KDT/P`.
/// 3. Two or more characters check prefix/suffix edges (on both full and
///    slash-stripped base callsigns) and the complete suffix.
/// 4. Contiguous substring match.
/// 5. (Length >= 3) bounded typo tolerance on both the full/base callsign and
///    3+ letter suffixes (max 1 mismatch on the suffix).
/// A unique match at the highest hit tier selects that caller; ties report
/// [PileupMatchAmbiguous].
PileupMatchResult matchPileupCallsign({
  required String submit,
  required List<String> pileupCallsigns,
  required String primaryCallsign,
  PileupScope scope = const PileupScope(),
}) {
  final normalized = submit.trim().toUpperCase();
  if (normalized.isEmpty) {
    return const PileupMatchNone();
  }

  final candidates = _candidates(
    pileupCallsigns,
    primaryCallsign: primaryCallsign,
    isNarrowedSubset: scope.isNarrowedSubset,
  );
  if (candidates.isEmpty) {
    return const PileupMatchNone();
  }

  // Single-station rounds preserve the single-caller matching rule.
  if (_isSingleStation(candidates, isMultiStation: scope.isMultiStation)) {
    return _matchSingleStation(candidates.single, normalized);
  }
  return _matchTiers(candidates, normalized);
}

/// The audible callers, de-duplicated by full callsign, with the primary
/// caller first unless the list is an already-narrowed subset.
List<_Caller> _candidates(
  List<String> pileupCallsigns, {
  required String primaryCallsign,
  required bool isNarrowedSubset,
}) {
  final candidates = <_Caller>[];
  final seen = <String>{};
  for (final call in pileupCallsigns) {
    _addCaller(candidates, seen, call);
  }
  final primaryParts = parseCallsignParts(primaryCallsign);
  if (!isNarrowedSubset && primaryParts.full.isNotEmpty) {
    if (seen.add(primaryParts.full)) {
      candidates.insert(0, _Caller(primaryCallsign, primaryParts));
    }
  }
  return candidates;
}

bool _isSingleStation(
  List<_Caller> candidates, {
  required bool? isMultiStation,
}) {
  final multi = isMultiStation ?? candidates.length > 1;
  return !multi && candidates.length == 1;
}

PileupMatchResult _matchSingleStation(_Caller target, String normalized) {
  if (normalized == target.parts.full) {
    return PileupMatchExact(target.callsign);
  }
  final repeats = shouldRepeatCallsign(
    answer: target.callsign,
    submit: normalized,
  );
  final contained =
      normalized.length >= 2 && target.parts.full.contains(normalized);
  if (repeats || contained) {
    return PileupMatchPartial(target.callsign);
  }
  return const PileupMatchNone();
}

/// Runs the pile-up tiers in order and stops at the first tier with hits.
PileupMatchResult _matchTiers(List<_Caller> candidates, String normalized) {
  final exact = _exactMatch(candidates, normalized);
  if (exact != null) {
    return exact;
  }
  if (normalized.length == 1) {
    return _resolveTier(_singleCharacterHits(candidates, normalized));
  }

  // Tier 2: prefix or suffix match on full or slash-stripped base callsign
  // (e.g. "ZB" -> "2M0NZB", "KDT"/"DT" -> "2E0KDT/P", "2M0" -> "2M0NZB").
  final edgeHits = _edgeHits(candidates, normalized);
  if (edgeHits.isNotEmpty) {
    return _resolveTier(edgeHits);
  }

  // Tier 3: contiguous substring match (e.g. "0NZ" -> "2M0NZB").
  final substringHits = _substringHits(candidates, normalized);
  if (substringHits.isNotEmpty) {
    return _resolveTier(substringHits);
  }

  // Tier 4: bounded typo tolerance (length >= 3) on both near-full copies
  // (full/base callsign) and 3+ letter suffixes (at most 1 mismatch).
  return _resolveTier(_typoHits(candidates, normalized));
}

/// Tier 1: the submitted callsign is one of the callers verbatim.
PileupMatchResult? _exactMatch(List<_Caller> candidates, String normalized) {
  for (final item in candidates) {
    if (item.parts.full == normalized) {
      return PileupMatchExact(item.callsign);
    }
  }
  return null;
}

/// Tier 1: single-character disambiguation with the shared rule set. The
/// narrowed flag deliberately does not alter eligibility.
Map<String, String> _singleCharacterHits(
  List<_Caller> candidates,
  String normalized,
) {
  final hits = <String, String>{};
  for (final item in candidates) {
    final basis = _singleCharacterBasis(item.parts, normalized);
    if (basis != null) {
      hits[item.callsign] = basis;
    }
  }
  return hits;
}

Map<String, String> _edgeHits(List<_Caller> candidates, String normalized) {
  final hits = <String, String>{};
  for (final item in candidates) {
    final basis = _edgeBasis(item.parts, normalized);
    if (basis != null) {
      hits[item.callsign] = basis;
    }
  }
  return hits;
}

Map<String, String> _substringHits(
  List<_Caller> candidates,
  String normalized,
) {
  final hits = <String, String>{};
  for (final item in candidates) {
    if (item.parts.full.contains(normalized)) {
      hits[item.callsign] = 'substring';
    }
  }
  return hits;
}

/// Tier 4: keeps only the callers whose best typo distance is the smallest.
Map<String, String> _typoHits(List<_Caller> candidates, String normalized) {
  if (normalized.length < 3) {
    return const {};
  }
  int? bestMismatch;
  final bestCallers = <String, String>{};
  for (final item in candidates) {
    final mismatch = _boundedTypoMismatch(item.parts, normalized);
    if (mismatch == null) {
      continue;
    }
    if (bestMismatch == null || mismatch < bestMismatch) {
      bestMismatch = mismatch;
      bestCallers
        ..clear()
        ..addAll({item.callsign: 'typo'});
    } else if (mismatch == bestMismatch) {
      bestCallers[item.callsign] = 'typo';
    }
  }
  return bestCallers;
}

class _Caller {
  const new(this.callsign, this.parts);

  /// Original key from the round, preserved so accent and exchange lookups
  /// keep working exactly as before normalization.
  final String callsign;
  final CallsignParts parts;
}

void _addCaller(List<_Caller> candidates, Set<String> seen, String call) {
  final parts = parseCallsignParts(call);
  if (parts.full.isEmpty || !seen.add(parts.full)) {
    return;
  }
  candidates.add(_Caller(call, parts));
}

/// Rule that makes a single character match [item], or null when it does not.
///
/// Only the first character of the full and core callsigns and the last letter
/// of the core callsign count. The portable modifier of `2E0KDT/P` is not part
/// of the core callsign, so `P` does not match it.
String? _singleCharacterBasis(CallsignParts item, String normalized) {
  if (item.full.startsWith(normalized)) {
    return 'fullFirstLetter';
  }
  if (item.base.startsWith(normalized)) {
    return 'baseFirstLetter';
  }
  if (item.base.isNotEmpty) {
    final last = item.base.codeUnitAt(item.base.length - 1);
    if (last >= 65 && last <= 90 && item.base.endsWith(normalized)) {
      return 'baseLastLetter';
    }
  }
  return null;
}

/// First edge rule that makes [item] match [normalized], or null.
String? _edgeBasis(CallsignParts item, String normalized) {
  final rules = <(String, bool)>[
    ('fullPrefix', item.full.startsWith(normalized)),
    ('fullSuffix', item.full.endsWith(normalized)),
    ('basePrefix', item.base.startsWith(normalized)),
    ('baseSuffix', item.base.endsWith(normalized)),
    ('suffix', item.suffix.isNotEmpty && item.suffix == normalized),
  ];
  for (final (basis, matched) in rules) {
    if (matched) {
      return basis;
    }
  }
  return null;
}

int? _boundedTypoMismatch(CallsignParts item, String normalized) {
  int? best;

  void consider(String target, int maxMismatch) {
    final lcs = calculateLcsLength(answer: target, submit: normalized);
    if (lcs < 2) {
      return;
    }
    final mismatch = max(target.length - lcs, normalized.length - lcs);
    if (mismatch > maxMismatch) {
      return;
    }
    if (best == null || mismatch < best!) {
      best = mismatch;
    }
  }

  consider(item.full, callsignMismatchThreadshold);
  if (item.base != item.full) {
    consider(item.base, callsignMismatchThreadshold);
  }
  if (item.suffix.length >= 3) {
    consider(item.suffix, 1);
  }

  return best;
}

PileupMatchResult _resolveTier(Map<String, String> hits) {
  if (hits.length == 1) {
    final entry = hits.entries.single;
    return PileupMatchPartial(entry.key, basis: entry.value);
  }
  if (hits.length > 1) {
    return PileupMatchAmbiguous(hits.keys.toList(), bases: hits);
  }
  return const PileupMatchNone();
}
