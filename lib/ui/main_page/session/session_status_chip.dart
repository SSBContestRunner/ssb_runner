import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/time_format.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/ui/main_page/replay_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/session/session_card_view.dart';
import 'package:ssb_runner/ui/main_page/settings_issues_dialog.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// Single source of session state for the header and the start button.
class SessionStatusChip extends ConsumerWidget {
  const new({super.key, required this.status, this.compact = false});

  final SessionStatus status;

  /// Drops the label (keeping the icon, tooltip, semantics and tap target) when
  /// the header row also has to fit the replay capsule.
  final bool compact;

  /// Paused and resuming share one visual: the run is frozen either way.
  static double widthFor({
    required BuildContext context,
    required SessionStatus status,
  }) {
    final style = Theme.of(context).textTheme.labelSmall
        ?.copyWith(fontWeight: FontWeight.w600);
    return 10 +
        _indicatorWidth(status) +
        6 +
        measureText(
          _labelFor(context, status),
          style,
          MediaQuery.textScalerOf(context),
          Directionality.of(context),
        ) +
        10;
  }

  static double compactWidthFor(SessionStatus status) =>
      20 + _indicatorWidth(status);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final label = _labelFor(context, status);
    final chip = _StatusChipSurface(status: status, compact: compact);

    if (_isPausedLike(status.phase)) {
      // Pause time lives only in the tooltip: the panel must not show a
      // second, always-visible pause readout.
      return _PauseDurationTooltip(
        contestTimer: ref.read(contestTimerProvider),
        label: label,
        child: chip,
      );
    }
    if (!compact) return chip;
    return Tooltip(message: label, child: chip);
  }
}

class _StatusChipSurface extends StatelessWidget {
  const new({required this.status, required this.compact});

  final SessionStatus status;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = _colorsFor(context, status);
    final isPending = _isPending(status);
    final label = _labelFor(context, status);

    return SizedBox(
      height: 40,
      child: Center(
        widthFactor: 1,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: isPending
                ? () => showSettingsIssuesDialog(context, issues: status.issues)
                : null,
            borderRadius: BorderRadius.circular(8),
            child: Semantics(
              // The chip is the single source of session state, so announce
              // changes to screen readers.
              liveRegion: true,
              button: isPending,
              label: _semanticsLabelFor(context, status),
              excludeSemantics: true,
              child: Container(
                key: const Key('sessionStatusChip'),
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: colors.background,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _StatusIndicator(
                      foreground: colors.foreground,
                      showsDot: _showsDot(status),
                    ),
                    if (!compact) ...[
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colors.foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Status dot while a run is frozen, running or blocked; a check when ready.
class _StatusIndicator extends StatelessWidget {
  const new({required this.foreground, required this.showsDot});

  final Color foreground;
  final bool showsDot;

  @override
  Widget build(BuildContext context) {
    if (!showsDot) {
      return Icon(Icons.check_rounded, size: 14, color: foreground);
    }
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(shape: BoxShape.circle, color: foreground),
    );
  }
}

/// Keeps the chip tooltip current while a run stays paused.
///
/// The contest clock is frozen, so nothing else rebuilds this subtree; a
/// one-second ticker only runs while the paused chip is mounted.
class _PauseDurationTooltip extends StatefulWidget {
  const new({
    required this.contestTimer,
    required this.label,
    required this.child,
  });

  final ContestTimer contestTimer;
  final String label;
  final Widget child;

  @override
  State<_PauseDurationTooltip> createState() => _PauseDurationTooltipState();
}

class _PauseDurationTooltipState extends State<_PauseDurationTooltip> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final timer = widget.contestTimer;
    return Tooltip(
      message: l10n.sessionPausedTooltip(
        widget.label,
        formatDuration(timer.pausedDurationIncludingCurrent),
        timer.pauseCount,
      ),
      child: widget.child,
    );
  }
}

bool _isPausedLike(ContestSessionPhase phase) =>
    phase == ContestSessionPhase.paused ||
    phase == ContestSessionPhase.resuming;

bool _isPending(SessionStatus status) =>
    status.phase == ContestSessionPhase.idle && status.issues.isNotEmpty;

bool _showsDot(SessionStatus status) =>
    status.phase != ContestSessionPhase.idle || status.issues.isNotEmpty;

/// Ready sessions show a 14px check icon, every other state a 7px dot.
double _indicatorWidth(SessionStatus status) => _showsDot(status) ? 7 : 14;

String _labelFor(BuildContext context, SessionStatus status) {
  final l10n = AppLocalizations.of(context);
  return switch (status.phase) {
    ContestSessionPhase.running => l10n.sessionStatusRunning,
    ContestSessionPhase.paused => l10n.sessionStatusPaused,
    ContestSessionPhase.resuming => l10n.sessionStatusResuming,
    ContestSessionPhase.settling => l10n.sessionStatusSettling,
    ContestSessionPhase.idle =>
      status.issues.isEmpty
          ? l10n.sessionStatusReady
          : l10n.sessionStatusPending(status.issues.length),
  };
}

String _semanticsLabelFor(BuildContext context, SessionStatus status) {
  final l10n = AppLocalizations.of(context);
  return switch (status.phase) {
    ContestSessionPhase.running => l10n.sessionStatusRunning,
    ContestSessionPhase.paused => l10n.sessionStatusPaused,
    ContestSessionPhase.resuming => l10n.sessionStatusResuming,
    ContestSessionPhase.settling => l10n.sessionStatusSettling,
    ContestSessionPhase.idle =>
      status.issues.isEmpty
          ? l10n.sessionStatusReady
          : l10n.readinessIncomplete(status.issues.length),
  };
}

({Color background, Color foreground}) _colorsFor(
  BuildContext context,
  SessionStatus status,
) {
  final scheme = Theme.of(context).colorScheme;
  final semantic = context.semanticColors;

  if (status.phase == ContestSessionPhase.running) {
    return (
      background: semantic.successContainer,
      foreground: semantic.onSuccessContainer,
    );
  }
  if (_isPausedLike(status.phase)) {
    return (
      background: scheme.tertiaryContainer,
      foreground: scheme.onTertiaryContainer,
    );
  }
  if (_isPending(status)) {
    return (
      background: scheme.errorContainer,
      foreground: scheme.onErrorContainer,
    );
  }
  // V2 keeps the container fill but draws the check and label in the brand
  // blue, matching the approved prototype instead of the darker
  // onPrimaryContainer role.
  return (background: scheme.primaryContainer, foreground: scheme.primary);
}
