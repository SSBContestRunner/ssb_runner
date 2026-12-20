import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/ui/share/share_poster_formatters.dart';

/// Plain-text battle report plus the challenge link (design §9.3).
///
/// Every negative metric is included on purpose: the report is meant to be as
/// transparent as the poster.
String buildShareTextReport(
  SharePayload payload,
  AppLocalizations l10n, {
  String? baseUrl,
}) {
  final contest =
      ContestRegistry.byIdOrNull(payload.contestId)?.name ?? payload.contestId;
  final target = payload.challengeTarget;

  final lines = <String>[
    l10n.shareTextHeader(
      payload.callsign ?? l10n.challengeAnonymous,
      contest,
      l10n.trainingModeLabelById(payload.modeId),
      l10n.difficultyNameById(
        payload.difficultyId,
        snapshot: payload.difficultySnapshot,
      ),
      l10n.incomingAccentLabel(IncomingAccent.fromId(payload.accentId)),
    ),
    // The PK line sits right below the header so a group chat reads the duel
    // before the raw metrics.
    if (target != null) _vsLine(payload, l10n, target),
    _metricsLine(payload, l10n),
    _detailsLine(payload, l10n),
    l10n.shareTextChallenge(payload.shareUrl(baseUrl: baseUrl)),
  ];

  return lines.join('\n');
}

String _vsLine(
  SharePayload payload,
  AppLocalizations l10n,
  ChallengeTarget target,
) {
  final delta = payload.score - target.score;
  final result = delta > 0
      ? l10n.challengeVsWin(delta)
      : delta < 0
      ? l10n.challengeVsBehind(-delta)
      : l10n.challengeVsTie;
  return l10n.shareTextVs(
    target.challengerCallsign ?? l10n.challengeAnonymous,
    result,
    formatShareNumber(target.score),
  );
}

String _metricsLine(SharePayload payload, AppLocalizations l10n) =>
    l10n.shareTextMetrics(
      formatShareNumber(payload.score),
      payload.qsoCount,
      payload.qsosPerHour.toStringAsFixed(1),
      (payload.accuracy * 100).toStringAsFixed(1),
      formatShareDuration(payload.effectiveDurationSeconds),
    );

String _detailsLine(SharePayload payload, AppLocalizations l10n) =>
    l10n.shareTextDetails(
      payload.callsignErrors,
      payload.exchangeErrors,
      payload.duplicateCount,
      payload.pauseCount,
      formatShareDuration(payload.pausedSeconds),
      payload.questionSeed,
    );
