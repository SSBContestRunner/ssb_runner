import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/platform/exit/exit_flow.dart';
import 'package:ssb_runner/platform/single_instance/single_instance.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_input.dart';
import 'package:ssb_runner/ui/main_page/share_protocol_preview.dart';
import 'package:toastification/toastification.dart';

/// Bridges the main page to the browser single-instance coordinator.
///
/// The coordinator publishes what a waiting tab reads before offering a
/// takeover (docs/design/web_single_instance_design.md §4.2); the page only
/// starts it once, after the first frame.
class MainPageSingleInstance {
  const new({
    required this.ref,
    required this.onHandover,
    required this.installer,
    required this.isMounted,
  });

  final WidgetRef ref;

  /// Stops the page so a waiting tab can take over; null when there is none.
  final AsyncAction? onHandover;

  /// Registers the callbacks with the browser coordinator.
  final SingleInstanceInstaller installer;

  /// Guards the takeover against a page that is already being disposed.
  final bool Function() isMounted;

  /// Registers the coordinator callbacks and publishes the idle state.
  void start() {
    final handover = onHandover;
    if (handover != null) {
      installer(
        shutdown: () => _shutdownForHandover(handover),
        offerChallenge: offerChallenge,
      );
    }
    ref.read(singleInstanceStateTrackerProvider).markIdle();
  }

  /// Publishes the phase a waiting tab uses to decide about a takeover.
  void trackSessionPhase(ContestSessionPhase phase) {
    final tracker = ref.read(singleInstanceStateTrackerProvider);
    switch (phase) {
      case ContestSessionPhase.running:
        tracker.markTraining();
      case ContestSessionPhase.paused ||
          ContestSessionPhase.resuming ||
          ContestSessionPhase.settling:
        tracker.markPaused();
      case ContestSessionPhase.idle:
        // The event log and the review are written after the phase changes.
        tracker.markRunEnded();
    }
  }

  /// Marks the instance as owning a saved session review.
  void trackReviewSaved() {
    ref.read(singleInstanceStateTrackerProvider).markReviewSaved();
  }

  /// Arms a challenge another tab forwarded to this one.
  ///
  /// A run or an already armed challenge is never replaced from another tab;
  /// the waiting page keeps its link and can retry once this page is idle.
  bool offerChallenge(String rawPayload) {
    final payload = SharePayload.tryExtract(rawPayload);
    if (payload == null) {
      final preview = ShareProtocolInputReader.readText(rawPayload);
      if (!preview.readable) return false;
      // Phase 2 only previews new and history messages; forwarding never
      // arms or replaces a pending challenge.
      ref.read(shareProtocolPreviewProvider.notifier).preview = preview;
      toastification.show(
        title: Text(AppL10n.current.shareWebChallengeLoaded),
        autoCloseDuration: const Duration(seconds: 6),
        type: ToastificationType.info,
        style: ToastificationStyle.fillColored,
      );
      return true;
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

  /// Runs the page shutdown after the waiting tab queued its lock request.
  ///
  /// The takeover request was accepted while this page was idle, but the user
  /// can start a run before the handover completes. In that case the cleanup
  /// must not run: throwing cancels the handover and this page keeps the lock
  /// and its session (design §4.2).
  Future<void> _shutdownForHandover(AsyncAction handover) async {
    if (!isMounted() ||
        ref.read(contestManagerProvider).sessionPhase !=
            ContestSessionPhase.idle) {
      throw StateError('a session started during the handover');
    }
    await handover();
  }
}
