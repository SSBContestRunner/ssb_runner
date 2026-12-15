import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/ui/main_page/challenge_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/challenge_display_info.dart';
import 'package:ssb_runner/ui/main_page/replay_armed_banner.dart';

/// True while a contest run is live; the settings pages stay read-only then.
bool isSettingsLockedByRun(WidgetRef ref) =>
    ref.watch(isContestRunningProvider);

/// Read-only view of the challenge that is driving a live session, or null
/// when the drawer is showing standby settings.
ChallengeDisplayInfo? activeChallengeInfo(WidgetRef ref) {
  if (!ref.read(isContestRunningProvider)) return null;
  final run = ref.read(contestManagerProvider).activeRun;
  if (run == null || run.challengeTarget == null) return null;
  return ChallengeDisplayInfo.fromActiveRun(run);
}

/// Banners above the contest page: an armed replay stays visible even when a
/// challenge is driving the run.
List<Widget> contestArmedBanners({
  required PendingReplay? pendingReplay,
  required PendingChallenge? pendingChallenge,
  required ChallengeDisplayInfo? activeChallenge,
}) {
  final replay = pendingReplay;
  final challenge = activeChallenge;
  final pending = pendingChallenge;
  return [
    if (replay != null) ...[
      ReplayArmedBanner(pending: replay, showLockHint: true),
      const SizedBox(height: 16),
    ],
    if (challenge != null) ...[
      ChallengeArmedBanner(info: challenge),
      const SizedBox(height: 16),
    ] else if (pending != null) ...[
      ChallengeArmedBanner(pending: pending, showLockHint: true),
      const SizedBox(height: 16),
    ],
  ];
}

/// Banners above the training page: a live challenge replaces the armed
/// snapshot instead of stacking on top of it.
List<Widget> trainingArmedBanners({
  required PendingReplay? pendingReplay,
  required PendingChallenge? pendingChallenge,
  required ChallengeDisplayInfo? activeChallenge,
}) {
  final challenge = activeChallenge;
  final replay = pendingReplay;
  final pending = pendingChallenge;
  return [
    if (challenge != null) ...[
      ChallengeArmedBanner(info: challenge),
      const SizedBox(height: 16),
    ] else ...[
      if (replay != null) ...[
        ReplayArmedBanner(pending: replay, showLockHint: true),
        const SizedBox(height: 16),
      ],
      if (pending != null) ...[
        ChallengeArmedBanner(pending: pending, showLockHint: true),
        const SizedBox(height: 16),
      ],
    ],
  ];
}
