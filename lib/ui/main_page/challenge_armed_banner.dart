import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/ui/main_page/replay_armed_banner.dart';
import 'package:ssb_runner/ui/share/share_poster_painter.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

/// Cancels an armed challenge and offers an undo in the toast.
///
/// The ordinary settings were never touched, so arming the same snapshot again
/// is the complete undo.
void cancelChallengeWithUndo(BuildContext context, PendingChallenge pending) {
  final l10n = AppLocalizations.of(context);
  final settings = context.read<AppSettings>();
  final onSuccess = context.semanticColors.onSuccess;
  settings.clearPendingChallenge();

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
            settings.armChallenge(pending);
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

String challengeTargetName(AppLocalizations l10n, PendingChallenge pending) =>
    pending.target.challengerCallsign ?? l10n.challengeAnonymous;

String challengeContestLabel(PendingChallenge pending) =>
    pending.hasKnownContest ? pending.contestName : pending.contestId;

String challengeModeLabel(AppLocalizations l10n, PendingChallenge pending) =>
    pending.hasKnownMode
    ? l10n.trainingModeLabelById(pending.modeId)
    : pending.modeId;

String challengeDifficultyLabel(
  AppLocalizations l10n,
  PendingChallenge pending,
) => pending.hasKnownDifficulty
    ? l10n.trainingDifficultyLabelById(pending.difficultyId)
    : pending.difficultyId;

String challengeTargetCapsuleText(
  AppLocalizations l10n,
  PendingChallenge pending,
) {
  final name = pending.target.challengerCallsign ?? l10n.challengeAnonymous;
  return '$name · ${formatShareNumber(pending.target.score)}';
}

/// The settings drawer banner for an armed challenge.
class ChallengeArmedBanner extends StatelessWidget {
  const new({super.key, required this.pending, this.showLockHint = false});

  final PendingChallenge pending;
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
          l10n.challengeArmedTitle,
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
    final mode = l10n.trainingModeLabelById(pending.modeId);
    final difficulty = l10n.trainingDifficultyLabelById(pending.difficultyId);
    final target = challengeTargetName(l10n, pending);
    return [
      Text(
        l10n.challengeArmedDetail(
          pending.contestName,
          mode,
          difficulty,
          pending.durationMinutes,
        ),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 2),
      Text(
        l10n.challengeTargetLine(target, pending.target.score),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 2),
      Text(
        l10n.challengeArmedHint,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: scheme.onSurfaceVariant),
      ),
      if (showLockHint) ...[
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
  ) => Align(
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

/// Header capsule that opens the armed-challenge details popover.
class ChallengeStatusCapsule extends StatelessWidget {
  const new({super.key, required this.pending, this.showTarget = true});

  final PendingChallenge pending;
  final bool showTarget;

  static TextStyle? labelStyleOf(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall?.copyWith(
        color: Theme.of(context).colorScheme.tertiary,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
      );

  static TextStyle? targetStyleOf(BuildContext context) => Theme.of(context)
      .textTheme
      .labelSmall
      ?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        letterSpacing: 0.2,
      );

  static double measureWidth({
    required TextStyle? labelStyle,
    required TextStyle? targetStyle,
    required TextScaler textScaler,
    required TextDirection textDirection,
    required String label,
    String? targetSummary,
  }) => ReplayStatusCapsule.measureWidth(
    labelStyle: labelStyle,
    timeStyle: targetStyle,
    textScaler: textScaler,
    textDirection: textDirection,
    label: label,
    time: targetSummary,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final targetSummary = showTarget
        ? challengeTargetCapsuleText(l10n, pending)
        : null;

    return MenuAnchor(
      key: const Key('challengeStatusCapsule'),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerLow),
        minimumSize: const WidgetStatePropertyAll(Size(300, 0)),
        maximumSize: const WidgetStatePropertyAll(Size(340, 520)),
      ),
      menuChildren: _buildMenuChildren(context, l10n, scheme),
      builder: (context, controller, _) =>
          _buildCapsuleButton(context, controller, l10n, scheme, targetSummary),
    );
  }

  List<Widget> _buildMenuChildren(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final target = challengeTargetName(l10n, pending);
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.challengeArmedTitle,
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(color: scheme.tertiary),
            ),
            const SizedBox(height: 8),
            _DetailRow(
              label: l10n.settingsContest,
              value: challengeContestLabel(pending),
            ),
            _DetailRow(
              label: l10n.replayPanelModeLabel,
              value: challengeModeLabel(l10n, pending),
            ),
            _DetailRow(
              label: l10n.difficultyFieldLabel,
              value: challengeDifficultyLabel(l10n, pending),
            ),
            _DetailRow(
              label: l10n.incomingAccentFieldLabel,
              value: l10n.incomingAccentLabel(
                IncomingAccent.fromId(pending.accentId),
              ),
            ),
            _DetailRow(
              label: l10n.durationLabel,
              value: '${pending.durationMinutes} ${l10n.durationUnit}',
            ),
            _DetailRow(
              label: l10n.challengeVsTitle,
              value: l10n.challengeTargetLine(target, pending.target.score),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.challengeLockedHint,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      MenuItemButton(
        key: const Key('challengePanelCancel'),
        leadingIcon: Icon(Icons.close, size: 16, color: scheme.error),
        onPressed: () => cancelChallengeWithUndo(context, pending),
        child: Text(
          l10n.challengeCancel,
          style: TextStyle(color: scheme.error),
        ),
      ),
      const SizedBox(height: 4),
    ];
  }

  Widget _buildCapsuleButton(
    BuildContext context,
    MenuController controller,
    AppLocalizations l10n,
    ColorScheme scheme,
    String? targetSummary,
  ) => Tooltip(
    message: l10n.challengeArmedTitle,
    child: Semantics(
      button: true,
      label: l10n.challengeArmedDetail(
        pending.contestName,
        l10n.trainingModeLabelById(pending.modeId),
        l10n.trainingDifficultyLabelById(pending.difficultyId),
        pending.durationMinutes,
      ),
      excludeSemantics: true,
      child: SizedBox(
        height: 48,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () =>
                controller.isOpen ? controller.close() : controller.open(),
            borderRadius: BorderRadius.circular(8),
            child: Center(
              widthFactor: 1,
              child: Container(
                height: 26,
                padding: const EdgeInsets.symmetric(
                  horizontal: ReplayStatusCapsule.padH,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.emoji_events_outlined,
                      size: ReplayStatusCapsule.iconSize,
                      color: scheme.tertiary,
                    ),
                    const SizedBox(width: ReplayStatusCapsule.iconGap),
                    Text(
                      l10n.challengeStatusChip,
                      maxLines: 1,
                      style: labelStyleOf(context),
                    ),
                    if (targetSummary != null) ...[
                      const SizedBox(width: ReplayStatusCapsule.timeGap),
                      Text(
                        targetSummary,
                        maxLines: 1,
                        style: targetStyleOf(context),
                      ),
                    ],
                    const SizedBox(width: ReplayStatusCapsule.chevronGap),
                    Icon(
                      Icons.keyboard_arrow_down,
                      size: ReplayStatusCapsule.chevronSize,
                      color: scheme.tertiary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const new({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 86,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
