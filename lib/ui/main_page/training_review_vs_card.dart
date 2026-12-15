import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// Compact VS settlement card shown after a same-seed challenge (design §6.4).
class TrainingReviewVsCard extends StatelessWidget {
  const new({super.key, required this.review, required this.target});

  final TrainingRunReview review;
  final ChallengeTarget target;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final scoreDelta = review.score - target.score;
    final badge = scoreDelta > 0
        ? l10n.challengeVsWin(scoreDelta)
        : scoreDelta < 0
        ? l10n.challengeVsBehind(-scoreDelta)
        : l10n.challengeVsTie;
    final badgeColor = scoreDelta > 0
        ? context.semanticColors.onSuccess
        : scoreDelta < 0
        ? scheme.onSurfaceVariant
        : scheme.primary;

    return Container(
      key: const Key('reviewVsCard'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(context, l10n, badge, badgeColor),
          const SizedBox(height: 4),
          Text(
            l10n.challengeVsTarget(
              target.challengerCallsign ?? l10n.challengeAnonymous,
              target.score,
            ),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          _buildDeltaWrap(context, l10n, scoreDelta),
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    AppLocalizations l10n,
    String badge,
    Color badgeColor,
  ) => Row(
    children: [
      Icon(Icons.emoji_events_outlined, size: 16, color: badgeColor),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          l10n.challengeVsTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: badgeColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          badge,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: badgeColor, fontWeight: FontWeight.w600),
        ),
      ),
    ],
  );

  Widget _buildDeltaWrap(
    BuildContext context,
    AppLocalizations l10n,
    int scoreDelta,
  ) {
    final qsoDelta = review.qsoCount - target.qsoCount;
    final accuracyDelta = (review.accuracy - target.accuracy) * 100;
    final rateDelta = review.qsosPerHour - target.qsosPerHour;

    return Wrap(
      spacing: 16,
      runSpacing: 6,
      children: [
        _delta(
          context,
          l10n.scoreScore,
          _signed(scoreDelta.toDouble(), digits: 0),
        ),
        _delta(context, l10n.statQsos, _signed(qsoDelta.toDouble(), digits: 0)),
        _delta(context, l10n.statAccuracy, '${_signed(accuracyDelta)}%'),
        _delta(context, l10n.statRate, '${_signed(rateDelta)}/h'),
      ],
    );
  }

  String _signed(double value, {int digits = 1}) =>
      '${value > 0 ? '+' : ''}${value.toStringAsFixed(digits)}';

  Widget _delta(BuildContext context, String label, String value) => SizedBox(
    width: 96,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}
