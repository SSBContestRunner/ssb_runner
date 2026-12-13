import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:toastification/toastification.dart';

/// Whether a session is running. Every settings section uses this single
/// switch so the read-only state cannot drift between panels.
class MainSettingsCubit extends Cubit<bool> {
  new({required ContestManager contestManager})
    : super(contestManager.isContestRunning) {
    _subscription = contestManager.isContestRunningStream.listen(emit);
  }

  late final StreamSubscription<bool> _subscription;

  @override
  Future<void> close() {
    unawaited(_subscription.cancel());
    return super.close();
  }
}

/// Projects the effective contest (armed replay wins on standby). Any write
/// that bypasses the cubits bumps [AppSettings.settingsRevision], so the
/// projection can never lag behind the value the next run will use.
class ContestSettingCubit extends Cubit<ContestDefinition> {
  new({required AppSettings appSettings, ContestManager? contestManager})
    : _appSettings = appSettings,
      _contestManager = contestManager,
      super(_projectContest(appSettings, contestManager)) {
    _appSettings.settingsRevision.addListener(_syncFromSettings);
    _runSubscription = contestManager?.isContestRunningStream.listen(
      (_) => _syncFromSettings(),
    );
  }

  final AppSettings _appSettings;
  final ContestManager? _contestManager;
  StreamSubscription<bool>? _runSubscription;

  static ContestDefinition _projectContest(
    AppSettings settings,
    ContestManager? contestManager,
  ) {
    final run = contestManager?.activeRun;
    if (run != null) return ContestRegistry.byId(run.contestId);
    return ContestRegistry.byId(settings.effectiveContestId);
  }

  void _syncFromSettings() {
    final contest = _projectContest(_appSettings, _contestManager);
    if (!identical(contest, state)) emit(contest);
  }

  void changeContest(String contestId) {
    // Locked while a replay or challenge is armed: the only exit is
    // cancelling it, never changing the contest underneath that plan.
    if (_appSettings.pendingReplay != null ||
        _appSettings.pendingChallenge != null) {
      log.warn(
        'contest change rejected while a replay or challenge is armed',
        tag: 'settings',
        fields: {'requestedContestId': contestId},
      );
      return;
    }
    _appSettings.contestId = contestId;
    _syncFromSettings();
  }

  @override
  Future<void> close() {
    _appSettings.settingsRevision.removeListener(_syncFromSettings);
    unawaited(_runSubscription?.cancel());
    return super.close();
  }
}

class StationCallsignCubit extends Cubit<String> {
  new({required AppSettings appSettings})
    : _appSettings = appSettings,
      super(appSettings.stationCallsign) {
    _appSettings.settingsRevision.addListener(_syncFromSettings);
  }

  final AppSettings _appSettings;

  void _syncFromSettings() {
    final callSign = _appSettings.stationCallsign;
    if (callSign != state) emit(callSign);
  }

  void onCallSignChange(String callSign) {
    _appSettings.stationCallsign = callSign;
    _syncFromSettings();
  }

  @override
  Future<void> close() {
    _appSettings.settingsRevision.removeListener(_syncFromSettings);
    return super.close();
  }
}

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

/// UI state for the Training/Audio tabs and the topbar metadata.
class TrainingOptionsCubit extends Cubit<TrainingOptions> {
  new(this._settings, {ContestManager? contestManager})
    : _contestManager = contestManager,
      super(_readOptions(_settings, contestManager: contestManager)) {
    _durationController = TextEditingController(
      text: state.duration.toString(),
    );
    _durationFocusNode = FocusNode()..addListener(_handleDurationFocusChange);
    _settings.settingsRevision.addListener(_syncFromSettings);
    _runSubscription = contestManager?.isContestRunningStream.listen(
      (_) => _syncFromSettings(),
    );
  }

  final AppSettings _settings;
  final ContestManager? _contestManager;
  StreamSubscription<bool>? _runSubscription;

  // Owned by the cubit so the field widget stays stateless while keeping its
  // editing state and focus stable across rebuilds. Private because a Cubit
  // must not expose public fields; the sheet reads them through the getters
  // below (bloc_lint avoid_public_fields). The same rule applies to
  // [_contestManager]: callers always pass it via the constructor parameter.
  late final TextEditingController _durationController;
  late final FocusNode _durationFocusNode;

  TextEditingController get durationController => _durationController;

  FocusNode get durationFocusNode => _durationFocusNode;

  /// Three-layer projection: live run > armed snapshot > ordinary settings.
  /// The live run wins while it exists, even after its armed snapshot has been
  /// consumed at start, so the whole UI keeps describing what is on the air.
  static TrainingOptions _readOptions(
    AppSettings settings, {
    ContestManager? contestManager,
  }) {
    final run = contestManager?.activeRun;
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
  }

  void _syncFromSettings() {
    final next = _readOptions(_settings, contestManager: _contestManager);
    if (next.duration != state.duration && !_durationFocusNode.hasFocus) {
      final text = next.duration.toString();
      if (_durationController.text != text) {
        _durationController.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      }
    }
    _emitIfChanged(next);
  }

  void _emitIfChanged(TrainingOptions next) {
    if (state.sameAs(next)) return;
    emit(next);
  }

  bool get _hasArmedPlan =>
      _settings.pendingReplay != null || _settings.pendingChallenge != null;

  void _handleDurationFocusChange() {
    if (_durationFocusNode.hasFocus) return;
    // An empty box stays empty while it has focus; only fall back to the stored
    // value once focus leaves, so the field never displays a blank duration.
    if (_durationController.text.isEmpty) {
      _durationController.text = state.duration.toString();
    }
  }

  void setMode(TrainingMode? value) {
    if (value == null) return;
    if (_hasArmedPlan) {
      log.warn(
        'mode change rejected while a replay or challenge is armed',
        tag: 'settings',
        fields: {'requestedModeId': value.id},
      );
      return;
    }
    _settings.contestModeId = value.id;
    _syncFromSettings();
  }

  void setDifficulty(TrainingDifficulty? value) {
    if (value == null) return;
    if (_hasArmedPlan) {
      log.warn(
        'difficulty change rejected while a replay or challenge is armed',
        tag: 'settings',
        fields: {'requestedDifficultyId': value.id},
      );
      return;
    }
    _settings.difficulty = value;
    _syncFromSettings();
  }

  void setDuration(String input, AppLocalizations l10n) {
    final parsed = int.tryParse(input);
    if (parsed != null && parsed > maxDurationInMinutesPerRun) {
      toastification.show(
        title: Text(l10n.maxDurationWarning(maxDurationInMinutesPerRun)),
        autoCloseDuration: const Duration(seconds: 2),
        type: ToastificationType.warning,
        style: ToastificationStyle.fillColored,
      );
    }
    final value = (parsed ?? 0).clamp(0, maxDurationInMinutesPerRun);
    _settings.contestDuration = value;
    _syncFromSettings();

    // Show the clamped value immediately, e.g. typing 999 becomes 120.
    if (parsed != null && parsed > maxDurationInMinutesPerRun) {
      final text = value.toString();
      _durationController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
  }

  void setPhonic(PhonicType? value) {
    if (value == null) return;
    _settings.phonicType = value;
    _syncFromSettings();
  }

  void setIncomingAccent(IncomingAccent? value) {
    if (value == null) return;
    _settings.incomingAccent = value;
    _syncFromSettings();
  }

  void setVolume(double value) {
    _settings.audioVolume = value;
    _syncFromSettings();
  }

  @override
  Future<void> close() {
    _settings.settingsRevision.removeListener(_syncFromSettings);
    unawaited(_runSubscription?.cancel());
    _durationFocusNode
      ..removeListener(_handleDurationFocusChange)
      ..dispose();
    _durationController.dispose();
    return super.close();
  }
}
