part of 'app_settings.dart';

extension AppSettingsStation on AppSettings {
  bool get listeningReviewMigrationCompleted =>
      _prefs.getBool(_settingListeningReviewMigration) ?? false;

  set listeningReviewMigrationCompleted(bool value) =>
      unawaited(_prefs.setBool(_settingListeningReviewMigration, value));

  String get contestId =>
      _prefs.getString(_settingContestId) ?? ContestRegistry.all.first.id;

  set contestId(String value) {
    if (_hasArmedReplay) {
      _rejectArmedWrite(_settingContestId, value);
      return;
    }
    unawaited(_prefs.setString(_settingContestId, value));
    _bumpSettingsRevision();
  }

  String get contestModeId =>
      _prefs.getString(_settingContestMode) ?? TrainingMode.run.id;

  set contestModeId(String value) {
    if (_hasArmedReplay) {
      _rejectArmedWrite(_settingContestMode, value);
      return;
    }
    unawaited(_prefs.setString(_settingContestMode, value));
    _bumpSettingsRevision();
  }

  String get stationCallsign => _prefs.getString(_settingStationCallsign) ?? '';

  set stationCallsign(String value) {
    unawaited(_prefs.setString(_settingStationCallsign, value));
    _bumpSettingsRevision();
  }

  /// Per-contest station exchange values. Only values the operator entered are
  /// stored; derived defaults are resolved at use time (design 3.3).
  StationExchangeConfig stationExchangeConfig(String contestId) {
    final raw = _prefs.getString('$_settingStationExchangePrefix$contestId');
    if (raw == null || raw.isEmpty) return StationExchangeConfig.empty;
    try {
      return StationExchangeConfig.fromJson(
        jsonDecode(raw) as Map<String, Object?>,
      );
    } on Object catch (_) {
      return StationExchangeConfig.empty;
    }
  }

  void setStationExchangeValue(
    String contestId,
    String fieldId,
    String? value,
  ) {
    final updated = stationExchangeConfig(contestId).withValue(fieldId, value);
    unawaited(
      _prefs.setString(
        '$_settingStationExchangePrefix$contestId',
        jsonEncode(updated.toJson()),
      ),
    );
    _bumpSettingsRevision();
  }

  int get contestDuration {
    final durationInMinutes = _prefs.getInt(_settingContestDuration) ?? 0;
    return _limitContestDuration(durationInMinutes);
  }

  set contestDuration(int value) {
    unawaited(
      _prefs.setInt(_settingContestDuration, _limitContestDuration(value)),
    );
    _bumpSettingsRevision();
  }

  /// Whether the first-launch setup dialog has been completed or skipped.
  ///
  /// This is not part of the readiness gate, so it deliberately does not bump
  /// [settingsRevision].
  bool get firstLaunchSetupDismissed =>
      _prefs.getBool(_settingFirstLaunchSetupDismissed) ?? false;

  set firstLaunchSetupDismissed(bool value) {
    unawaited(_prefs.setBool(_settingFirstLaunchSetupDismissed, value));
  }

  PhonicType get phonicType =>
      _parsePhonicType(_prefs.getInt(_settingPhonicType));

  set phonicType(PhonicType value) {
    unawaited(_prefs.setInt(_settingPhonicType, value.index));
    _bumpSettingsRevision();
  }

  IncomingAccent get incomingAccent =>
      IncomingAccent.fromId(_prefs.getString(_settingIncomingAccent));

  set incomingAccent(IncomingAccent value) {
    unawaited(_prefs.setString(_settingIncomingAccent, value.id));
    _bumpSettingsRevision();
  }

  TrainingDifficulty get difficulty =>
      TrainingDifficulty.fromId(_prefs.getString(_settingDifficulty));

  set difficulty(TrainingDifficulty value) {
    if (_hasArmedReplay) {
      _rejectArmedWrite(_settingDifficulty, value.id);
      return;
    }
    unawaited(_prefs.setString(_settingDifficulty, value.id));
    _bumpSettingsRevision();
  }

  /// Effects only affect incoming stations; the operator's own CQ and messages
  /// remain clear.
  double get audioVolume => _prefs.getDouble(_settingAudioVolume) ?? 1.0;

  set audioVolume(double value) {
    unawaited(_prefs.setDouble(_settingAudioVolume, value.clamp(0.2, 1.2)));
    _bumpSettingsRevision();
  }

  /// Whether a low system volume still blocks starting a session.
  ///
  /// Defaults to true. Only the low-volume case can be dismissed: a mute, a
  /// missing device and an engine failure always ask (design D5).
  bool get audioPreflightLowVolumeWarning =>
      _prefs.getBool(_settingAudioPreflightLowVolumeWarning) ?? true;

  set audioPreflightLowVolumeWarning(bool value) {
    unawaited(_prefs.setBool(_settingAudioPreflightLowVolumeWarning, value));
    _bumpSettingsRevision();
  }
}
