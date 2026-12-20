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

  /// Legacy view of the selected official preset. Custom selections report the
  /// preset their slot is based on; prefer [difficultySelection] or
  /// [plannedDifficulty] for new code.
  TrainingDifficulty get difficulty =>
      TrainingDifficulty.fromId(difficultySelection.basisId);

  set difficulty(TrainingDifficulty value) {
    unawaited(
      saveDifficultySelection(difficultySelection.selectPreset(value.id)),
    );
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

extension AppSettingsDifficulty on AppSettings {
  /// Persisted difficulty selection (choice + custom slot).
  ///
  /// The selection is one versioned record; the legacy plain id key is read
  /// only while that record does not exist yet. A corrupt or future-version
  /// record is left untouched on disk and reported through
  /// [difficultyRecordIssue] while the default official preset is used.
  DifficultySelection get difficultySelection {
    _ensureDifficultySelection();
    return _difficultySelectionCache!;
  }

  /// Whether the stored difficulty record was usable.
  DifficultyRecordIssue get difficultyRecordIssue {
    _ensureDifficultySelection();
    return _difficultyIssueCache;
  }

  void _ensureDifficultySelection() {
    final raw = _prefs.getString(_settingDifficultyRecord);
    if (_difficultySelectionLoaded && raw == _difficultyRecordRaw) return;
    final stored = _readStoredSelection(raw);
    _difficultyRecordRaw = raw;
    _difficultySelectionCache = stored.selection;
    _difficultyIssueCache = stored.issue;
    _difficultySelectionLoaded = true;
    if (stored.issue != DifficultyRecordIssue.none) {
      log.warn(
        'stored difficulty record unusable; falling back to default preset',
        tag: 'settings',
        fields: {
          'issue': stored.issue.name,
          'rawLength': raw?.length ?? 0,
          'presetId': stored.selection.presetId,
        },
      );
    }
  }

  StoredDifficultySelection _readStoredSelection(String? raw) =>
      readStoredDifficultySelection(
        raw,
        legacyId: _prefs.getString(_settingDifficulty),
      );

  /// Writes the whole selection as one atomic record.
  ///
  /// Returns false and keeps the previous valid selection in effect when the
  /// write is rejected (armed replay, storage refusal or exception).
  Future<bool> saveDifficultySelection(DifficultySelection selection) async {
    if (_hasArmedReplay) {
      _rejectArmedWrite(_settingDifficultyRecord, selection.presetId);
      return false;
    }
    // Load the previous selection before touching the stored record so a
    // rejected write can keep showing and using it.
    _ensureDifficultySelection();
    final previousRaw = _prefs.getString(_settingDifficultyRecord);
    final raw = jsonEncode(encodeDifficultySelection(selection));
    try {
      await _prefs.setString(_settingDifficultyRecord, raw);
    } on Object catch (error) {
      log.warn(
        'difficulty selection write failed',
        tag: 'settings',
        fields: {'selection': selection.presetId, 'error': '$error'},
      );
      _difficultyRecordRaw = await recoverDifficultySelectionAfterFailedWrite(
        prefs: _prefs,
        key: _settingDifficultyRecord,
        previousRaw: previousRaw,
      );
      _difficultySelectionLoaded = true;
      return false;
    }
    _difficultyRecordRaw = raw;
    _difficultySelectionCache = selection;
    _difficultyIssueCache = DifficultyRecordIssue.none;
    _difficultySelectionLoaded = true;
    unawaited(_prefs.remove(_settingDifficulty));
    _bumpSettingsRevision();
    return true;
  }

  /// The difficulty the next round will actually use: armed challenge, then
  /// armed replay, then the ordinary selection.
  PlannedDifficulty get plannedDifficulty => planNextDifficulty(
    selection: difficultySelection,
    modeId: effectiveModeId,
    challenge: pendingChallenge,
    replay: pendingReplay,
  );
}
