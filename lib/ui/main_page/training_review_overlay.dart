import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/time_format.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_routes.dart';
import 'package:ssb_runner/ui/main_page/training_review_vs_card.dart';
import 'package:ssb_runner/ui/share/share_session_dialog.dart';

class TrainingReviewOverlay extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final review = ref.watch(sessionReviewProvider);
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
            constraints: BoxConstraints(
              maxWidth: 510,
              maxHeight: MediaQuery.sizeOf(context).height - 32,
            ),
            child: Material(
              color: color.surfaceContainerHigh,
              elevation: 0,
              borderRadius: BorderRadius.circular(28),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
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
                      '${l10n.difficultyNameById(review.metadata.difficultyId, snapshot: review.metadata.difficultySnapshot)}',
                    ),
                    if (review.metadata.challengeTarget != null) ...[
                      const SizedBox(height: 12),
                      TrainingReviewVsCard(
                        review: review,
                        target: review.metadata.challengeTarget!,
                      ),
                    ],
                    const SizedBox(height: 16),
                    _buildStatsWrap(context, l10n, review),
                    const SizedBox(height: 14),
                    Text(
                      l10n.practiceSeedLine(review.metadata.questionSeed),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    _ListeningReviewEntry(review: review),
                    const SizedBox(height: 10),
                    _buildActionsRow(context, ref, l10n, review),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatsWrap(
    BuildContext context,
    AppLocalizations l10n,
    TrainingRunReview review,
  ) => Wrap(
    spacing: 24,
    runSpacing: 12,
    children: [
      _stat(context, l10n.statQsos, '${review.qsoCount}'),
      if (review.duplicateCount > 0)
        _stat(context, l10n.statDuplicates, '${review.duplicateCount}'),
      _stat(
        context,
        l10n.statAccuracy,
        '${(review.accuracy * 100).toStringAsFixed(1)}%',
      ),
      _stat(
        context,
        l10n.statRate,
        '${review.qsosPerHour.toStringAsFixed(1)}/h',
      ),
      // Rate already uses the effective duration, so show both numbers:
      // paused time never counts as practice.
      _stat(context, l10n.statDuration, formatDuration(review.duration)),
      if (review.pausedDuration > Duration.zero)
        _stat(
          context,
          l10n.statPaused,
          formatDuration(review.pausedDuration),
          subValue: l10n.pausedCount(review.pauseCount),
        ),
      _stat(context, l10n.scoreScore, '${review.score}'),
      _stat(context, l10n.statCallErrors, '${review.callsignErrors}'),
      _stat(context, l10n.statExchangeErrors, '${review.exchangeErrors}'),
      _stat(context, l10n.statMarked, '${review.markedCount}'),
    ],
  );

  Widget _buildActionsRow(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    TrainingRunReview review,
  ) => SizedBox(
    width: double.infinity,
    child: Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        Tooltip(
          message: review.qsoCount == 0 ? l10n.shareQsoRequired : '',
          child: TextButton.icon(
            key: const Key('reviewShareButton'),
            onPressed: review.qsoCount == 0
                ? null
                : () => showShareSessionDialog(
                    context,
                    review: review,
                    settings: ref.read(appSettingsProvider),
                  ),
            icon: const Icon(Icons.share_outlined),
            label: Text(l10n.shareScore),
          ),
        ),
        TextButton.icon(
          onPressed: () => _replay(context, ref, review),
          icon: const Icon(Icons.replay),
          label: Text(l10n.replayThisSession),
        ),
        FilledButton(
          onPressed: () => ref.read(sessionReviewProvider.notifier).dismiss(),
          child: Text(l10n.close),
        ),
      ],
    ),
  );

  void _replay(BuildContext context, WidgetRef ref, TrainingRunReview review) {
    final l10n = AppLocalizations.of(context);
    // Arming keeps the ordinary settings; only a verified start commits them.
    ref
        .read(settingsStateProvider.notifier)
        .armReplay(PendingReplay.fromReview(review));
    ref.read(sessionReviewProvider.notifier).dismiss();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.replaySeedSnack(review.metadata.questionSeed)),
      ),
    );
  }

  Widget _stat(
    BuildContext context,
    String label,
    String value, {
    String? subValue,
  }) => SizedBox(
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

class _ListeningReviewEntry extends ConsumerWidget {
  const new({required this.review});

  final TrainingRunReview review;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final enabled = review.qsoCount > 0;
    return Tooltip(
      message: enabled
          ? l10n.trainingReviewListeningCard
          : l10n.trainingReviewListeningNoDetails,
      child: Material(
        color: scheme.primaryContainer.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: const Key('reviewListeningReviewEntry'),
          borderRadius: BorderRadius.circular(14),
          onTap: enabled
              ? () {
                  final navigatorContext = context;
                  ref.read(sessionReviewProvider.notifier).dismiss();
                  openListeningReviewFromSummary(
                    navigatorContext,
                    runId: review.metadata.runId,
                  );
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                _EntryIcon(scheme: scheme),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.trainingReviewListeningCard,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: scheme.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        enabled
                            ? l10n.trainingReviewListeningCardBody(
                                review.qsoCount,
                              )
                            : l10n.trainingReviewListeningNoDetails,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: enabled
                      ? scheme.primary
                      : scheme.onSurfaceVariant.withValues(alpha: 0.4),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EntryIcon extends StatelessWidget {
  const new({required this.scheme});

  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
      child: Icon(Icons.headphones_outlined, color: scheme.onPrimary, size: 20),
    );
  }
}
