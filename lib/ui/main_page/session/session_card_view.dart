import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/ui/main_page/challenge_display_info.dart';

/// Replay and challenge arming state of the session card.
class SessionArming {
  const new({this.pendingReplay, this.pendingChallenge, this.activeChallenge});

  final PendingReplay? pendingReplay;
  final PendingChallenge? pendingChallenge;
  final ChallengeDisplayInfo? activeChallenge;

  /// The challenge the header must describe: a live one wins over an armed
  /// snapshot.
  ChallengeDisplayInfo? get displayChallenge =>
      activeChallenge ??
      (pendingChallenge == null
          ? null
          : ChallengeDisplayInfo.fromPending(pendingChallenge!));
}

/// Session state shared by the status chip and the start button, so both always
/// describe the same set of blockers.
class SessionStatus {
  const new({required this.phase, required this.issues});

  final ContestSessionPhase phase;
  final List<SettingsIssue> issues;
}

/// Derived read-only display view for the session card.
class SessionCardView {
  const new({
    required this.status,
    required this.arming,
    required this.contestName,
    required this.totalDuration,
  });

  /// Reads every provider the card needs exactly once.
  factory derive({required WidgetRef ref, required ContestSessionPhase phase}) {
    final isActive = phase != ContestSessionPhase.idle;
    final snapshot = ref.watch(settingsStateProvider);

    // Readiness is computed once and shared by the status chip and the start
    // button. Active sessions (including paused ones) do not re-evaluate
    // settings: editing them mid-run must not disturb the chip.
    final status = SessionStatus(
      phase: phase,
      issues: isActive
          ? const <SettingsIssue>[]
          : ref.watch(settingsReadinessProvider),
    );

    // The armed snapshot only labels the idle start button. Once the run
    // exists, its frozen metadata is the single display source.
    final activeRun = isActive
        ? ref.read(contestManagerProvider).activeRun
        : null;
    final arming = SessionArming(
      pendingReplay: isActive ? null : snapshot.pendingReplay,
      pendingChallenge: isActive ? null : snapshot.pendingChallenge,
      activeChallenge: activeRun != null && activeRun.challengeTarget != null
          ? ChallengeDisplayInfo.fromActiveRun(activeRun)
          : null,
    );

    return SessionCardView(
      status: status,
      arming: arming,
      contestName: ref.watch(effectiveContestProvider).name,
      // A paused or finished run keeps its frozen duration: the live setting
      // must not re-scale the timer or the progress bar.
      totalDuration: ref.watch(sessionTotalDurationProvider),
    );
  }

  final SessionStatus status;
  final SessionArming arming;
  final String contestName;
  final Duration totalDuration;
}
