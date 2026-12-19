import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/listening_review/listening_review_migration_providers.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_routes.dart';

class ListeningReviewTopbarEntry extends ConsumerWidget {
  const new({super.key, required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final enabled =
        !ref.watch(isContestRunningProvider) &&
        ref.watch(sessionPhaseProvider) == ContestSessionPhase.idle;
    final migrationRunning = ref
        .watch(listeningReviewMigrationProvider)
        .isRunning;
    final icon = migrationRunning
        ? SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: scheme.onPrimaryContainer,
            ),
          )
        : const Icon(Icons.headphones_outlined, size: 17);
    if (compact) {
      return Padding(
        padding: const EdgeInsets.only(right: 2),
        child: IconButton.filledTonal(
          key: const Key('listeningReviewTopbarButton'),
          tooltip: enabled
              ? l10n.listeningReviewTitle
              : l10n.listeningReviewUnavailable,
          onPressed: enabled ? () => openListeningReviewHistory(context) : null,
          style: IconButton.styleFrom(
            backgroundColor: scheme.primaryContainer.withValues(alpha: 0.62),
            foregroundColor: scheme.onPrimaryContainer,
            minimumSize: const Size(36, 36),
            fixedSize: const Size(36, 36),
          ),
          icon: icon,
        ),
      );
    }
    return Tooltip(
      message: enabled
          ? l10n.listeningReviewTitle
          : l10n.listeningReviewUnavailable,
      child: Padding(
        padding: const EdgeInsets.only(right: 4),
        child: FilledButton.tonalIcon(
          key: const Key('listeningReviewTopbarButton'),
          onPressed: enabled ? () => openListeningReviewHistory(context) : null,
          style: FilledButton.styleFrom(
            backgroundColor: scheme.primaryContainer.withValues(alpha: 0.62),
            foregroundColor: scheme.onPrimaryContainer,
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            textStyle: Theme.of(context).textTheme.labelMedium,
          ),
          icon: icon,
          label: Text(l10n.listeningReviewTitle, maxLines: 1),
        ),
      ),
    );
  }
}
