import 'dart:math' as math;

import 'package:ssb_runner/common/callsign_parts.dart';
import 'package:ssb_runner/common/constants.dart';

/// Computes the longest common subsequence (LCS) length of two strings.
int calculateLcsLength({required String answer, required String submit}) {
  final m = answer.length;
  final n = submit.length;
  if (m == 0 || n == 0) {
    return 0;
  }

  final dp = List.generate(m + 1, (_) => List.filled(n + 1, 0));
  for (var i = 1; i <= m; i++) {
    for (var j = 1; j <= n; j++) {
      dp[i][j] = _lcsCell(dp, answer, submit, (i, j));
    }
  }
  return dp[m][n];
}

int _lcsCell(List<List<int>> dp, String answer, String submit, (int, int) at) {
  final (i, j) = at;
  if (answer[i - 1] == submit[j - 1]) {
    return dp[i - 1][j - 1] + 1;
  }
  final above = dp[i - 1][j];
  final left = dp[i][j - 1];
  return above > left ? above : left;
}

/// Largest difference left after removing the LCS, i.e. the number of
/// characters that do not match.
///
/// LCS is the longest common subsequence: the longest run of characters that
/// keeps its order without needing to be contiguous. For
/// `answer="ABCDEFGHIJ"` and `submit="CDXEFGHYW"` the LCS is `CDEFGH`.
int calculateMismatch({required String answer, required String submit}) {
  final m = answer.length;
  final n = submit.length;

  // Without characters on one side nothing can match.
  if (m == 0 || n == 0) {
    return math.max(m, n);
  }

  final lcsLength = calculateLcsLength(answer: answer, submit: submit);

  // Whichever side has more characters left over after the LCS.
  return math.max(m - lcsLength, n - lcsLength);
}

/// Whether the other station should repeat (re-transmit) its callsign:
/// - what we copied is only the beginning of the callsign (a prefix, not all)
/// - or it is the complete suffix / last two or more characters of the
///   callsign (so `/P`, `/1` and other modifiers still match)
/// - or the difference to the correct callsign is within the threshold.
///
/// A perfect copy (equal strings) is not repeated; the run moves on instead.
bool shouldRepeatCallsign({required String answer, required String submit}) {
  if (submit.isEmpty || submit == answer) {
    return false;
  }

  if (answer.startsWith(submit)) {
    return true;
  }

  final normalizedSubmit = submit.trim().toUpperCase();
  final parts = parseCallsignParts(answer);
  if (parts.suffix.isNotEmpty && parts.suffix == normalizedSubmit) {
    return true;
  }

  if (normalizedSubmit.length >= 2 &&
      (parts.full.endsWith(normalizedSubmit) ||
          parts.base.startsWith(normalizedSubmit) ||
          parts.base.endsWith(normalizedSubmit))) {
    return true;
  }

  return calculateMismatch(answer: answer, submit: submit) <=
      callsignMismatchThreadshold;
}
