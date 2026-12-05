import 'dart:math';

import 'package:ssb_runner/common/calculate_list_diff.dart';
import 'package:ssb_runner/common/callsign_parts.dart';
import 'package:ssb_runner/common/constants.dart';

/// Outcome of matching an operator's (possibly partial) callsign against the
/// callers currently audible in a round.
sealed class PileupMatchResult {
  const PileupMatchResult();
}

/// The submitted callsign exactly matches one caller.
class PileupMatchExact extends PileupMatchResult {
  const PileupMatchExact(this.callsign);

  final String callsign;
}

/// The submitted partial callsign uniquely identifies one caller.
class PileupMatchPartial extends PileupMatchResult {
  const PileupMatchPartial(this.callsign);

  final String callsign;
}

/// Multiple callers match at the highest matching tier, so the operator must
/// disambiguate instead of locking onto a guess.
class PileupMatchAmbiguous extends PileupMatchResult {
  const PileupMatchAmbiguous(this.candidates);

  final List<String> candidates;
}

/// No caller matches the submitted text.
class PileupMatchNone extends PileupMatchResult {
  const PileupMatchNone();
}

/// Resolves which caller (if any) [submit] targets among [pileupCallsigns].
///
/// For a single-station round this delegates to [shouldRepeatCallsign], which
/// recognizes prefixes, suffixes, and bounded mismatches.
///
/// In a multi-station pile-up:
/// 1. Exact callsign always wins.
/// 2. Single-character input:
///    - Inside an already-narrowed subset ([isNarrowedSubset] == true), any
///      prefix or trailing character on the full/base callsign can disambiguate.
///    - In a full pile-up, an exact 1-letter callsign suffix (e.g. `P` -> `S50P`)
///      matches directly, while prefix matches follow the conservative rule
///      (primary only, or ambiguous when multiple callers share the prefix).
///      A single trailing letter of a longer suffix never hijacks the round.
/// 3. Two or more characters check prefix/suffix edges (on both full and
///    slash-stripped base callsigns) first, then contiguous substring, then
///    (for length >= 3) bounded typo tolerance on both the full/base callsign
///    and 3+ letter suffixes (max 1 mismatch on the suffix). A unique match at
///    the highest hit tier selects that caller; ties report
///    [PileupMatchAmbiguous].
PileupMatchResult matchPileupCallsign({
  required String submit,
  required List<String> pileupCallsigns,
  required String primaryCallsign,
  bool isNarrowedSubset = false,
}) {
  final normalized = submit.trim().toUpperCase();
  if (normalized.isEmpty) {
    return const PileupMatchNone();
  }

  final candidates = <String>[];
  for (final call in pileupCallsigns) {
    if (call.isNotEmpty && !candidates.contains(call)) {
      candidates.add(call);
    }
  }
  if (primaryCallsign.isNotEmpty && !candidates.contains(primaryCallsign)) {
    candidates.insert(0, primaryCallsign);
  }
  if (candidates.isEmpty) {
    return const PileupMatchNone();
  }

  // Single-station rounds preserve the single-caller matching rule.
  if (candidates.length == 1) {
    final target = candidates.single;
    if (normalized == target) {
      return PileupMatchExact(target);
    }
    if (shouldRepeatCallsign(answer: target, submit: normalized) ||
        (normalized.length >= 2 && target.contains(normalized))) {
      return PileupMatchPartial(target);
    }
    return const PileupMatchNone();
  }

  final parsed = [for (final caller in candidates) parseCallsignParts(caller)];

  // Tier 0: exact callsign match.
  for (final item in parsed) {
    if (item.full == normalized) {
      return PileupMatchExact(item.full);
    }
  }

  // Single-character input: disambiguate freely inside an already-narrowed
  // subset; in a full pile-up, match exact 1-letter suffixes (e.g. "P" ->
  // "S50P") and keep prefix matching conservative so one letter never hijacks
  // the round onto an unrelated caller.
  if (normalized.length == 1) {
    if (isNarrowedSubset) {
      final subsetMatches = [
        for (final item in parsed)
          if (_matchesEdge(item, normalized)) item.full,
      ];
      return _resolveTier(subsetMatches);
    }

    final exactSuffixSet = <String>{
      for (final item in parsed)
        if (item.suffix == normalized) item.full,
    };
    final prefixMatches = [
      for (final item in parsed)
        if (item.full.startsWith(normalized) ||
            item.base.startsWith(normalized))
          item.full,
    ];
    final prefixSet =
        (prefixMatches.length > 1 ||
            (prefixMatches.length == 1 &&
                prefixMatches.single == primaryCallsign))
        ? prefixMatches.toSet()
        : const <String>{};

    final eligible = [
      for (final item in parsed)
        if (exactSuffixSet.contains(item.full) || prefixSet.contains(item.full))
          item.full,
    ];
    return _resolveTier(eligible);
  }

  // Tier 1: prefix or suffix match on full or slash-stripped base callsign
  // (e.g. "ZB" -> "2M0NZB", "KDT"/"DT" -> "2E0KDT/P", "2M0" -> "2M0NZB").
  final edgeMatches = [
    for (final item in parsed)
      if (_matchesEdge(item, normalized)) item.full,
  ];
  if (edgeMatches.isNotEmpty) {
    return _resolveTier(edgeMatches);
  }

  // Tier 2: contiguous substring match (e.g. "0NZ" -> "2M0NZB").
  final substringMatches = [
    for (final item in parsed)
      if (item.full.contains(normalized)) item.full,
  ];
  if (substringMatches.isNotEmpty) {
    return _resolveTier(substringMatches);
  }

  // Tier 3: bounded typo tolerance (length >= 3) on both near-full copies
  // (full/base callsign) and 3+ letter suffixes (at most 1 mismatch).
  if (normalized.length >= 3) {
    int? bestMismatch;
    final bestCallers = <String>[];
    for (final item in parsed) {
      final mismatch = _boundedTypoMismatch(item, normalized);
      if (mismatch == null) {
        continue;
      }
      if (bestMismatch == null || mismatch < bestMismatch) {
        bestMismatch = mismatch;
        bestCallers
          ..clear()
          ..add(item.full);
      } else if (mismatch == bestMismatch) {
        bestCallers.add(item.full);
      }
    }
    if (bestCallers.isNotEmpty) {
      return _resolveTier(bestCallers);
    }
  }

  return const PileupMatchNone();
}

bool _matchesEdge(CallsignParts item, String normalized) {
  return item.full.startsWith(normalized) ||
      item.full.endsWith(normalized) ||
      item.base.startsWith(normalized) ||
      item.base.endsWith(normalized) ||
      (item.suffix.isNotEmpty && item.suffix == normalized);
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

PileupMatchResult _resolveTier(List<String> matches) {
  if (matches.length == 1) {
    return PileupMatchPartial(matches.single);
  }
  if (matches.length > 1) {
    return PileupMatchAmbiguous(matches);
  }
  return const PileupMatchNone();
}
