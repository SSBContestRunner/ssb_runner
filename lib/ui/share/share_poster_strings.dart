import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/theme/app_fonts.dart';

/// Localized labels used by the poster. Kept as plain values so the painter can
/// run off-screen without a `BuildContext`.
///
/// The bundled CJK family is resolved here as well, so the painter only needs
/// this bundle instead of the locale.
class SharePosterStrings {
  new({required AppLocalizations l10n, required this.fontScript})
    : operator = l10n.sharePosterOperator,
      anonymousOperator = l10n.sharePosterAnonymousOperator,
      score = l10n.sharePosterScore,
      rate = l10n.sharePosterRate,
      accuracy = l10n.sharePosterAccuracy,
      duration = l10n.sharePosterDuration,
      qsos = l10n.sharePosterQsos,
      details = l10n.sharePosterDetails,
      callsignErrors = l10n.sharePosterCallsignErrors,
      exchangeErrors = l10n.sharePosterExchangeErrors,
      duplicates = l10n.sharePosterDuplicates,
      paused = l10n.sharePosterPaused,
      seed = l10n.sharePosterSeed,
      endedEarly = l10n.sharePosterEndedEarly,
      endedCompleted = l10n.sharePosterEndedCompleted,
      endedPool = l10n.sharePosterEndedPool,
      endedReplay = l10n.sharePosterEndedReplay,
      scanPrompt = l10n.sharePosterScanPrompt,
      scanBody = l10n.sharePosterScanBody,
      anonymous = l10n.challengeAnonymous,
      wonBy = l10n.challengeVsWin,
      tie = l10n.challengeVsTie,
      behindBy = l10n.challengeVsBehind,
      modeLabels = {
        for (final mode in TrainingMode.values)
          mode.id: l10n.trainingModeLabelById(mode.id),
      },
      difficultyLabels = {
        for (final difficulty in TrainingDifficulty.values)
          difficulty.id: l10n.trainingDifficultyLabelById(difficulty.id),
        'custom': l10n.difficultyCustom,
      },
      customFrom = l10n.difficultyCustomFrom,
      accentLabels = {
        for (final accent in IncomingAccent.values)
          accent.id: l10n.incomingAccentLabel(accent),
      };

  final String operator;
  final String anonymousOperator;
  final String score;
  final String rate;
  final String accuracy;
  final String duration;
  final String qsos;
  final String details;
  final String callsignErrors;
  final String exchangeErrors;
  final String duplicates;
  final String paused;
  final String seed;
  final String endedEarly;
  final String endedCompleted;
  final String endedPool;
  final String endedReplay;
  final String scanPrompt;
  final String scanBody;
  final String anonymous;
  final String Function(int points) wonBy;
  final String tie;
  final String Function(int points) behindBy;

  /// Localized labels for the payload ids.
  final Map<String, String> modeLabels;
  final Map<String, String> difficultyLabels;
  final String Function(String source) customFrom;
  final Map<String, String> accentLabels;

  /// Which bundled CJK family the poster text should use.
  final AppFontScript fontScript;

  /// True when the poster text needs a CJK fallback family.
  bool get needsCjk => fontScript != AppFontScript.latin;

  /// Fallback family for CJK glyphs.
  String get cjkFamily => switch (fontScript) {
    AppFontScript.japanese => japaneseCjkFontFamily,
    AppFontScript.simplifiedChinese => cjkFontFamily,
    AppFontScript.traditionalChinese => traditionalCjkFontFamily,
    AppFontScript.latin => qsoFontFamily,
  };
}
