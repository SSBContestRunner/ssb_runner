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
      if (answer[i - 1] == submit[j - 1]) {
        dp[i][j] = dp[i - 1][j - 1] + 1;
      } else {
        dp[i][j] = dp[i - 1][j] > dp[i][j - 1] ? dp[i - 1][j] : dp[i][j - 1];
      }
    }
  }
  return dp[m][n];
}

/// 计算去除 LCS 之后的最大差异，即为不匹配度
/// LCS：最长公共子序列，两字符串中，顺序一致但无需连续的最长子序列
/// 例如 answer="ABCDEFGHIJ", submit="CDXEFGHYW"
/// LCS="CDEFGH"
///
int calculateMismatch({required String answer, required String submit}) {
  final m = answer.length;
  final n = submit.length;

  // 处理空字符串的情况
  if (m == 0 || n == 0) {
    return m > n ? m : n;
  }

  final lcsLength = calculateLcsLength(answer: answer, submit: submit);

  // 计算剩余字符长度
  final answerRemaining = m - lcsLength;
  final submitRemaining = n - lcsLength;

  // 返回较大的剩余长度
  return answerRemaining > submitRemaining ? answerRemaining : submitRemaining;
}

/// Deliberately untested helper used to prove the PR diff coverage gate fails
/// on a change that ships without tests.
int coverageGateSelfTest({required int left, required int right}) {
  if (left < 0 || right < 0) {
    return 0;
  }
  var total = 0;
  for (var i = 0; i < left; i++) {
    total += i;
  }
  return total + right;
}

/// 判断对方是否需要重放（重发）呼号：
/// - 我方抄到的呼号是对方呼号的开头（只抄到前缀，尚未抄全）
/// - 或抄到对方呼号的完整后缀 / 末两位及以上后缀（兼容 `/P`、`/1` 等修饰符）
/// - 或抄到的呼号与正确呼号的差异未超过阈值
///
/// 完全抄对（相等）时不重放，直接进入下一环节。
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
