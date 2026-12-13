import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/time_format.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_run/score_manager.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/audio/audio_bootstrap.dart';
import 'package:ssb_runner/platform/audio/audio_monitor_ui.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/input/immersive_input.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/settings/settings_readiness.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/ui/main_page/challenge_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/replay_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/settings_cubits.dart';
import 'package:ssb_runner/ui/main_page/settings_issues_dialog.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result_list_cubit.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

class SessionPanel extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider(create: (context) => _ScoreCubit(context: context)),
        BlocProvider(
          create: (context) => _TimerCubit(contestTimer: context.read()),
        ),
        BlocProvider(
          create: (context) => _QsoSpeedCubit(
            contestTimer: context.read(),
            contestManager: context.read(),
          ),
        ),
        BlocProvider(
          create: (context) => _RunBtnCubit(contestManager: context.read()),
        ),
      ],
      child: const _SessionCard(),
    );
  }
}

class _SessionCard extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<_RunBtnCubit, ContestSessionPhase>(
      builder: (context, phase) => ValueListenableBuilder<int>(
        valueListenable: context.read<AppSettings>().settingsRevision,
        builder: (context, _, _) => _SessionCardBody(phase: phase),
      ),
    );
  }
}

/// Derived read-only display view for the session card. Extracted from
/// `_SessionCard.build` so each build method stays within the complexity
/// guard rails.
class _SessionCardView {
  const new({
    required this.issues,
    required this.pendingReplay,
    required this.pendingChallenge,
    required this.activeChallenge,
    required this.displayChallenge,
    required this.totalDuration,
  });

  factory _derive(BuildContext context, bool isActive) {
    final settings = context.read<AppSettings>();
    final dxccManager = context.read<DxccManager>();
    final contestManager = context.read<ContestManager>();
    final options = context.watch<TrainingOptionsCubit>().state;

    // Readiness is computed once per settings revision and shared by
    // the status chip and the start button, so both always describe
    // the same set of blockers. Active sessions (including paused
    // ones) do not re-evaluate settings: editing them mid-run must not
    // disturb the chip.
    final issues = isActive
        ? const <SettingsIssue>[]
        : checkSettingsReadiness(settings: settings, dxccManager: dxccManager);
    final pendingReplay = isActive ? null : settings.pendingReplay;
    // The armed snapshot only labels the idle start button. Once the
    // run exists, its frozen metadata is the single display source.
    final pendingChallenge = isActive ? null : settings.pendingChallenge;
    final activeRun = isActive ? contestManager.activeRun : null;
    final activeChallenge =
        activeRun != null && activeRun.challengeTarget != null
        ? ChallengeDisplayInfo.fromActiveRun(activeRun)
        : null;
    final displayChallenge =
        activeChallenge ??
        (pendingChallenge != null
            ? ChallengeDisplayInfo.fromPending(pendingChallenge)
            : null);
    // A paused or finished run keeps its frozen duration: the live
    // setting must not re-scale the timer or the progress bar.
    final frozenTotal = context.read<ContestTimer>().totalDuration;
    final standbyMinutes =
        pendingChallenge?.durationMinutes ?? options.duration;
    final totalDuration = isActive && frozenTotal > Duration.zero
        ? frozenTotal
        : Duration(minutes: standbyMinutes);

    return _SessionCardView(
      issues: issues,
      pendingReplay: pendingReplay,
      pendingChallenge: pendingChallenge,
      activeChallenge: activeChallenge,
      displayChallenge: displayChallenge,
      totalDuration: totalDuration,
    );
  }

  final List<SettingsIssue> issues;
  final PendingReplay? pendingReplay;
  final PendingChallenge? pendingChallenge;
  final ChallengeDisplayInfo? activeChallenge;
  final ChallengeDisplayInfo? displayChallenge;
  final Duration totalDuration;
}

class _SessionCardBody extends StatelessWidget {
  const new({required this.phase});
  final ContestSessionPhase phase;

  @override
  Widget build(BuildContext context) {
    final view = _SessionCardView._derive(
      context,
      phase != ContestSessionPhase.idle,
    );
    final scheme = Theme.of(context).colorScheme;
    final contest = context.watch<ContestSettingCubit>().state;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _SessionHeader(
            phase: phase,
            issues: view.issues,
            pendingReplay: view.pendingReplay,
            displayChallenge: view.displayChallenge,
            contestName: contest.name,
            duration: view.totalDuration.inMinutes,
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                view.activeChallenge != null ? 4 : 16,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _TimerBlock(totalDuration: view.totalDuration),
                  const SizedBox(height: 10),
                  _ProgressBlock(totalDuration: view.totalDuration),
                  SizedBox(height: view.activeChallenge != null ? 8 : 14),
                  _SessionStatsBlock(
                    activeTarget: view.activeChallenge?.target,
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            child: _RunSection(
              phase: phase,
              issues: view.issues,
              hasPendingReplay: view.pendingReplay != null,
              hasPendingChallenge: view.pendingChallenge != null,
            ),
          ),
        ],
      ),
    );
  }
}

class _SessionHeader extends StatelessWidget {
  const new({
    required this.phase,
    required this.issues,
    required this.pendingReplay,
    required this.displayChallenge,
    required this.contestName,
    required this.duration,
  });

  final ContestSessionPhase phase;
  final List<SettingsIssue> issues;
  final PendingReplay? pendingReplay;
  final ChallengeDisplayInfo? displayChallenge;
  final String contestName;
  final int duration;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;

    return ConstrainedBox(
      key: const Key('sessionHeader'),
      // Grows with the text scale instead of clipping the metadata line.
      constraints: const BoxConstraints(minHeight: 68),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final available = constraints.maxWidth;
            final layout = _layoutCapsules(
              context,
              available: available,
              titleStyle: textTheme.titleMedium,
              l10n: l10n,
            );
            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildTitleRow(
                  l10n,
                  textTheme.titleMedium,
                  showTime: layout.showTime,
                  showChallengeTarget: layout.showChallengeTarget,
                  compactStatus: layout.compactStatus,
                ),
                const SizedBox(height: 1),
                _HeaderMetadataLine(
                  items: _buildMetadataItems(l10n),
                  style: textTheme.bodySmall,
                  maxWidth: available,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  ({bool showTime, bool showChallengeTarget, bool compactStatus})
  _layoutCapsules(
    BuildContext context, {
    required double available,
    required TextStyle? titleStyle,
    required AppLocalizations l10n,
  }) {
    final pending = pendingReplay;
    final challenge = displayChallenge;
    if (pending == null && challenge == null) {
      return (
        showTime: false,
        showChallengeTarget: false,
        compactStatus: false,
      );
    }

    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final statusWidth = _StatusChip.widthFor(
      context: context,
      phase: phase,
      issues: issues,
    );
    final compactStatusWidth = _StatusChip.compactWidthFor(
      phase: phase,
      issues: issues,
    );
    final titleWidth = measureText(
      l10n.sessionTitle,
      titleStyle,
      scaler,
      direction,
    );
    final budget = available - 2;
    final replayFit = pending == null
        ? (showDetail: false, compactStatus: false)
        : _fitReplayCapsule(
            context,
            pending: pending,
            budget: budget,
            titleWidth: titleWidth,
            statusWidth: statusWidth,
            compactStatusWidth: compactStatusWidth,
            scaler: scaler,
            direction: direction,
            l10n: l10n,
          );
    final challengeFit = challenge == null
        ? (showDetail: false, compactStatus: false)
        : _fitChallengeCapsule(
            context,
            challenge: challenge,
            budget: budget,
            titleWidth: titleWidth,
            statusWidth: statusWidth,
            compactStatusWidth: compactStatusWidth,
            scaler: scaler,
            direction: direction,
            l10n: l10n,
          );

    return (
      showTime: replayFit.showDetail,
      showChallengeTarget: challengeFit.showDetail,
      compactStatus: replayFit.compactStatus || challengeFit.compactStatus,
    );
  }

  ({bool showDetail, bool compactStatus}) _fitReplayCapsule(
    BuildContext context, {
    required PendingReplay pending,
    required double budget,
    required double titleWidth,
    required double statusWidth,
    required double compactStatusWidth,
    required TextScaler scaler,
    required TextDirection direction,
    required AppLocalizations l10n,
  }) => _fitCapsule(
    budget: budget,
    titleWidth: titleWidth,
    statusWidth: statusWidth,
    compactStatusWidth: compactStatusWidth,
    capsuleWidth: ReplayStatusCapsule.measureWidth(
      labelStyle: ReplayStatusCapsule.labelStyleOf(context),
      timeStyle: ReplayStatusCapsule.timeStyleOf(context),
      textScaler: scaler,
      textDirection: direction,
      label: l10n.replayStatusChip,
    ),
    capsuleDetailWidth: ReplayStatusCapsule.measureWidth(
      labelStyle: ReplayStatusCapsule.labelStyleOf(context),
      timeStyle: ReplayStatusCapsule.timeStyleOf(context),
      textScaler: scaler,
      textDirection: direction,
      label: l10n.replayStatusChip,
      time: formatReplayArmedTimeOnly(context, pending.armedAtUtc),
    ),
  );

  ({bool showDetail, bool compactStatus}) _fitChallengeCapsule(
    BuildContext context, {
    required ChallengeDisplayInfo challenge,
    required double budget,
    required double titleWidth,
    required double statusWidth,
    required double compactStatusWidth,
    required TextScaler scaler,
    required TextDirection direction,
    required AppLocalizations l10n,
  }) => _fitCapsule(
    budget: budget,
    titleWidth: titleWidth,
    statusWidth: statusWidth,
    compactStatusWidth: compactStatusWidth,
    capsuleWidth: ChallengeStatusCapsule.measureWidth(
      labelStyle: ChallengeStatusCapsule.labelStyleOf(context),
      targetStyle: ChallengeStatusCapsule.targetStyleOf(context),
      textScaler: scaler,
      textDirection: direction,
      label: l10n.challengeStatusChip,
    ),
    capsuleDetailWidth: ChallengeStatusCapsule.measureWidth(
      labelStyle: ChallengeStatusCapsule.labelStyleOf(context),
      targetStyle: ChallengeStatusCapsule.targetStyleOf(context),
      textScaler: scaler,
      textDirection: direction,
      label: l10n.challengeStatusChip,
      targetSummary: challengeTargetCapsuleText(l10n, challenge),
    ),
  );

  ({bool showDetail, bool compactStatus}) _fitCapsule({
    required double budget,
    required double titleWidth,
    required double statusWidth,
    required double compactStatusWidth,
    required double capsuleWidth,
    required double capsuleDetailWidth,
  }) {
    // A replay or challenge capsule is the only status item that can carry
    // extra details, so it yields first when the title row is tight.
    var showDetail = false;
    var compactStatus = false;
    if (titleWidth + 8 + statusWidth + 6 + capsuleDetailWidth <= budget) {
      showDetail = true;
    } else if (titleWidth + 8 + statusWidth + 6 + capsuleWidth > budget) {
      compactStatus = true;
    }
    compactStatus =
        compactStatus ||
        titleWidth + 8 + compactStatusWidth + 6 + capsuleWidth > budget;
    return (showDetail: showDetail, compactStatus: compactStatus);
  }

  Map<_HeaderItem, String> _buildMetadataItems(AppLocalizations l10n) {
    final pending = pendingReplay;
    final challenge = displayChallenge;
    return <_HeaderItem, String>{
      _HeaderItem.contest: challenge != null
          ? challengeContestLabel(challenge)
          : pending != null
          ? replayContestLabel(pending)
          : contestName,
      if (challenge != null) ...{
        _HeaderItem.mode: challengeModeLabel(l10n, challenge),
        _HeaderItem.difficulty: challengeDifficultyLabel(l10n, challenge),
      } else if (pending != null) ...{
        _HeaderItem.mode: replayModeLabel(l10n, pending),
        _HeaderItem.difficulty: replayDifficultyLabel(l10n, pending),
      },
      _HeaderItem.duration: '$duration ${l10n.durationUnit}',
    };
  }

  Widget _buildTitleRow(
    AppLocalizations l10n,
    TextStyle? titleStyle, {
    required bool showTime,
    required bool showChallengeTarget,
    required bool compactStatus,
  }) => Row(
    children: [
      Flexible(
        child: Text(
          l10n.sessionTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: titleStyle,
        ),
      ),
      const SizedBox(width: 8),
      _StatusChip(phase: phase, issues: issues, compact: compactStatus),
      if (pendingReplay != null) ...[
        const SizedBox(width: 6),
        ReplayStatusCapsule(
          pending: pendingReplay!,
          duration: duration,
          showTime: showTime,
        ),
      ],
      if (displayChallenge != null) ...[
        const SizedBox(width: 6),
        ChallengeStatusCapsule(
          info: displayChallenge,
          showTarget: showChallengeTarget,
        ),
      ],
    ],
  );
}

/// Header facts with whole-item hiding.
///
/// Items are measured with the same text style they render with and removed in
/// priority order, so a narrow card never shows an ellipsis or an orphaned
/// separator. Duration goes first (the timer and progress bar already repeat
/// it), then the contest name (the card subtitle owns it), then difficulty,
/// leaving mode last because it decides how the session behaves.
enum _HeaderItem { contest, mode, difficulty, duration }

class _HeaderMetadataLine extends StatelessWidget {
  const new({required this.items, required this.style, required this.maxWidth});

  final Map<_HeaderItem, String> items;
  final TextStyle? style;
  final double maxWidth;

  static const List<_HeaderItem> _hideOrder = [
    _HeaderItem.duration,
    _HeaderItem.contest,
    _HeaderItem.difficulty,
    _HeaderItem.mode,
  ];

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final separatorWidth = measureText(' · ', style, scaler, direction);
    final hidden = <_HeaderItem>{};

    double totalWidth() {
      final visible = items.keys.where((key) => !hidden.contains(key)).toList();
      if (visible.isEmpty) return 0;
      var width = separatorWidth * (visible.length - 1);
      for (final key in visible) {
        width += measureText(items[key]!, style, scaler, direction);
      }
      return width;
    }

    for (final key in _hideOrder) {
      if (totalWidth() <= maxWidth - 2) break;
      if (items.containsKey(key)) hidden.add(key);
    }

    final visible = items.entries
        .where((entry) => !hidden.contains(entry.key))
        .toList();

    return Row(
      key: const Key('sessionHeaderMetadata'),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < visible.length; index++) ...[
          if (index > 0) Text(' · ', maxLines: 1, style: style),
          Text(visible[index].value, maxLines: 1, style: style),
        ],
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const new({required this.phase, required this.issues, this.compact = false});

  final ContestSessionPhase phase;
  final List<SettingsIssue> issues;

  /// Drops the label (keeping the icon, tooltip, semantics and tap target) when
  /// the header row also has to fit the replay capsule.
  final bool compact;

  /// Paused and resuming share one visual: the run is frozen either way.
  static bool _isPausedLike(ContestSessionPhase phase) =>
      phase == ContestSessionPhase.paused ||
      phase == ContestSessionPhase.resuming;

  static bool _isPending(
    ContestSessionPhase phase,
    List<SettingsIssue> issues,
  ) => phase == ContestSessionPhase.idle && issues.isNotEmpty;

  static String labelFor(
    BuildContext context, {
    required ContestSessionPhase phase,
    required List<SettingsIssue> issues,
  }) {
    final l10n = AppLocalizations.of(context);
    return switch (phase) {
      ContestSessionPhase.running => l10n.sessionStatusRunning,
      ContestSessionPhase.paused => l10n.sessionStatusPaused,
      ContestSessionPhase.resuming => l10n.sessionStatusResuming,
      ContestSessionPhase.idle =>
        issues.isNotEmpty
            ? l10n.sessionStatusPending(issues.length)
            : l10n.sessionStatusReady,
    };
  }

  static String semanticsLabelFor(
    BuildContext context, {
    required ContestSessionPhase phase,
    required List<SettingsIssue> issues,
  }) {
    final l10n = AppLocalizations.of(context);
    return switch (phase) {
      ContestSessionPhase.running => l10n.sessionStatusRunning,
      ContestSessionPhase.paused => l10n.sessionStatusPaused,
      ContestSessionPhase.resuming => l10n.sessionStatusResuming,
      ContestSessionPhase.idle =>
        issues.isNotEmpty
            ? l10n.readinessIncomplete(issues.length)
            : l10n.sessionStatusReady,
    };
  }

  static double _indicatorWidth(
    ContestSessionPhase phase,
    List<SettingsIssue> issues,
  ) => phase == ContestSessionPhase.idle && issues.isEmpty ? 14 : 7;

  static double widthFor({
    required BuildContext context,
    required ContestSessionPhase phase,
    required List<SettingsIssue> issues,
  }) {
    final style = Theme.of(context).textTheme.labelSmall
        ?.copyWith(fontWeight: FontWeight.w600);
    return 10 +
        _indicatorWidth(phase, issues) +
        6 +
        measureText(
          labelFor(context, phase: phase, issues: issues),
          style,
          MediaQuery.textScalerOf(context),
          Directionality.of(context),
        ) +
        10;
  }

  static double compactWidthFor({
    required ContestSessionPhase phase,
    required List<SettingsIssue> issues,
  }) => 20 + _indicatorWidth(phase, issues);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final semantic = context.semanticColors;

    final isRunning = phase == ContestSessionPhase.running;
    final isPausedLike = _isPausedLike(phase);
    final isPending = _isPending(phase, issues);
    final background = isRunning
        ? semantic.successContainer
        : isPausedLike
        ? scheme.tertiaryContainer
        : isPending
        ? scheme.errorContainer
        : scheme.primaryContainer;
    final foreground = isRunning
        ? semantic.onSuccessContainer
        : isPausedLike
        ? scheme.onTertiaryContainer
        : isPending
        ? scheme.onErrorContainer
        // V2 keeps the container fill but draws the check and label in the
        // brand blue, matching the approved prototype instead of the darker
        // onPrimaryContainer role.
        : scheme.primary;

    final semanticsLabel = semanticsLabelFor(
      context,
      phase: phase,
      issues: issues,
    );
    final label = labelFor(context, phase: phase, issues: issues);

    final chip = SizedBox(
      height: 40,
      child: Center(
        widthFactor: 1,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: isPending
                ? () => showSettingsIssuesDialog(context, issues: issues)
                : null,
            borderRadius: BorderRadius.circular(8),
            child: Semantics(
              // The chip is the single source of session state, so announce
              // changes to screen readers.
              liveRegion: true,
              button: isPending,
              label: semanticsLabel,
              excludeSemantics: true,
              child: Container(
                key: const Key('sessionStatusChip'),
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isRunning || isPausedLike || isPending)
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: foreground,
                        ),
                      )
                    else
                      Icon(Icons.check_rounded, size: 14, color: foreground),
                    if (!compact) ...[
                      const SizedBox(width: 6),
                      Text(
                        label,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: foreground,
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

    if (isPausedLike) {
      // Pause time lives only in the tooltip: the panel must not show a
      // second, always-visible pause readout.
      return _PauseDurationTooltip(
        contestTimer: context.read<ContestTimer>(),
        label: label,
        child: chip,
      );
    }
    if (!compact) return chip;
    return Tooltip(message: label, child: chip);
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

class _TimerBlock extends StatelessWidget {
  const new({required this.totalDuration});

  /// Frozen at start by [_SessionCard], so a settings edit cannot re-scale the
  /// remaining time mid-run.
  final Duration totalDuration;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return BlocBuilder<_TimerCubit, Duration>(
      builder: (context, elapsed) {
        final remaining = Duration(
          seconds: (totalDuration.inSeconds - elapsed.inSeconds).clamp(
            0,
            totalDuration.inSeconds,
          ),
        );

        final metaStyle = AppDataText.style(
          context,
          fontSize: 12,
          color: scheme.onSurfaceVariant,
        );

        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              flex: 3,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  formatDuration(elapsed),
                  maxLines: 1,
                  style: AppDataText.style(
                    context,
                    fontSize: 42,
                    height: 48 / 42,
                    letterSpacing: 2,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${l10n.elapsedLabel} ${formatDuration(elapsed)}',
                      key: const Key('timerElapsedLabel'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metaStyle,
                    ),
                    Text(
                      '${l10n.remainingLabel} ${formatDuration(remaining)}',
                      key: const Key('timerRemainingLabel'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metaStyle,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ProgressBlock extends StatelessWidget {
  const new({required this.totalDuration});

  final Duration totalDuration;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return BlocBuilder<_TimerCubit, Duration>(
      builder: (context, elapsed) {
        final totalSeconds = totalDuration.inSeconds;
        final progress = totalSeconds <= 0
            ? 0.0
            : (elapsed.inSeconds / totalSeconds).clamp(0.0, 1.0);
        final metaStyle = AppDataText.style(
          context,
          fontSize: 12,
          color: scheme.onSurfaceVariant,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(value: progress, minHeight: 6),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('0 ${l10n.durationUnit}', style: metaStyle),
                Text(
                  '${totalDuration.inMinutes} ${l10n.durationUnit}',
                  style: metaStyle,
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _SessionStatsBlock extends StatelessWidget {
  const new({required this.activeTarget});

  /// Opponent target of a live challenge; null for idle, ordinary and replay
  /// sessions so those layouts stay byte-for-byte unchanged.
  final ChallengeTarget? activeTarget;

  @override
  Widget build(BuildContext context) {
    final corrections = context
        .watch<QsoRecordListCubit>()
        .state
        .where((qso) => qso.corrections.isNotEmpty)
        .length;

    return BlocBuilder<_ScoreCubit, _ScoreData>(
      builder: (context, data) => _SessionStatsContent(
        activeTarget: activeTarget,
        corrections: corrections,
        score: data.verifiedScore,
        raw: data.rawScore,
      ),
    );
  }
}

class _SessionStatsContent extends StatelessWidget {
  const new({
    required this.activeTarget,
    required this.corrections,
    required this.score,
    required this.raw,
  });

  final ChallengeTarget? activeTarget;
  final int corrections;
  final ScoreData score;
  final ScoreData raw;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SessionScoreSummaryRow(
          activeTarget: activeTarget,
          corrections: corrections,
          score: score,
          raw: raw,
        ),
        if (activeTarget != null)
          _ChallengeLiveTargetRow(target: activeTarget!, score: score.score),
        _SessionMetricsRow(activeTarget: activeTarget, score: score),
      ],
    );
  }
}

/// Verified score and raw score with the corrections count, kept as one row
/// so the stats block stays one visual unit above the metrics area.
class _SessionScoreSummaryRow extends StatelessWidget {
  const new({
    required this.activeTarget,
    required this.corrections,
    required this.score,
    required this.raw,
  });

  final ChallengeTarget? activeTarget;
  final int corrections;
  final ScoreData score;
  final ScoreData raw;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final metaStyle = AppDataText.style(
      context,
      fontSize: 11,
      letterSpacing: 0.4,
      color: scheme.onSurfaceVariant,
    );
    final scoreNumberStyle = AppDataText.style(context, fontSize: 12.5);

    return Padding(
      padding: EdgeInsets.only(bottom: activeTarget != null ? 6 : 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(
                      Icons.emoji_events_outlined,
                      size: 12,
                      color: scheme.tertiary,
                    ),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(l10n.verifiedScoreLabel, style: metaStyle),
                      const SizedBox(width: 4),
                      Text(_formatNumber(score.score), style: scoreNumberStyle),
                      const SizedBox(width: 3),
                      Text(l10n.scoreUnit, style: metaStyle),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(l10n.rawScoreLabel, style: metaStyle),
                  const SizedBox(width: 4),
                  Text(_formatNumber(raw.score), style: scoreNumberStyle),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text('·', style: metaStyle),
                  ),
                  Text('$corrections', style: scoreNumberStyle),
                  const SizedBox(width: 3),
                  Text(l10n.correctionsLabel, style: metaStyle),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Rate plus QSO/multiplier metrics under the score line. The live speed
/// stream is subscribed here, so the rest of the stats block does not
/// rebuild on every speed tick.
class _SessionMetricsRow extends StatelessWidget {
  const new({required this.activeTarget, required this.score});

  final ChallengeTarget? activeTarget;
  final ScoreData score;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: EdgeInsets.only(top: activeTarget != null ? 8 : 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          const Expanded(child: _RateMetric()),
          const SizedBox(width: 14),
          Container(
            padding: const EdgeInsets.only(left: 14),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: scheme.outlineVariant)),
            ),
            child: _CountMetrics(score: score),
          ),
        ],
      ),
    );
  }
}

/// Live QSO rate readout; its own speed subscription keeps the score and
/// QSO/multiplier columns from rebuilding on every tick.
class _RateMetric extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.statRate.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppDataText.style(
            context,
            fontSize: 11,
            letterSpacing: 0.5,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        BlocBuilder<_QsoSpeedCubit, double?>(
          builder: (context, speed) => Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    speed == null ? '---' : speed.toStringAsFixed(1),
                    maxLines: 1,
                    style: AppDataText.style(
                      context,
                      fontSize: 30,
                      height: 38 / 30,
                    ),
                  ),
                ),
              ),
              if (speed != null)
                Padding(
                  padding: const EdgeInsets.only(left: 3),
                  child: Text(
                    l10n.rateSuffix,
                    style: AppDataText.style(
                      context,
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CountMetrics extends StatelessWidget {
  const new({required this.score});

  final ScoreData score;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _SideStat(label: l10n.statQsos, value: _formatNumber(score.count)),
        const SizedBox(height: 6),
        _SideStat(
          label: l10n.statMultiplier,
          value: _formatNumber(score.multiple),
        ),
      ],
    );
  }
}

/// One-line live opponent/target comparison for an active challenge.
///
/// It sits directly under the verified/raw score line and deliberately uses
/// the verified score, matching the post-session VS card exactly. No extra
/// stream is subscribed: the parent rebuilds on every score broadcast.
class _ChallengeLiveTargetRow extends StatelessWidget {
  const new({required this.target, required this.score});

  final ChallengeTarget target;
  final int score;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final delta = score - target.score;
    final name = target.challengerCallsign ?? l10n.challengeAnonymous;
    final style = AppDataText.style(context, fontSize: 11);
    final deltaColor = delta > 0
        ? context.semanticColors.onSuccessContainer
        : delta == 0
        ? scheme.primary
        : scheme.onSurfaceVariant;

    return Container(
      key: const Key('challengeLiveTargetRow'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: scheme.tertiary.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Icon(Icons.emoji_events_outlined, size: 12, color: scheme.tertiary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              l10n.challengeVsTarget(name, target.score),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            challengeDeltaLabel(l10n, delta),
            maxLines: 1,
            style: style.copyWith(color: deltaColor),
          ),
        ],
      ),
    );
  }
}

class _SideStat extends StatelessWidget {
  const new({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 104),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppDataText.style(
              context,
              fontSize: 10.5,
              letterSpacing: 0.4,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            value,
            maxLines: 1,
            style: AppDataText.style(context, fontSize: 17, height: 22 / 17),
          ),
        ],
      ),
    );
  }
}

/// Readiness is computed once per settings revision by [_SessionCard] and
/// shared by the status chip and the start button, so clicking start always
/// explains the same set of blockers the chip is showing.
class _RunSection extends StatelessWidget {
  const new({
    required this.phase,
    required this.issues,
    required this.hasPendingReplay,
    required this.hasPendingChallenge,
  });

  final ContestSessionPhase phase;
  final List<SettingsIssue> issues;
  final bool hasPendingReplay;
  final bool hasPendingChallenge;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('runSection'),
      children: [
        // The resume strip replaces the primary button: the countdown and the
        // skip action are the only things the operator can do in that window.
        if (phase == ContestSessionPhase.resuming)
          const _ResumeStrip()
        else
          _RunButton(
            phase: phase,
            issues: issues,
            hasPendingReplay: hasPendingReplay,
            hasPendingChallenge: hasPendingChallenge,
          ),
        if (phase != ContestSessionPhase.idle) ...[
          const SizedBox(height: 8),
          _EndButton(isPaused: phase != ContestSessionPhase.running),
        ],
        const SizedBox(height: 8),
        _RunNote(phase: phase),
      ],
    );
  }
}

class _RunButton extends StatefulWidget {
  const new({
    required this.phase,
    required this.issues,
    required this.hasPendingReplay,
    required this.hasPendingChallenge,
  });

  final ContestSessionPhase phase;
  final List<SettingsIssue> issues;
  final bool hasPendingReplay;
  final bool hasPendingChallenge;

  @override
  State<_RunButton> createState() => _RunButtonState();
}

class _RunButtonState extends State<_RunButton> {
  /// Blocks a second start while the pre-flight dialog or `startContest()` is
  /// in flight, so a double click cannot start two sessions (design §5 E1).
  bool _busy = false;

  Future<void> _onPressed() async {
    final manager = context.read<ContestManager>();
    switch (widget.phase) {
      case ContestSessionPhase.running:
        manager.pauseContest();
        return;
      case ContestSessionPhase.paused:
        manager.beginResume();
        return;
      case ContestSessionPhase.resuming:
        return;
      case ContestSessionPhase.idle:
        break;
    }
    if (widget.issues.isNotEmpty) {
      unawaited(showSettingsIssuesDialog(context, issues: widget.issues));
      return;
    }

    setState(() => _busy = true);

    // Desktop pre-flight: block on a mute, a missing device or an engine that
    // never started (design §5 E1). The browser has no endpoint to read.
    final proceed = await confirmRunAudioPreflight(context);
    if (!mounted) return;

    final l10n = AppLocalizations.of(context);

    // The browser needs the click that starts the run to unlock audio. The key
    // guard keeps F1–F12, Space and Tab away from the browser's own handling
    // while the session is running.
    if (proceed && PlatformCapabilities.supportsImmersiveInput) {
      installTrainingKeyGuard();
    }
    final audioReady = await ensureAudioInitialized();
    if (!mounted) return;

    if (!audioReady) {
      toastification.show(
        title: Text(l10n.audioUnavailable),
        autoCloseDuration: const Duration(seconds: 6),
        type: ToastificationType.warning,
        style: ToastificationStyle.fillColored,
      );
    } else {
      // The engine just unlocked: upload the standby floor now so the run start
      // only has to call play() (design §3.3.3).
      manager.audioPlayer.preArmPreparedNoiseBed();
    }

    final result = proceed ? await manager.startContest() : null;
    if (!mounted) return;
    setState(() => _busy = false);
    if (result == null) return;

    // An abandoned replay started a fresh session instead; say so explicitly
    // rather than silently changing what RUN did.
    if (result.started && result.abortedReason != null) {
      _showAbortedToast(l10n, result);
    }
  }

  void _showAbortedToast(AppLocalizations l10n, RunStartResult result) {
    final name = result.replayContestName ?? '—';
    toastification.show(
      title: Text(
        result.abortedReason == ReplayAbortReason.challengeInvalid
            ? l10n.challengeAbortedToast(name)
            : l10n.replayAbortedToast(name),
      ),
      autoCloseDuration: const Duration(seconds: 3),
      type: ToastificationType.warning,
      style: ToastificationStyle.fillColored,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final phase = widget.phase;

    final label = switch (phase) {
      ContestSessionPhase.idle =>
        widget.hasPendingChallenge
            ? l10n.startChallenge
            : widget.hasPendingReplay
            ? l10n.startReplay
            : l10n.startTraining,
      ContestSessionPhase.running => l10n.pauseTraining,
      ContestSessionPhase.paused ||
      ContestSessionPhase.resuming => l10n.resumeTraining,
    };

    return SizedBox(
      width: double.infinity,
      height: 52,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: Theme.of(context).textTheme.labelLarge
              ?.copyWith(fontSize: 15, letterSpacing: 0.5),
        ),
        onPressed: _busy ? null : _onPressed,
        icon: Icon(
          phase == ContestSessionPhase.running
              ? Icons.pause_rounded
              : Icons.play_arrow,
          size: 20,
        ),
        label: Text(label),
      ),
    );
  }
}

/// "End this session" is always available once a run exists, including while
/// paused. Ending always discards the remaining run, so both states ask first
/// through the same dialog; only the body copy differs.
class _EndButton extends StatelessWidget {
  const new({required this.isPaused});

  final bool isPaused;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return SizedBox(
      width: double.infinity,
      height: 40,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: scheme.error,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: Theme.of(context).textTheme.labelLarge
              ?.copyWith(fontWeight: FontWeight.w500, letterSpacing: 0.1),
        ),
        onPressed: () async {
          final manager = context.read<ContestManager>();
          final count = context.read<QsoRecordListCubit>().state.length;
          final body = isPaused
              ? l10n.endPausedBody(count)
              : l10n.endRunningBody;
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              backgroundColor: scheme.surfaceContainerHigh,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
              ),
              icon: Icon(
                Icons.warning_amber_rounded,
                color: scheme.error,
                size: 28,
              ),
              title: Text(l10n.endPausedTitle),
              content: Text(body),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  ),
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: Text(l10n.endPausedConfirm),
                ),
              ],
            ),
          );
          if (confirmed == true) {
            manager.stopContest();
          }
        },
        icon: const Icon(Icons.close_rounded, size: 16),
        label: Text(l10n.endSession),
      ),
    );
  }
}

/// 3-2-1 resume window. Replaces the primary button, announces the countdown,
/// and can be skipped to resume immediately.
///
/// A single row keeps the strip shorter than the two-line variant it used to
/// have: the hint moves to the tooltip and the semantics hint instead of
/// occupying a second line, so the session body never has to scroll while the
/// countdown runs.
class _ResumeStrip extends StatefulWidget {
  const new();

  @override
  State<_ResumeStrip> createState() => _ResumeStripState();
}

class _ResumeStripState extends State<_ResumeStrip> {
  static const _startSeconds = 3;

  int _seconds = _startSeconds;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_seconds <= 1) {
        timer.cancel();
        _ticker = null;
        _complete();
        return;
      }
      if (!mounted) return;
      setState(() => _seconds -= 1);
    });
  }

  void _complete() {
    if (!mounted) return;
    context.read<ContestManager>().completeResume();
  }

  void _skip() {
    _ticker?.cancel();
    _ticker = null;
    _complete();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final foreground = scheme.onTertiaryContainer;

    final countdown = Tooltip(
      message: l10n.resumeHint,
      child: Semantics(
        hint: l10n.resumeHint,
        child: Text(
          l10n.resumeCountdown(_seconds),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(fontWeight: FontWeight.w600, color: foreground),
        ),
      ),
    );

    final row = Row(
      children: [
        Text(
          '$_seconds',
          style: AppDataText.style(
            context,
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: foreground,
            height: 28 / 26,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(child: countdown),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: foreground,
            padding: const EdgeInsets.symmetric(horizontal: 2),
            minimumSize: const Size(0, 28),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.underline,
            ),
          ),
          onPressed: _skip,
          child: Text(l10n.resumeSkip),
        ),
      ],
    );

    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: const Key('resumeStrip'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.tertiaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: row,
      ),
    );
  }
}

class _RunNote extends StatelessWidget {
  const new({required this.phase});

  final ContestSessionPhase phase;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    final note = switch (phase) {
      ContestSessionPhase.idle => l10n.sessionIdleNote,
      ContestSessionPhase.running => l10n.sessionRunningNote,
      ContestSessionPhase.paused ||
      ContestSessionPhase.resuming => l10n.sessionPausedNote,
    };

    return Text(
      note,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall,
    );
  }
}

class _ScoreData {
  const new({required this.rawScore, required this.verifiedScore});

  final ScoreData rawScore;
  final ScoreData verifiedScore;

  _ScoreData copyWith({ScoreData? rawScore, ScoreData? verifiedScore}) {
    return _ScoreData(
      rawScore: rawScore ?? this.rawScore,
      verifiedScore: verifiedScore ?? this.verifiedScore,
    );
  }
}

class _ScoreCubit extends Cubit<_ScoreData> {
  new({required BuildContext context})
    : super(
        _ScoreData(
          rawScore: ScoreData.initial(),
          verifiedScore: ScoreData.initial(),
        ),
      ) {
    final contestManager = context.read<ContestManager>();
    _runSubscription = contestManager.contestRunIdStream.listen((_) {
      _unsubscribeScoreUpdate();
      emit(
        _ScoreData(
          rawScore: ScoreData.initial(),
          verifiedScore: ScoreData.initial(),
        ),
      );

      final contestRunningManager = contestManager.contestRunningManager;

      if (contestRunningManager == null) {
        return;
      }

      _subscribeScoreUpdate(contestRunningManager.scoreManager);
    });
  }

  StreamSubscription<ScoreData>? _rawScoreDataSubscription;
  StreamSubscription<ScoreData>? _verifiedScoreDataSubscription;
  ScoreManager? _subscribedScoreManager;
  late final StreamSubscription<String> _runSubscription;

  void _subscribeScoreUpdate(ScoreManager scoreManager) {
    if (identical(_subscribedScoreManager, scoreManager)) {
      return;
    }
    _unsubscribeScoreUpdate();
    _subscribedScoreManager = scoreManager;

    _rawScoreDataSubscription = scoreManager.rawScoreDataStream.stream.listen((
      scoreData,
    ) {
      emit(state.copyWith(rawScore: scoreData));
    });

    _verifiedScoreDataSubscription = scoreManager.verifiedScoreDataStream.stream
        .listen((scoreData) {
          emit(state.copyWith(verifiedScore: scoreData));
        });
  }

  void _unsubscribeScoreUpdate() {
    unawaited(_rawScoreDataSubscription?.cancel());
    unawaited(_verifiedScoreDataSubscription?.cancel());
    _rawScoreDataSubscription = null;
    _verifiedScoreDataSubscription = null;
    _subscribedScoreManager = null;
  }

  @override
  Future<void> close() {
    unawaited(_runSubscription.cancel());
    _unsubscribeScoreUpdate();
    return super.close();
  }
}

class _TimerCubit extends Cubit<Duration> {
  new({required ContestTimer contestTimer}) : super(Duration.zero) {
    _subscription = contestTimer.elapseTimeStream.listen(emit);
  }

  late final StreamSubscription<Duration> _subscription;

  @override
  Future<void> close() {
    unawaited(_subscription.cancel());
    return super.close();
  }
}

class _QsoSpeedCubit extends Cubit<double?> {
  new({required this._contestTimer, required this._contestManager})
    : super(null) {
    _subscription = _contestTimer.elapseTimeStream.listen(_updateQsoSpeed);
  }

  final ContestTimer _contestTimer;
  final ContestManager _contestManager;
  late final StreamSubscription<Duration> _subscription;

  Future<void> _updateQsoSpeed(Duration elapseTime) async {
    final totalSeconds = elapseTime.inSeconds;

    if (totalSeconds == 0) {
      emit(null);
      return;
    }

    final qsoTimes = await _contestManager.recentCurrentRunQsoTimes();
    final qsoCount = qsoTimes.length;
    if (qsoCount == 0) {
      emit(null);
      return;
    }
    // The first contacts use elapsed practice time. Once five intervals exist,
    // display a rolling five-QSO rate rather than a diluted session rate.
    final measuredSeconds = qsoCount >= 6
        ? qsoTimes.last - qsoTimes.first
        : totalSeconds;
    if (measuredSeconds <= 0) return;
    final measuredQsos = qsoCount >= 6 ? 5 : qsoCount;
    final qsoSpeed = measuredQsos / measuredSeconds * 3600;

    emit(qsoSpeed);
  }

  @override
  Future<void> close() {
    unawaited(_subscription.cancel());
    return super.close();
  }
}

class _RunBtnCubit extends Cubit<ContestSessionPhase> {
  new({required ContestManager contestManager})
    : super(contestManager.sessionPhase) {
    _subscription = contestManager.sessionPhaseStream.listen((phase) {
      emit(phase);
      if (phase == ContestSessionPhase.idle) {
        removeTrainingKeyGuard();
      }
    });
  }

  late final StreamSubscription<ContestSessionPhase> _subscription;

  @override
  Future<void> close() {
    unawaited(_subscription.cancel());
    return super.close();
  }
}

String _formatNumber(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(digits[index]);
  }
  return value < 0 ? '-$buffer' : buffer.toString();
}
