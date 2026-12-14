import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/exit/exit_flow.dart';
import 'package:ssb_runner/platform/single_instance/single_instance.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/settings/first_launch_setup.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/ui/main_page/app_topbar.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_widgets.dart';
import 'package:ssb_runner/ui/main_page/first_launch_setup_dialog.dart';
import 'package:ssb_runner/ui/main_page/qso_console.dart';
import 'package:ssb_runner/ui/main_page/qso_log_panel.dart';
import 'package:ssb_runner/ui/main_page/rules_card.dart';
import 'package:ssb_runner/ui/main_page/session_panel.dart';
import 'package:ssb_runner/ui/main_page/training_review_overlay.dart';
import 'package:ssb_runner/ui/main_page/voice_warm_up_chip.dart';
import 'package:toastification/toastification.dart';

class MainPage extends ConsumerStatefulWidget {
  const new({
    super.key,
    this.enableFirstLaunchPrompt = false,
    this.onHandover,
    this.installSingleInstance = installSingleInstanceHandlers,
  });

  /// Opens the first-launch setup dialog when the saved configuration is
  /// incomplete. Defaults to off so layout tests and embedded uses stay
  /// untouched; the main app opts in explicitly.
  final bool enableFirstLaunchPrompt;

  /// Stops the page so a waiting tab can take over the single instance.
  ///
  /// Null on native builds and in widget tests: the web coordinator is only
  /// installed when the surrounding app can actually release the instance.
  final AsyncAction? onHandover;

  /// Registers the callbacks with the browser coordinator. The production
  /// value is a no-op outside the browser build; tests observe it instead.
  final SingleInstanceInstaller installSingleInstance;

  @override
  ConsumerState<MainPage> createState() => _MainPageState();
}

class _MainPageState extends ConsumerState<MainPage> {
  /// Guards against re-opening the prompt within one page lifetime.
  bool _firstLaunchPrompted = false;

  /// Guards the one-shot coordinator wiring below the first frame.
  bool _singleInstanceStarted = false;

  @override
  void initState() {
    super.initState();
    // The console reads the F1–F12 table during the first build, so a repaired
    // configuration is queued before this callback runs. Consuming the flag
    // here keeps the notice to a single SnackBar per repair.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _startSingleInstance();

      final settings = ref.read(appSettingsProvider);
      if (settings.takeFunctionKeyRepairNotice()) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context).functionKeysAutoRepaired,
            ),
          ),
        );
      }

      if (!widget.enableFirstLaunchPrompt || _firstLaunchPrompted) return;
      if (!shouldShowFirstLaunchSetup(settings)) return;
      _firstLaunchPrompted = true;
      unawaited(showFirstLaunchSetupDialog(context, settings: settings));
    });
  }

  /// Publishes the state a waiting tab reads before offering a takeover
  /// (docs/design/web_single_instance_design.md §4.2).
  void _startSingleInstance() {
    if (_singleInstanceStarted) return;
    _singleInstanceStarted = true;

    final handover = widget.onHandover;
    if (handover != null) {
      widget.installSingleInstance(
        shutdown: () => _shutdownForHandover(handover),
        offerChallenge: _offerChallenge,
      );
    }
    ref.read(singleInstanceStateTrackerProvider).markIdle();
  }

  /// Runs the page shutdown after the waiting tab queued its lock request.
  ///
  /// The takeover request was accepted while this page was idle, but the user
  /// can start a run before the handover completes. In that case the cleanup
  /// must not run: throwing cancels the handover and this page keeps the lock
  /// and its session (design §4.2).
  Future<void> _shutdownForHandover(AsyncAction handover) async {
    if (!mounted ||
        ref.read(contestManagerProvider).sessionPhase !=
            ContestSessionPhase.idle) {
      throw StateError('a session started during the handover');
    }
    await handover();
  }

  /// Arms a challenge another tab forwarded to this one.
  ///
  /// A run or an already armed challenge is never replaced from another tab;
  /// the waiting page keeps its link and can retry once this page is idle.
  bool _offerChallenge(String rawPayload) {
    final payload = SharePayload.tryExtract(rawPayload);
    if (payload == null) {
      return false;
    }
    final settings = ref.read(appSettingsProvider);
    final manager = ref.read(contestManagerProvider);
    if (manager.isContestRunning || settings.pendingChallenge != null) {
      return false;
    }

    settings.armChallenge(PendingChallenge.fromPayload(payload));
    toastification.show(
      title: Text(AppL10n.current.shareWebChallengeLoaded),
      autoCloseDuration: const Duration(seconds: 6),
      type: ToastificationType.info,
      style: ToastificationStyle.fillColored,
    );
    return true;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionPhaseProvider, (previous, phase) {
      final tracker = ref.read(singleInstanceStateTrackerProvider);
      switch (phase) {
        case ContestSessionPhase.running:
          tracker.markTraining();
        case ContestSessionPhase.paused:
        case ContestSessionPhase.resuming:
          tracker.markPaused();
        case ContestSessionPhase.idle:
          // The event log and the review are written after the phase changes.
          tracker.markRunEnded();
      }
    });
    ref.listen(sessionReviewProvider, (previous, review) {
      if (review != null) {
        ref.read(singleInstanceStateTrackerProvider).markReviewSaved();
      }
    });

    return _HiddenPauseGuard(
      child: Stack(
        children: [
          const Column(
            children: [
              AppTopbar(),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: _ConsoleGrid(),
                ),
              ),
            ],
          ),
          const TrainingReviewOverlay(),
          const VoiceWarmUpChip(),
          buildAudioAlertToaster(),
        ],
      ),
    );
  }
}

/// A browser tab can be hidden or frozen at any time, and Flutter stops
/// delivering timers and audio callbacks. The run is paused instead of
/// pretending it kept going; resuming is an explicit action.
class _HiddenPauseGuard extends ConsumerStatefulWidget {
  const new({required this.child});

  final Widget child;

  @override
  ConsumerState<_HiddenPauseGuard> createState() => _HiddenPauseGuardState();
}

class _HiddenPauseGuardState extends ConsumerState<_HiddenPauseGuard> {
  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onHide: _pause, onPause: _pause);
  }

  void _pause() {
    if (!PlatformCapabilities.pausesWhenHidden || !mounted) {
      return;
    }
    ref.read(contestManagerProvider).pauseContest(reason: 'hidden');
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ConsoleGrid extends StatelessWidget {
  const new();

  /// Narrowest console width that keeps every fixed column readable.
  ///
  /// Below it the page scrolls horizontally instead of shrinking the log into
  /// an unreadable column; the browser window is not under our control the way
  /// the desktop minimum window size is.
  static const double minWidth = 1000;

  @override
  Widget build(BuildContext context) {
    final windowWidth = MediaQuery.sizeOf(context).width;
    final needsHorizontalScroll = windowWidth < minWidth;

    // Both width tiers must keep the exact same widget hierarchy: swapping the
    // root type at the threshold would unmount QsoConsole, SessionPanel and the
    // log, discarding input drafts, focus and scroll positions, and forcing a
    // re-subscription to the console streams.
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: needsHorizontalScroll
              ? null
              : const NeverScrollableScrollPhysics(),
          child: SizedBox(
            width: needsHorizontalScroll ? minWidth : constraints.maxWidth,
            height: constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : null,
            child: _buildGrid(
              context,
              needsHorizontalScroll ? minWidth : windowWidth,
            ),
          ),
        );
      },
    );
  }

  Widget _buildGrid(BuildContext context, double windowWidth) {
    // The session card owns the fixed track on the right; the log column on
    // the left is Expanded and takes whatever is left. At the 1024 minimum,
    // the English timer labels need a 362dp card (113.4dp for
    // "Remaining 00:00:00" plus 12dp slack in its 2/5 share of the row), so
    // 372 keeps the label intact and shortens the log column instead. The
    // wider tiers grow the card just enough to stay comfortable.
    final sideWidth = windowWidth <= 1060
        ? 372.0
        : windowWidth <= 1180
        ? 384.0
        : 396.0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Expanded(
          child: Column(
            children: [
              Expanded(child: QsoLogPanel()),
              SizedBox(height: 12),
              QsoConsole(),
            ],
          ),
        ),
        const SizedBox(width: 14),
        SizedBox(
          width: sideWidth,
          child: const Column(
            children: [
              Expanded(child: SessionPanel()),
              SizedBox(height: 12),
              RulesCard(),
            ],
          ),
        ),
      ],
    );
  }
}
