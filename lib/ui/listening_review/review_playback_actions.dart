import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:toastification/toastification.dart';

/// Plays one record through the shared player after the idle guard.
void playReviewRecord(
  BuildContext context,
  WidgetRef ref,
  ({
    String runId,
    QsoResult row,
    ReplayContent content,
    String? contestId,
    bool blind,
    bool forceRestart,
  })
  request,
) {
  if (ref.read(sessionPhaseProvider) != ContestSessionPhase.idle ||
      ref.read(contestManagerProvider).isContestRunning) {
    final l10n = AppLocalizations.of(context);
    toastification.show(
      title: Text(l10n.listeningReviewUnavailable),
      type: ToastificationType.warning,
      style: ToastificationStyle.fillColored,
      autoCloseDuration: const Duration(seconds: 3),
    );
    return;
  }
  final target = QsoVoiceReplayTarget(
    key: QsoVoiceReplayKey(
      runId: request.runId,
      qsoId: request.row.id,
      content: request.content,
      call: request.row.correctCall,
    ),
    row: request.row,
    contestId: request.contestId,
    blind: request.blind,
  );
  ref
      .read(qsoVoiceReplayProvider.notifier)
      .playReview(target, forceRestart: request.forceRestart);
}

/// Confirmed DB mark overlaid with optimistic pending writes.
bool effectiveMarked(WidgetRef ref, QsoResult row) {
  final state = ref.watch(qsoMarkOverlayProvider);
  final key = QsoMarkKey(runId: row.runId, qsoId: row.id);
  return state[key] ?? row.isMarked;
}
