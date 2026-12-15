import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/ui/main_page/challenge_display_info.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

/// Cancels an armed challenge and offers an undo in the toast.
///
/// The ordinary settings were never touched, so arming the same snapshot again
/// is the complete undo.
void cancelChallengeWithUndo(BuildContext context, PendingChallenge pending) {
  final l10n = AppLocalizations.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final notifier = container.read(settingsStateProvider.notifier);
  final onSuccess = context.semanticColors.onSuccess;
  notifier.clearPendingChallenge();

  late final ToastificationItem item;
  item = toastification.show(
    title: Row(
      children: [
        Expanded(child: Text(l10n.challengeCancelledToast)),
        const SizedBox(width: 8),
        TextButton(
          key: const Key('challengeUndoAction'),
          onPressed: () {
            toastification.dismiss(item);
            notifier.armChallenge(pending);
          },
          style: TextButton.styleFrom(
            foregroundColor: onSuccess,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(l10n.undoCancelReplay),
        ),
      ],
    ),
    autoCloseDuration: const Duration(seconds: 5),
    type: ToastificationType.success,
    style: ToastificationStyle.fillColored,
    pauseOnHover: true,
  );
}

/// The settings drawer banner for an armed or active challenge.
class ChallengeArmedBanner extends StatelessWidget {
  new({
    super.key,
    ChallengeDisplayInfo? info,
    PendingChallenge? pending,
    this.showLockHint = false,
  }) : assert(
         info != null || pending != null,
         'ChallengeArmedBanner needs either info or pending',
       ),
       info = info ?? ChallengeDisplayInfo.fromPending(pending!);

  final ChallengeDisplayInfo info;
  final bool showLockHint;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Container(
      key: const Key('challengeArmedBanner'),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          scheme.tertiaryContainer.withValues(alpha: 0.38),
          scheme.surface,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Color.alphaBlend(
            scheme.tertiary.withValues(alpha: 0.22),
            scheme.outlineVariant,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(context, l10n, scheme),
          const SizedBox(height: 4),
          ..._buildBody(context, l10n, scheme),
          _buildCancelAction(context, l10n, scheme),
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) => Row(
    children: [
      Icon(Icons.emoji_events_outlined, size: 16, color: scheme.tertiary),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          info.isActive ? l10n.challengeActiveTitle : l10n.challengeArmedTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(color: scheme.tertiary),
        ),
      ),
    ],
  );

  List<Widget> _buildBody(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final mode = challengeModeLabel(l10n, info);
    final difficulty = challengeDifficultyLabel(l10n, info);
    final target = challengeTargetName(l10n, info);
    return [
      Text(
        l10n.challengeArmedDetail(
          challengeContestLabel(info),
          mode,
          difficulty,
          info.durationMinutes,
        ),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      // An active run also shows the locked accent, which has no field on the
      // contest/training panels while the run is frozen.
      if (info.isActive) ...[
        const SizedBox(height: 2),
        Text(
          '${l10n.incomingAccentFieldLabel}: '
          '${l10n.incomingAccentLabel(IncomingAccent.fromId(info.accentId))}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
      const SizedBox(height: 2),
      Text(
        l10n.challengeTargetLine(target, info.target.score),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 2),
      Text(
        info.isActive ? l10n.challengeActiveHint : l10n.challengeArmedHint,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: scheme.onSurfaceVariant),
      ),
      // The active banner already carries the lock/restore semantics, so it
      // must not stack with the generic running lock note in the drawer.
      if (showLockHint && !info.isActive) ...[
        const SizedBox(height: 2),
        Text(
          l10n.challengeLockedHint,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    ];
  }

  Widget _buildCancelAction(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final pending = info.pending;
    if (info.isActive || pending == null) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerRight,
      child: TextButton.icon(
        onPressed: () => cancelChallengeWithUndo(context, pending),
        icon: const Icon(Icons.close, size: 16),
        label: Text(l10n.challengeCancel),
        style: TextButton.styleFrom(
          foregroundColor: scheme.tertiary,
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}
