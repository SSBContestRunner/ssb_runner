import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/session_review.dart';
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

/// Read-only view of a challenge, whether it is still armed or already driving
/// a live run.
///
/// [ChallengeDisplayInfo.fromActiveRun] deliberately drops the
/// [PendingChallenge] reference: an active session can never offer "cancel
/// challenge", only "end session".
class ChallengeDisplayInfo {
  const new({
    required this.contestId,
    required this.contestName,
    required this.modeId,
    required this.difficultyId,
    required this.accentId,
    required this.durationMinutes,
    required this.target,
    required this.isActive,
    required this.pending,
  });

  factory fromPending(PendingChallenge pending) => ChallengeDisplayInfo(
    contestId: pending.contestId,
    contestName: pending.contestName,
    modeId: pending.modeId,
    difficultyId: pending.difficultyId,
    accentId: pending.accentId,
    durationMinutes: pending.durationMinutes,
    target: pending.target,
    isActive: false,
    pending: pending,
  );

  factory fromActiveRun(TrainingRunMetadata run) {
    final target = run.challengeTarget;
    if (target == null) {
      throw ArgumentError.value(
        run.runId,
        'run',
        'An active challenge display requires a challenge target',
      );
    }
    return ChallengeDisplayInfo(
      contestId: run.contestId,
      contestName: run.contestName,
      modeId: run.modeId,
      difficultyId: run.difficultyId,
      accentId: run.accentId,
      durationMinutes: run.configuredDurationMinutes ?? 0,
      target: target,
      isActive: true,
      pending: null,
    );
  }

  final String contestId;
  final String contestName;
  final String modeId;
  final String difficultyId;
  final String accentId;
  final int durationMinutes;
  final ChallengeTarget target;
  final bool isActive;
  final PendingChallenge? pending;

  bool get hasKnownContest => ContestRegistry.canonicalId(contestId) != null;

  bool get hasKnownMode =>
      const {'run', 'search-and-pounce', 'pileup'}.contains(modeId);

  bool get hasKnownDifficulty =>
      const {'beginner', 'standard', 'advanced'}.contains(difficultyId);

  bool get hasKnownAccent =>
      const {'auto', 'us', 'uk', 'jp', 'ru', 'in'}.contains(accentId);
}

String challengeTargetName(AppLocalizations l10n, ChallengeDisplayInfo info) =>
    info.target.challengerCallsign ?? l10n.challengeAnonymous;

String challengeContestLabel(ChallengeDisplayInfo info) =>
    info.hasKnownContest ? info.contestName : info.contestId;

String challengeModeLabel(AppLocalizations l10n, ChallengeDisplayInfo info) =>
    info.hasKnownMode ? l10n.trainingModeLabelById(info.modeId) : info.modeId;

String challengeDifficultyLabel(
  AppLocalizations l10n,
  ChallengeDisplayInfo info,
) => info.hasKnownDifficulty
    ? l10n.trainingDifficultyLabelById(info.difficultyId)
    : info.difficultyId;

String challengeTargetCapsuleText(
  AppLocalizations l10n,
  ChallengeDisplayInfo info,
) {
  final name = challengeTargetName(l10n, info);
  return '$name · ${formatShareNumber(info.target.score)}';
}

/// Verified-score difference against the challenge target, using the same
/// copy as the post-session VS card.
String challengeDeltaLabel(AppLocalizations l10n, int delta) {
  if (delta > 0) return l10n.challengeVsWin(delta);
  if (delta < 0) return l10n.challengeVsBehind(-delta);
  return l10n.challengeVsTie;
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

/// Header capsule that opens armed/active challenge details.
class ChallengeStatusCapsule extends StatelessWidget {
  new({
    super.key,
    ChallengeDisplayInfo? info,
    PendingChallenge? pending,
    this.showTarget = true,
  }) : assert(
         info != null || pending != null,
         'ChallengeStatusCapsule needs either info or pending',
       ),
       info = info ?? ChallengeDisplayInfo.fromPending(pending!);

  final ChallengeDisplayInfo info;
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
        ? challengeTargetCapsuleText(l10n, info)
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
    final target = challengeTargetName(l10n, info);
    final pending = info.pending;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              info.isActive
                  ? l10n.challengeActiveTitle
                  : l10n.challengeArmedTitle,
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(color: scheme.tertiary),
            ),
            const SizedBox(height: 8),
            _DetailRow(
              label: l10n.settingsContest,
              value: challengeContestLabel(info),
            ),
            _DetailRow(
              label: l10n.replayPanelModeLabel,
              value: challengeModeLabel(l10n, info),
            ),
            _DetailRow(
              label: l10n.difficultyFieldLabel,
              value: challengeDifficultyLabel(l10n, info),
            ),
            _DetailRow(
              label: l10n.incomingAccentFieldLabel,
              value: l10n.incomingAccentLabel(
                IncomingAccent.fromId(info.accentId),
              ),
            ),
            _DetailRow(
              label: l10n.durationLabel,
              value: '${info.durationMinutes} ${l10n.durationUnit}',
            ),
            _DetailRow(
              label: l10n.challengeVsTitle,
              value: l10n.challengeTargetLine(target, info.target.score),
            ),
            const SizedBox(height: 6),
            Text(
              info.isActive
                  ? l10n.challengeActiveHint
                  : l10n.challengeLockedHint,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      // Only an armed challenge can be cancelled; a live one must be ended
      // through the session's "end training" action.
      if (!info.isActive && pending != null)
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
    message: info.isActive
        ? l10n.challengeActiveTitle
        : l10n.challengeArmedTitle,
    child: Semantics(
      button: true,
      label: l10n.challengeArmedDetail(
        challengeContestLabel(info),
        challengeModeLabel(l10n, info),
        challengeDifficultyLabel(l10n, info),
        info.durationMinutes,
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
