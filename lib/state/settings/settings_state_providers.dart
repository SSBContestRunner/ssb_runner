import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/settings/settings_snapshot.dart';
import 'package:ssb_runner/training/difficulty/difficulty_selection.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// The single write entry for every persisted setting the UI can change.
final settingsStateProvider =
    NotifierProvider<_SettingsNotifier, SettingsSnapshot>(
      _SettingsNotifier.new,
    );

class _SettingsNotifier extends Notifier<SettingsSnapshot> {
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
    contest: SettingsContest(
      selection: SettingsSelection(
        contestId: settings.contestId,
        modeId: settings.contestModeId,
        difficultyId: settings.difficulty.id,
      ),
      effective: SettingsSelection(
        contestId: settings.effectiveContestId,
        modeId: settings.effectiveModeId,
        difficultyId: settings.effectiveDifficultyId,
      ),
      duration: settings.contestDuration,
      difficulty: SettingsDifficulty(
        selection: settings.difficultySelection,
        issue: settings.difficultyRecordIssue,
        planned: settings.plannedDifficulty,
      ),
    ),
    audio: SettingsAudio(
      phonicType: settings.phonicType,
      incomingAccent: settings.incomingAccent,
      volume: settings.audioVolume,
      lowVolumeWarning: settings.audioPreflightLowVolumeWarning,
    ),
    session: SettingsSession(
      stationCallsign: settings.stationCallsign,
      pendingReplay: settings.pendingReplay,
      pendingChallenge: settings.pendingChallenge,
      verboseLogging: settings.verboseLogging,
    ),
    revisions: SettingsRevisions(
      settings: settings.settingsRevision.value,
      functionKeys: settings.functionKeysRevision.value,
    ),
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

  /// Saves the whole difficulty selection; false keeps the previous state.
  Future<bool> saveDifficultySelection(DifficultySelection selection) =>
      _settings.saveDifficultySelection(selection);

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

final stationCallsignProvider = Provider<String>(
  (ref) => ref.watch(settingsStateProvider).stationCallsign,
);

final pendingReplayProvider = Provider<PendingReplay?>(
  (ref) => ref.watch(settingsStateProvider).pendingReplay,
);

final pendingChallengeProvider = Provider<PendingChallenge?>(
  (ref) => ref.watch(settingsStateProvider).pendingChallenge,
);

final functionKeysRevisionProvider = Provider<int>(
  (ref) => ref.watch(settingsStateProvider).functionKeysRevision,
);
