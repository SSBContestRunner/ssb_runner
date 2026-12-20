import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/listening_review/qso_replay_plan.dart';
import 'package:toastification/toastification.dart';

String formatPracticeRunTime(
  BuildContext context,
  PracticeRunSchedule schedule,
  AppLocalizations l10n,
) {
  final started = schedule.startedAtUtc;
  if (started == null) return l10n.historyUnknownTime;
  final local = started.toLocal();
  final loc = MaterialLocalizations.of(context);
  final date = loc.formatCompactDate(local);
  final time = loc.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: true,
  );
  final text = '$date $time';
  return schedule.startedAtEstimated ? l10n.historyApproxTime(text) : text;
}

String practiceRunContestName(
  AppLocalizations l10n,
  PracticeRunContest contest,
) {
  final id = contest.contestId;
  if (id == null) return l10n.historyUnknownContest;
  final definition = ContestRegistry.byIdOrNull(
    ContestRegistry.canonicalId(id),
  );
  return definition?.name ?? contest.displayName;
}

String practiceRunModeName(AppLocalizations l10n, String? modeId) {
  if (modeId == null || modeId.isEmpty) return l10n.historyUnknownValue;
  final known = switch (modeId) {
    'run' || 'search-and-pounce' || 'pileup' => true,
    _ => false,
  };
  return known ? l10n.trainingModeLabelById(modeId) : l10n.historyUnknownValue;
}

String practiceRunDifficultyName(
  AppLocalizations l10n,
  String? difficultyId, {
  DifficultySnapshot? snapshot,
}) {
  if (difficultyId == null || difficultyId.isEmpty) {
    return l10n.historyUnknownValue;
  }
  final known = switch (difficultyId) {
    'beginner' || 'standard' || 'advanced' || 'custom' => true,
    _ => false,
  };
  return known
      ? l10n.difficultyNameById(difficultyId, snapshot: snapshot)
      : l10n.historyUnknownValue;
}

String replayReasonLabel(
  AppLocalizations l10n,
  ReplayUnavailableReason? reason,
) => switch (reason) {
  ReplayUnavailableReason.missingMetadata => l10n.replayReasonMissingMetadata,
  ReplayUnavailableReason.missingPhonicDirs =>
    l10n.replayReasonMissingPhonicDirs,
  ReplayUnavailableReason.phonicMismatch => l10n.replayReasonPhonicMismatch,
  ReplayUnavailableReason.missingExchangeText =>
    l10n.replayReasonMissingExchangeText,
  ReplayUnavailableReason.unknownContest => l10n.replayReasonUnknownContest,
  null => l10n.replayNoAudioAvailable,
};

String replayFailureLabel(
  AppLocalizations l10n,
  QsoVoiceReplayFailure? failure,
) => switch (failure) {
  QsoVoiceReplayFailure.audioUnavailable => l10n.replayFailedAudioUnavailable,
  QsoVoiceReplayFailure.missingVoice => l10n.replayFailedMissingVoice,
  QsoVoiceReplayFailure.composeFailed => l10n.replayFailedCompose,
  QsoVoiceReplayFailure.emptyAudio => l10n.replayFailedEmpty,
  QsoVoiceReplayFailure.rowMissing => l10n.replayFailedRowMissing,
  null => '',
};

void showReplayFailureIfAny(
  BuildContext context,
  AppLocalizations l10n,
  QsoVoiceReplayFailure? failure,
) {
  if (failure == null) return;
  toastification.show(
    title: Text(replayFailureLabel(l10n, failure)),
    type: ToastificationType.warning,
    style: ToastificationStyle.fillColored,
    autoCloseDuration: const Duration(seconds: 3),
  );
}
