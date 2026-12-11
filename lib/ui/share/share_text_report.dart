import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/ui/share/share_poster_painter.dart';

/// Plain-text battle report plus the challenge link (design §9.3).
///
/// Every negative metric is included on purpose: the report is meant to be as
/// transparent as the poster.
String buildShareTextReport(
  SharePayload payload,
  AppLocalizations l10n, {
  String? baseUrl,
}) {
  final definition = ContestRegistry.byIdOrNull(payload.contestId);
  final contest = definition?.name ?? payload.contestId;
  final callsign = payload.callsign ?? l10n.challengeAnonymous;
  final duration = formatShareDuration(payload.effectiveDurationSeconds);
  final paused = formatShareDuration(payload.pausedSeconds);
  final rate = payload.qsosPerHour.toStringAsFixed(1);
  final accuracy = (payload.accuracy * 100).toStringAsFixed(1);

  final lines = <String>[
    l10n.shareTextHeader(
      callsign,
      contest,
      l10n.trainingModeLabelById(payload.modeId),
      l10n.trainingDifficultyLabelById(payload.difficultyId),
      l10n.incomingAccentLabel(IncomingAccent.fromId(payload.accentId)),
    ),
  ];

  // The PK line sits right below the header so a group chat reads the duel
  // before the raw metrics.
  final target = payload.challengeTarget;
  if (target != null) {
    final delta = payload.score - target.score;
    final result = delta > 0
        ? l10n.challengeVsWin(delta)
        : delta < 0
        ? l10n.challengeVsBehind(-delta)
        : l10n.challengeVsTie;
    lines.add(
      l10n.shareTextVs(
        target.challengerCallsign ?? l10n.challengeAnonymous,
        result,
        formatShareNumber(target.score),
      ),
    );
  }

  lines
    ..add(
      l10n.shareTextMetrics(
        formatShareNumber(payload.score),
        payload.qsoCount,
        rate,
        accuracy,
        duration,
      ),
    )
    ..add(
      l10n.shareTextDetails(
        payload.callsignErrors,
        payload.exchangeErrors,
        payload.duplicateCount,
        payload.pauseCount,
        paused,
        payload.questionSeed,
      ),
    )
    ..add(l10n.shareTextChallenge(payload.shareUrl(baseUrl: baseUrl)));

  return lines.join('\n');
}

/// The same comparison string used by the review card, text report and dialog.
String challengeResultLabel(
  AppLocalizations l10n,
  int playerScore,
  ChallengeTarget target,
) {
  final delta = playerScore - target.score;
  if (delta > 0) return l10n.challengeVsWin(delta);
  if (delta < 0) return l10n.challengeVsBehind(-delta);
  return l10n.challengeVsTie;
}
