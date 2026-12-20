part of 'app_settings.dart';

extension AppSettingsWindow on AppSettings {
  bool get verboseLogging => _prefs.getBool(_settingVerboseLogging) ?? false;

  set verboseLogging(bool value) {
    unawaited(_prefs.setBool(_settingVerboseLogging, value));
    log.setVerbose(verbose: value);
    _bumpSettingsRevision();
  }

  Size? _parseWindowSize(String? raw) {
    if (raw == null) return null;
    final parts = raw.split('x');
    if (parts.length != 2) return null;
    final width = double.tryParse(parts[0]);
    final height = double.tryParse(parts[1]);
    if (width == null || height == null) return null;
    if (!_isUsableDimension(width) || !_isUsableDimension(height)) return null;
    return Size(width, height);
  }

  bool _isUsableDimension(double value) => value.isFinite && value > 0;

  void _bumpSettingsRevision() => settingsRevision.value++;

  /// Cheap lock check used by the setters: the snapshot is read on every
  /// layout pass, so avoiding the full parse here keeps rebuilds cheap.
  bool get _hasArmedReplay => [
    _settingPendingReplayV2,
    _settingPendingReplayRunId,
    _settingPendingChallenge,
  ].any((key) => _prefs.getString(key)?.isNotEmpty ?? false);

  void _rejectArmedWrite(String key, String value) {
    log.warn(
      'setting write rejected while a replay or challenge is armed',
      tag: 'settings',
      fields: {'key': key, 'value': value},
    );
  }

  int _limitContestDuration(int durationInMinutes) {
    return min(durationInMinutes, maxDurationInMinutesPerRun);
  }

  PhonicType _parsePhonicType(int? value) {
    switch (value) {
      case 0:
        return PhonicType.standard;
      case 1:
        return PhonicType.location;
      case 2:
        return PhonicType.mixed;
      default:
        return PhonicType.standard;
    }
  }
}

extension AppSettingsUpdate on AppSettings {
  UpdateChannel get updateChannel =>
      parseUpdateChannel(_prefs.getString(_settingUpdateChannel));

  set updateChannel(UpdateChannel value) {
    unawaited(_prefs.setString(_settingUpdateChannel, value.id));
  }

  bool get updateAutoCheck => _prefs.getBool(_settingUpdateAutoCheck) ?? true;

  set updateAutoCheck(bool value) {
    unawaited(_prefs.setBool(_settingUpdateAutoCheck, value));
  }

  String? get updateSkippedTag => _prefs.getString(_settingUpdateSkippedTag);

  set updateSkippedTag(String? value) {
    if (value == null || value.isEmpty) {
      unawaited(_prefs.remove(_settingUpdateSkippedTag));
      return;
    }
    unawaited(_prefs.setString(_settingUpdateSkippedTag, value));
  }

  String? get updateCustomMirror =>
      _prefs.getString(_settingUpdateCustomMirror);

  set updateCustomMirror(String? value) {
    if (value == null || value.trim().isEmpty) {
      unawaited(_prefs.remove(_settingUpdateCustomMirror));
      return;
    }
    unawaited(_prefs.setString(_settingUpdateCustomMirror, value.trim()));
  }
}
