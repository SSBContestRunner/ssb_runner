import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/audio/audio_bootstrap.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/input/immersive_input.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_widgets.dart';
import 'package:ssb_runner/ui/main_page/session/session_card_view.dart';
import 'package:ssb_runner/ui/main_page/settings_issues_dialog.dart';
import 'package:toastification/toastification.dart';

/// Primary session action: start, pause, resume or open the blocker list.
class SessionRunButton extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.status,
    required this.hasPendingReplay,
    required this.hasPendingChallenge,
  });

  final SessionStatus status;
  final bool hasPendingReplay;
  final bool hasPendingChallenge;

  @override
  ConsumerState<SessionRunButton> createState() => _SessionRunButtonState();
}

class _SessionRunButtonState extends ConsumerState<SessionRunButton> {
  /// Blocks a second start while the pre-flight dialog or `startContest()` is
  /// in flight, so a double click cannot start two sessions (design §5 E1).
  bool _busy = false;

  Future<void> _onPressed() async {
    if (_handlePhaseAction()) return;
    final issues = widget.status.issues;
    if (issues.isNotEmpty) {
      unawaited(showSettingsIssuesDialog(context, issues: issues));
      return;
    }

    setState(() => _busy = true);

    // Desktop pre-flight: block on a mute, a missing device or an engine that
    // never started (design §5 E1). The browser has no endpoint to read.
    final proceed = await confirmRunAudioPreflight(context, ref);
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    final audioReady = await _prepareAudioEngine(proceed: proceed);
    if (!mounted) return;

    if (audioReady) {
      // The engine just unlocked: upload the standby floor now so the run start
      // only has to call play() (design §3.3.3).
      ref.read(contestManagerProvider).audioPlayer.preArmPreparedNoiseBed();
    } else {
      _showAudioUnavailableToast(l10n);
    }

    await _startAndReport(l10n, proceed: proceed);
  }

  /// Pause, resume and the guarded resuming window are fully handled here.
  bool _handlePhaseAction() {
    final manager = ref.read(contestManagerProvider);
    final phase = widget.status.phase;
    if (phase == ContestSessionPhase.running) {
      manager.pauseContest();
      return true;
    }
    if (phase == ContestSessionPhase.paused) {
      manager.beginResume();
      return true;
    }
    return phase == ContestSessionPhase.resuming ||
        phase == ContestSessionPhase.settling;
  }

  /// Unlocks the browser key guard and makes sure the audio engine is up.
  Future<bool> _prepareAudioEngine({required bool proceed}) {
    // The browser needs the click that starts the run to unlock audio. The key
    // guard keeps F1–F12, Space and Tab away from the browser's own handling
    // while the session is running.
    if (proceed && PlatformCapabilities.supportsImmersiveInput) {
      installTrainingKeyGuard();
    }
    return ensureAudioInitialized();
  }

  Future<void> _startAndReport(
    AppLocalizations l10n, {
    required bool proceed,
  }) async {
    final manager = ref.read(contestManagerProvider);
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

  void _showAudioUnavailableToast(AppLocalizations l10n) {
    toastification.show(
      title: Text(l10n.audioUnavailable),
      autoCloseDuration: const Duration(seconds: 6),
      type: ToastificationType.warning,
      style: ToastificationStyle.fillColored,
    );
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
    final phase = widget.status.phase;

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
        label: Text(_buttonLabel(l10n)),
      ),
    );
  }

  String _buttonLabel(AppLocalizations l10n) => switch (widget.status.phase) {
    ContestSessionPhase.idle =>
      widget.hasPendingChallenge
          ? l10n.startChallenge
          : widget.hasPendingReplay
          ? l10n.startReplay
          : l10n.startTraining,
    ContestSessionPhase.running => l10n.pauseTraining,
    ContestSessionPhase.paused ||
    ContestSessionPhase.resuming => l10n.resumeTraining,
    ContestSessionPhase.settling => l10n.sessionStatusSettling,
  };
}
