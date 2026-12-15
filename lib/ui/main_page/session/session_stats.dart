import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/ui/main_page/session/session_stats_rows.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// Score summary plus the QSO, multiplier and rate metrics.
class SessionStatsBlock extends ConsumerWidget {
  const new({super.key, required this.activeTarget});

  /// Opponent target of a live challenge; null for idle, ordinary and replay
  /// sessions so those layouts stay byte-for-byte unchanged.
  final ChallengeTarget? activeTarget;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final corrections = ref
        .watch(qsoRecordListProvider)
        .where((qso) => qso.corrections.isNotEmpty)
        .length;
    final data = ref.watch(sessionScoreProvider);

    return _SessionStatsContent(
      activeTarget: activeTarget,
      corrections: corrections,
      score: data.verifiedScore,
      raw: data.rawScore,
    );
  }
}

class _SessionStatsContent extends StatelessWidget {
  const new({
    required this.activeTarget,
    required this.corrections,
    required this.score,
    required this.raw,
  });

  final ChallengeTarget? activeTarget;
  final int corrections;
  final ScoreData score;
  final ScoreData raw;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SessionScoreSummaryRow(
          activeTarget: activeTarget,
          corrections: corrections,
          score: score,
          raw: raw,
        ),
        if (activeTarget != null)
          SessionChallengeTargetRow(target: activeTarget!, score: score.score),
        SessionMetricsRow(activeTarget: activeTarget, score: score),
      ],
    );
  }
}

/// Verified score and raw score with the corrections count, kept as one row
/// so the stats block stays one visual unit above the metrics area.
class _SessionScoreSummaryRow extends StatelessWidget {
  const new({
    required this.activeTarget,
    required this.corrections,
    required this.score,
    required this.raw,
  });

  final ChallengeTarget? activeTarget;
  final int corrections;
  final ScoreData score;
  final ScoreData raw;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final metaStyle = AppDataText.style(
      context,
      fontSize: 11,
      color: scheme.onSurfaceVariant,
      metrics: const AppDataTextMetrics(letterSpacing: 0.4),
    );
    final scoreNumberStyle = AppDataText.style(context, fontSize: 12.5);

    return Padding(
      padding: EdgeInsets.only(bottom: activeTarget != null ? 6 : 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(
                      Icons.emoji_events_outlined,
                      size: 12,
                      color: scheme.tertiary,
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(l10n.verifiedScoreLabel, style: metaStyle),
                      const SizedBox(width: 4),
                      Text(
                        formatSessionScore(score.score),
                        style: scoreNumberStyle,
                      ),
                      const SizedBox(width: 3),
                      Text(l10n.scoreUnit, style: metaStyle),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(l10n.rawScoreLabel, style: metaStyle),
                  const SizedBox(width: 4),
                  Text(formatSessionScore(raw.score), style: scoreNumberStyle),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text('·', style: metaStyle),
                  ),
                  Text('$corrections', style: scoreNumberStyle),
                  const SizedBox(width: 3),
                  Text(l10n.correctionsLabel, style: metaStyle),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
