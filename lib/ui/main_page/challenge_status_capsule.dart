import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/ui/main_page/capsule_metrics.dart';
import 'package:ssb_runner/ui/main_page/challenge_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/challenge_display_info.dart';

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

  /// Text styles and layout this capsule measures itself with.
  static CapsuleMetrics metricsOf(BuildContext context) => CapsuleMetrics(
    labelStyle: _labelStyle(context),
    valueStyle: _targetStyle(context),
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: Directionality.of(context),
  );

  static TextStyle? _labelStyle(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall?.copyWith(
        color: Theme.of(context).colorScheme.tertiary,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
      );

  static TextStyle? _targetStyle(BuildContext context) => Theme.of(context)
      .textTheme
      .labelSmall
      ?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        letterSpacing: 0.2,
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return MenuAnchor(
      key: const Key('challengeStatusCapsule'),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerLow),
        minimumSize: const WidgetStatePropertyAll(Size(300, 0)),
        maximumSize: const WidgetStatePropertyAll(Size(340, 520)),
      ),
      menuChildren: _buildMenuChildren(context),
      builder: (context, controller, _) =>
          _buildCapsuleButton(context, controller),
    );
  }

  List<Widget> _buildMenuChildren(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final pending = info.pending;
    return [
      _ChallengeMenuDetails(info: info),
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

  Widget _buildCapsuleButton(BuildContext context, MenuController controller) {
    final l10n = AppLocalizations.of(context);
    return Tooltip(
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
        child: _ChallengeCapsulePill(
          info: info,
          showTarget: showTarget,
          onTap: () =>
              controller.isOpen ? controller.close() : controller.open(),
        ),
      ),
    );
  }
}

/// The rounded pill inside the 48dp hit band.
class _ChallengeCapsulePill extends StatelessWidget {
  const new({
    required this.info,
    required this.showTarget,
    required this.onTap,
  });

  final ChallengeDisplayInfo info;
  final bool showTarget;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final targetSummary = showTarget
        ? challengeTargetCapsuleText(l10n, info)
        : null;

    return SizedBox(
      height: 48,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Center(
            widthFactor: 1,
            child: Container(
              height: 26,
              padding: const EdgeInsets.symmetric(
                horizontal: CapsuleMetrics.padH,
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
                    size: CapsuleMetrics.iconSize,
                    color: scheme.tertiary,
                  ),
                  const SizedBox(width: CapsuleMetrics.iconGap),
                  Text(
                    l10n.challengeStatusChip,
                    maxLines: 1,
                    style: ChallengeStatusCapsule._labelStyle(context),
                  ),
                  if (targetSummary != null) ...[
                    const SizedBox(width: CapsuleMetrics.timeGap),
                    Text(
                      targetSummary,
                      maxLines: 1,
                      style: ChallengeStatusCapsule._targetStyle(context),
                    ),
                  ],
                  const SizedBox(width: CapsuleMetrics.chevronGap),
                  Icon(
                    Icons.keyboard_arrow_down,
                    size: CapsuleMetrics.chevronSize,
                    color: scheme.tertiary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The anchored menu body: every locked field plus the lock explanation.
class _ChallengeMenuDetails extends StatelessWidget {
  const new({required this.info});

  final ChallengeDisplayInfo info;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final target = challengeTargetName(l10n, info);

    return Padding(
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
            info.isActive ? l10n.challengeActiveHint : l10n.challengeLockedHint,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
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
