import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

/// Cancels an armed replay and offers an undo in the toast.
///
/// Both the settings drawer banner and the session-card popover use this so the
/// two cancel paths behave the same: the ordinary settings were never touched,
/// so arming the same snapshot again is the complete undo.
void cancelReplayWithUndo(BuildContext context, PendingReplay pending) {
  final l10n = AppLocalizations.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final notifier = container.read(settingsStateProvider.notifier);
  final onSuccess = context.semanticColors.onSuccess;
  notifier.clearPendingReplay();

  late final ToastificationItem item;
  item = toastification.show(
    title: Row(
      children: [
        Expanded(child: Text(l10n.replayCancelledToast)),
        const SizedBox(width: 8),
        TextButton(
          key: const Key('replayUndoAction'),
          onPressed: () {
            toastification.dismiss(item);
            notifier.armReplay(pending);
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

String replayContestLabel(PendingReplay pending) =>
    pending.hasKnownContest ? pending.contestName : pending.contestId;

String replayModeLabel(AppLocalizations l10n, PendingReplay pending) =>
    pending.hasKnownMode
    ? l10n.trainingModeLabelById(pending.modeId)
    : pending.modeId;

String replayDifficultyLabel(AppLocalizations l10n, PendingReplay pending) =>
    pending.hasKnownDifficulty
    ? l10n.difficultyNameById(
        pending.difficultyId,
        snapshot: pending.difficultySnapshot,
      )
    : pending.difficultyId;

/// "Armed at" moment, never a scheduled start time.
String formatReplayArmedAt(BuildContext context, DateTime armedAtUtc) {
  final local = armedAtUtc.toLocal();
  final material = MaterialLocalizations.of(context);
  return '${material.formatMediumDate(local)} '
      '${material.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}

String formatReplayArmedTimeOnly(BuildContext context, DateTime armedAtUtc) {
  final local = armedAtUtc.toLocal();
  return MaterialLocalizations.of(context)
      .formatTimeOfDay(TimeOfDay.fromDateTime(local));
}

/// Measures one line of [text] with [style], the unit the header capsule math
/// is built from.
double measureText(
  String text,
  TextStyle? style,
  TextScaler textScaler,
  TextDirection textDirection,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: textDirection,
    textScaler: textScaler,
    maxLines: 1,
  )..layout();
  return painter.width;
}

/// The settings drawer banner.
///
/// The session card no longer reserves a strip for this: the header capsule and
/// its anchored popover replaced it. The drawer keeps the full explanation
/// because it also carries the lock hint.
class ReplayArmedBanner extends StatelessWidget {
  const new({super.key, required this.pending, this.showLockHint = false});

  final PendingReplay pending;

  /// The settings drawer also explains that contest/mode/difficulty are locked.
  final bool showLockHint;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Container(
      key: const Key('replayArmedBanner'),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          scheme.primaryContainer.withValues(alpha: 0.38),
          scheme.surface,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.22),
            scheme.outlineVariant,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(context, l10n, scheme),
          const SizedBox(height: 4),
          ..._buildDetails(context, l10n, scheme),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () => cancelReplayWithUndo(context, pending),
              icon: const Icon(Icons.close, size: 16),
              label: Text(l10n.cancelReplay),
              style: TextButton.styleFrom(
                foregroundColor: scheme.primary,
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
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
      Icon(Icons.replay_outlined, size: 16, color: scheme.primary),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          l10n.replayArmedTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(color: scheme.primary),
        ),
      ),
    ],
  );

  /// The armed snapshot lines: contest/mode/difficulty, armed-at, and hints.
  List<Widget> _buildDetails(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final body = Theme.of(context).textTheme.bodySmall;
    final muted = body?.copyWith(color: scheme.onSurfaceVariant);
    return [
      Text(
        l10n.replayArmedDetail(
          replayContestLabel(pending),
          replayModeLabel(l10n, pending),
          replayDifficultyLabel(l10n, pending),
        ),
        style: body,
      ),
      const SizedBox(height: 2),
      Text(
        l10n.replayArmedAt(formatReplayArmedAt(context, pending.armedAtUtc)),
        style: body,
      ),
      const SizedBox(height: 2),
      Text(l10n.replayArmedStationHint, style: muted),
      if (showLockHint) ...[
        const SizedBox(height: 2),
        Text(l10n.replayLockedHint, style: muted),
      ],
    ];
  }
}
