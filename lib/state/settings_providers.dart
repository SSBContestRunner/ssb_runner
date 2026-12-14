import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/settings/settings_readiness.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Immutable projection of [AppSettings] for the UI layer.
///
/// Every relevant write bumps `AppSettings.settingsRevision` (or
/// `functionKeysRevision`), so the revision pair is also the identity used by
/// `==`: a snapshot is "the same" when no persisted setting changed.
@immutable
class SettingsSnapshot {
  const new({
    required this.contestId,
    required this.contestModeId,
    required this.difficultyId,
    required this.effectiveContestId,
    required this.effectiveModeId,
    required this.effectiveDifficultyId,
    required this.contestDuration,
    required this.phonicType,
    required this.incomingAccent,
    required this.audioVolume,
    required this.stationCallsign,
    required this.pendingReplay,
    required this.pendingChallenge,
    required this.audioPreflightLowVolumeWarning,
    required this.verboseLogging,
    required this.functionKeysRevision,
    required this.revision,
  });

  final String contestId;
  final String contestModeId;
  final String difficultyId;
  final String effectiveContestId;
  final String effectiveModeId;
  final String effectiveDifficultyId;
  final int contestDuration;
  final PhonicType phonicType;
  final IncomingAccent incomingAccent;
  final double audioVolume;
  final String stationCallsign;
  final PendingReplay? pendingReplay;
  final PendingChallenge? pendingChallenge;
  final bool audioPreflightLowVolumeWarning;
  final bool verboseLogging;
  final int functionKeysRevision;
  final int revision;

  @override
  bool operator ==(Object other) =>
      other is SettingsSnapshot &&
      other.revision == revision &&
      other.functionKeysRevision == functionKeysRevision;

  @override
  int get hashCode => Object.hash(revision, functionKeysRevision);
}

/// The single write entry for every persisted setting the UI can change.
final settingsStateProvider =
    NotifierProvider<SettingsNotifier, SettingsSnapshot>(SettingsNotifier.new);

class SettingsNotifier extends Notifier<SettingsSnapshot> {
  @override
  SettingsSnapshot build() {
    final settings = ref.watch(appSettingsProvider);

    void listener() {
      state = _read(settings);
    }

    settings.settingsRevision.addListener(listener);
    settings.functionKeysRevision.addListener(listener);
    ref.onDispose(() {
      settings.settingsRevision.removeListener(listener);
      settings.functionKeysRevision.removeListener(listener);
    });
    return _read(settings);
  }

  AppSettings get _settings => ref.read(appSettingsProvider);

  SettingsSnapshot _read(AppSettings settings) => SettingsSnapshot(
    contestId: settings.contestId,
    contestModeId: settings.contestModeId,
    difficultyId: settings.difficulty.id,
    effectiveContestId: settings.effectiveContestId,
    effectiveModeId: settings.effectiveModeId,
    effectiveDifficultyId: settings.effectiveDifficultyId,
    contestDuration: settings.contestDuration,
    phonicType: settings.phonicType,
    incomingAccent: settings.incomingAccent,
    audioVolume: settings.audioVolume,
    stationCallsign: settings.stationCallsign,
    pendingReplay: settings.pendingReplay,
    pendingChallenge: settings.pendingChallenge,
    audioPreflightLowVolumeWarning: settings.audioPreflightLowVolumeWarning,
    verboseLogging: settings.verboseLogging,
    functionKeysRevision: settings.functionKeysRevision.value,
    revision: settings.settingsRevision.value,
  );

  String get contestId => state.effectiveContestId;

  set contestId(String value) {
    _settings.contestId = value;
  }

  String get stationCallsign => state.stationCallsign;

  set stationCallsign(String value) {
    _settings.stationCallsign = value;
  }

  void setMode(TrainingMode? value) {
    if (value == null) {
      return;
    }
    _settings.contestModeId = value.id;
  }

  void setDifficulty(TrainingDifficulty? value) {
    if (value == null) {
      return;
    }
    _settings.difficulty = value;
  }

  /// Clamps [raw] to the per-run maximum and reports whether that truncated it,
  /// so the caller can show the limit warning without the notifier owning UI.
  ({int value, bool clamped}) setDuration(int raw) {
    final clamped = raw > maxDurationInMinutesPerRun;
    final value = raw.clamp(0, maxDurationInMinutesPerRun);
    _settings.contestDuration = value;
    return (value: value, clamped: clamped);
  }

  void setPhonic(PhonicType? value) {
    if (value == null) {
      return;
    }
    _settings.phonicType = value;
  }

  void setIncomingAccent(IncomingAccent? value) {
    if (value == null) {
      return;
    }
    _settings.incomingAccent = value;
  }

  double get volume => state.audioVolume;

  set volume(double value) {
    _settings.audioVolume = value;
  }

  void setStationExchangeValue(
    String contestId,
    String fieldId,
    String? value,
  ) {
    _settings.setStationExchangeValue(contestId, fieldId, value);
  }

  void armReplay(PendingReplay replay) {
    _settings.armReplay(replay);
  }

  void clearPendingReplay() {
    _settings.clearPendingReplay();
  }

  void armChallenge(PendingChallenge challenge) {
    _settings.armChallenge(challenge);
  }

  void clearPendingChallenge() {
    _settings.clearPendingChallenge();
  }

  AppLanguage get language => _settings.language;

  set language(AppLanguage value) {
    _settings.language = value;
  }

  ThemeMode get themeMode => _settings.themeMode;

  set themeMode(ThemeMode value) {
    _settings.themeMode = value;
  }

  bool get verboseLogging => _settings.verboseLogging;

  set verboseLogging(bool value) {
    _settings.verboseLogging = value;
  }

  bool get audioPreflightLowVolumeWarning =>
      _settings.audioPreflightLowVolumeWarning;

  set audioPreflightLowVolumeWarning(bool value) {
    _settings.audioPreflightLowVolumeWarning = value;
  }
}

/// Training options shown by the topbar, the training/audio tabs and the
/// session card. Three-layer projection: live run > armed snapshot > ordinary
/// settings.
class TrainingOptions {
  const new({
    required this.mode,
    required this.duration,
    required this.phonicType,
    required this.incomingAccent,
    required this.difficulty,
    required this.volume,
  });

  final TrainingMode mode;
  final int duration;
  final PhonicType phonicType;
  final IncomingAccent incomingAccent;
  final TrainingDifficulty difficulty;
  final double volume;

  bool sameAs(TrainingOptions other) =>
      mode == other.mode &&
      duration == other.duration &&
      phonicType == other.phonicType &&
      incomingAccent == other.incomingAccent &&
      difficulty == other.difficulty &&
      volume == other.volume;
}

final effectiveContestProvider = Provider<ContestDefinition>((ref) {
  ref.watch(sessionPhaseProvider);
  final run = ref.watch(contestManagerProvider).activeRun;
  if (run != null) {
    return ContestRegistry.byId(run.contestId);
  }
  return ContestRegistry.byId(
    ref.watch(settingsStateProvider).effectiveContestId,
  );
});

final stationCallsignProvider = Provider<String>(
  (ref) => ref.watch(settingsStateProvider).stationCallsign,
);

final trainingOptionsProvider = Provider<TrainingOptions>((ref) {
  ref.watch(sessionPhaseProvider);
  final settings = ref.watch(settingsStateProvider);
  final run = ref.watch(contestManagerProvider).activeRun;
  if (run != null) {
    return TrainingOptions(
      mode: TrainingMode.fromId(run.modeId),
      duration: run.configuredDurationMinutes ?? settings.contestDuration,
      phonicType: settings.phonicType,
      incomingAccent: IncomingAccent.fromId(run.accentId),
      difficulty: TrainingDifficulty.fromId(run.difficultyId),
      volume: settings.audioVolume,
    );
  }

  final challenge = settings.pendingChallenge;
  if (challenge != null) {
    return TrainingOptions(
      mode: TrainingMode.fromId(settings.effectiveModeId),
      duration: challenge.durationMinutes,
      phonicType: settings.phonicType,
      incomingAccent: IncomingAccent.fromId(challenge.accentId),
      difficulty: TrainingDifficulty.fromId(settings.effectiveDifficultyId),
      volume: settings.audioVolume,
    );
  }

  return TrainingOptions(
    mode: TrainingMode.fromId(settings.effectiveModeId),
    duration: settings.contestDuration,
    phonicType: settings.phonicType,
    incomingAccent: settings.incomingAccent,
    difficulty: TrainingDifficulty.fromId(settings.effectiveDifficultyId),
    volume: settings.audioVolume,
  );
});

final pendingReplayProvider = Provider<PendingReplay?>(
  (ref) => ref.watch(settingsStateProvider).pendingReplay,
);

final pendingChallengeProvider = Provider<PendingChallenge?>(
  (ref) => ref.watch(settingsStateProvider).pendingChallenge,
);

final functionKeysRevisionProvider = Provider<int>(
  (ref) => ref.watch(settingsStateProvider).functionKeysRevision,
);

/// Whether the next run can start. Active sessions never re-evaluate settings,
/// so editing them mid-run cannot disturb the status chip.
final settingsReadinessProvider = Provider<List<SettingsIssue>>((ref) {
  final phase = ref.watch(sessionPhaseProvider);
  if (phase != ContestSessionPhase.idle) {
    return const [];
  }
  final dxccManager = ref.watch(dxccManagerProvider);
  ref.watch(settingsStateProvider);
  return checkSettingsReadiness(
    settings: ref.read(appSettingsProvider),
    dxccManager: dxccManager,
  );
});

/// Frozen duration shown by the timer and the progress bar. A live run keeps
/// the duration it started with, so a settings edit cannot re-scale it.
final sessionTotalDurationProvider = Provider<Duration>((ref) {
  final phase = ref.watch(sessionPhaseProvider);
  final timer = ref.watch(contestTimerProvider);
  final options = ref.watch(trainingOptionsProvider);
  final challenge = ref.watch(pendingChallengeProvider);
  final frozen = timer.totalDuration;
  if (phase != ContestSessionPhase.idle && frozen > Duration.zero) {
    return frozen;
  }
  final standbyMinutes = challenge?.durationMinutes ?? options.duration;
  return Duration(minutes: standbyMinutes);
});
