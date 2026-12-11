import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/time_format.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/ui/share/share_session_dialog.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

class TrainingReviewOverlay extends StatefulWidget {
  const new({super.key});
  @override
  State<TrainingReviewOverlay> createState() => _TrainingReviewOverlayState();
}

class _TrainingReviewOverlayState extends State<TrainingReviewOverlay> {
  StreamSubscription<TrainingRunReview>? _subscription;
  TrainingRunReview? _review;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _subscription ??= context.read<ContestManager>().reviewStream.listen(
      (review) => mounted ? setState(() => _review = review) : null,
    );
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final review = _review;
    if (review == null) return const SizedBox.shrink();
    final color = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    return Semantics(
      label: l10n.trainingReviewSemantics,
      liveRegion: true,
      child: ColoredBox(
        color: color.scrim.withAlpha(150),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 510),
            child: Material(
              color: color.surfaceContainerHigh,
              elevation: 0,
              borderRadius: BorderRadius.circular(28),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.sessionReviewTitle,
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    if (review.endReason == 'replay_completed')
                      const Text(
                        'Replay completed. All recorded answers have been replayed.',
                      ),
                    if (review.endReason == 'callsign_pool_exhausted')
                      const Text(
                        'Training completed. All available stations have been used.',
                      ),
                    const SizedBox(height: 8),
                    Text(
                      '${review.metadata.contestName} · '
                      '${l10n.trainingModeLabelById(review.metadata.modeId)} · '
                      '${l10n.trainingDifficultyLabelById(review.metadata.difficultyId)}',
                    ),
                    if (review.metadata.challengeTarget != null) ...[
                      const SizedBox(height: 12),
                      _VsCard(review: review, target: review.metadata.challengeTarget!),
                    ],
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 24,
                      runSpacing: 12,
                      children: [
                        _stat(l10n.statQsos, '${review.qsoCount}'),
                        if (review.duplicateCount > 0)
                          _stat(
                            l10n.statDuplicates,
                            '${review.duplicateCount}',
                          ),
                        _stat(
                          l10n.statAccuracy,
                          '${(review.accuracy * 100).toStringAsFixed(1)}%',
                        ),
                        _stat(
                          l10n.statRate,
                          '${review.qsosPerHour.toStringAsFixed(1)}/h',
                        ),
                        // Rate already uses the effective duration, so show
                        // both numbers: paused time never counts as practice.
                        _stat(
                          l10n.statDuration,
                          formatDuration(review.duration),
                        ),
                        if (review.pausedDuration > Duration.zero)
                          _stat(
                            l10n.statPaused,
                            formatDuration(review.pausedDuration),
                            subValue: l10n.pausedCount(review.pauseCount),
                          ),
                        _stat(l10n.scoreScore, '${review.score}'),
                        _stat(l10n.statCallErrors, '${review.callsignErrors}'),
                        _stat(
                          l10n.statExchangeErrors,
                          '${review.exchangeErrors}',
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      l10n.practiceSeedLine(review.metadata.questionSeed),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Tooltip(
                            message: review.qsoCount == 0
                                ? l10n.shareQsoRequired
                                : '',
                            child: TextButton.icon(
                              key: const Key('reviewShareButton'),
                              onPressed: review.qsoCount == 0
                                  ? null
                                  : () => showShareSessionDialog(
                                      context,
                                      review: review,
                                    ),
                              icon: const Icon(Icons.share_outlined),
                              label: Text(l10n.shareScore),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => _replay(review),
                            icon: const Icon(Icons.replay),
                            label: Text(l10n.replayThisSession),
                          ),
                          FilledButton(
                            onPressed: () => setState(() => _review = null),
                            child: Text(l10n.close),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _replay(TrainingRunReview review) {
    final l10n = AppLocalizations.of(context);
    // Arming keeps the ordinary settings; only a verified start commits them.
    context.read<AppSettings>().armReplay(PendingReplay.fromReview(review));
    setState(() => _review = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.replaySeedSnack(review.metadata.questionSeed)),
      ),
    );
  }

  Widget _stat(String label, String value, {String? subValue}) => SizedBox(
    width: 125,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        Text(
          value,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        if (subValue != null)
          Text(
            subValue,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 18 / 12,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    ),
  );
}

/// Compact VS settlement card shown after a same-seed challenge (design §6.4).
class _VsCard extends StatelessWidget {
  const _VsCard({required this.review, required this.target});

  final TrainingRunReview review;
  final ChallengeTarget target;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final success = context.semanticColors.onSuccess;

    final scoreDelta = review.score - target.score;
    final qsoDelta = review.qsoCount - target.qsoCount;
    final accuracyDelta = (review.accuracy - target.accuracy) * 100;
    final rateDelta = review.qsosPerHour - target.qsosPerHour;
    final badge = scoreDelta > 0
        ? l10n.challengeVsWin(scoreDelta)
        : scoreDelta < 0
        ? l10n.challengeVsBehind(-scoreDelta)
        : l10n.challengeVsTie;
    final badgeColor = scoreDelta > 0
        ? success
        : scoreDelta < 0
        ? scheme.onSurfaceVariant
        : scheme.primary;

    String signed(double value, {int digits = 1}) =>
        '${value > 0 ? '+' : ''}${value.toStringAsFixed(digits)}';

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
          Row(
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
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: badgeColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            l10n.challengeVsTarget(
              target.challengerCallsign ?? l10n.challengeAnonymous,
              target.score,
            ),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              _delta(
                context,
                l10n.scoreScore,
                signed(scoreDelta.toDouble(), digits: 0),
              ),
              _delta(
                context,
                l10n.statQsos,
                signed(qsoDelta.toDouble(), digits: 0),
              ),
              _delta(context, l10n.statAccuracy, '${signed(accuracyDelta)}%'),
              _delta(context, l10n.statRate, '${signed(rateDelta)}/h'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _delta(BuildContext context, String label, String value) => SizedBox(
    width: 96,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}
