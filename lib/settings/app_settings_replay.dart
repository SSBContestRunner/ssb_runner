part of 'app_settings.dart';

extension AppSettingsReplay on AppSettings {
  ReplayContent get lastReplayContent =>
      ReplayContent.fromId(_prefs.getString(_settingReplayContent));

  set lastReplayContent(ReplayContent value) =>
      unawaited(_prefs.setString(_settingReplayContent, value.id));

  List<TrainingRunReview> get sessionHistory =>
      (_prefs.getStringList(_settingSessionHistory) ?? const [])
          .map(TrainingRunReview.decode)
          .toList();

  Future<bool> saveSessionReview(TrainingRunReview review) async {
    final history = [
      review,
      ...sessionHistory,
    ].take(30).map((item) => item.encode()).toList();
    try {
      await _prefs.setStringList(_settingSessionHistory, history);
      return true;
    } on Object {
      return false;
    }
  }

  /// Replaces the whole session list with a restored snapshot.
  ///
  /// Restore is a snapshot import, not an append: keeping the current list
  /// would merge two timelines and make the restored run order wrong.
  Future<void> replaceSessionHistory(List<TrainingRunReview> reviews) {
    final history = reviews.take(30).map((item) => item.encode()).toList();
    return _prefs.setStringList(_settingSessionHistory, history);
  }

  /// Pinned seeds. When the matching lock is on, the pinned value is reused
  /// for every session; otherwise a fresh seed is drawn per session.
  int? get questionSeed => _prefs.getInt(_settingQuestionSeed);

  set questionSeed(int? value) => _setOptionalInt(_settingQuestionSeed, value);

  int? get audioSeed => _prefs.getInt(_settingAudioSeed);

  set audioSeed(int? value) => _setOptionalInt(_settingAudioSeed, value);

  /// One-shot seeds consumed by the next `ContestManager.startContest` call
  /// (used by "Replay this session" and the session-history list).
  int? get pendingQuestionSeed => _prefs.getInt(_settingPendingQuestionSeed);

  set pendingQuestionSeed(int? value) =>
      _setOptionalInt(_settingPendingQuestionSeed, value);

  int? get pendingAudioSeed => _prefs.getInt(_settingPendingAudioSeed);

  set pendingAudioSeed(int? value) =>
      _setOptionalInt(_settingPendingAudioSeed, value);

  /// Short label for the settings button: `q12 / a34` when the two seeds differ.
  String get practiceSeedSummary {
    final question = questionSeed;
    final audio = audioSeed;
    if (question == null) return '';
    if (audio == null || audio == question) return '$question';
    return 'q$question / a$audio';
  }

  /// The next session's replay snapshot (design §7.1/§7.2).
  ///
  /// If the v2 key is absent, the legacy `pendingReplayRunId` is assembled
  /// from the matching session-history entry. A run id without history stays
  /// explicitly unknown; the resolver aborts instead of guessing.
  PendingReplay? get pendingReplay {
    final raw = _prefs.getString(_settingPendingReplayV2);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, Object?>) {
          return PendingReplay.fromJson(decoded);
        }
      } on Object catch (error) {
        log.warn(
          'unreadable pending replay snapshot',
          tag: 'settings',
          fields: {'error': '$error'},
        );
      }
    }
    return _pendingReplayFromLegacy();
  }

  PendingReplay? _pendingReplayFromLegacy() {
    final runId = _prefs.getString(_settingPendingReplayRunId);
    if (runId == null || runId.isEmpty) return null;
    for (final review in sessionHistory) {
      if (review.metadata.runId == runId) {
        return PendingReplay.fromReview(review, armedAtUtc: review.endedAt);
      }
    }
    // The resolver reports this once at run start; logging here would fire on
    // every UI rebuild because the snapshot is read during layout.
    return PendingReplay(
      runId: runId,
      session: const TrainingSession(
        contestId: unknownReplayField,
        contestName: unknownReplayField,
        modeId: unknownReplayField,
        difficultyId: unknownReplayField,
      ),
      seeds: const TrainingSeeds(questionSeed: 0, audioSeed: 0),
      armedAtUtc: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  /// Arms the next-session replay without touching the ordinary settings.
  /// Cancelling or a failed start therefore leaves the operator exactly where
  /// they were before arming.
  void armReplay(PendingReplay replay) {
    if (contestRunningCheck?.call() ?? false) {
      log.warn(
        'settings.replay',
        tag: 'settings',
        fields: {'action': 'rejected-running', 'runId': replay.runId},
      );
      return;
    }
    final replacing = pendingReplay != null;
    unawaited(_prefs.setString(_settingPendingReplayV2, replay.encode()));
    unawaited(_prefs.remove(_settingPendingReplayRunId));
    // A replay and a challenge are mutually exclusive: the next run can only
    // follow one plan.
    unawaited(_prefs.remove(_settingPendingChallenge));
    _bumpSettingsRevision();
    log.info(
      'settings.replay',
      tag: 'settings',
      fields: {
        'action': replacing ? 'replace' : 'arm',
        'runId': replay.runId,
        'contestId': replay.contestId,
        'modeId': replay.modeId,
        'difficultyId': replay.difficultyId,
      },
    );
  }

  void clearPendingReplay() {
    final armed = pendingReplay != null;
    unawaited(_prefs.remove(_settingPendingReplayV2));
    unawaited(_prefs.remove(_settingPendingReplayRunId));
    _bumpSettingsRevision();
    if (armed) {
      log.info(
        'settings.replay',
        tag: 'settings',
        fields: {'action': 'cancel'},
      );
    }
  }

  /// The next session's armed challenge, or null.
  PendingChallenge? get pendingChallenge {
    final raw = _prefs.getString(_settingPendingChallenge);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return PendingChallenge.fromJson(decoded);
      }
    } on Object catch (error) {
      log.warn(
        'unreadable pending challenge snapshot',
        tag: 'settings',
        fields: {'error': '$error'},
      );
    }
    return null;
  }

  /// Arms a same-seed challenge without touching the ordinary settings.
  ///
  /// Arming clears any armed replay, because the two plans cannot both drive
  /// the next run.
  void armChallenge(PendingChallenge challenge) {
    if (contestRunningCheck?.call() ?? false) {
      log.warn(
        'settings.challenge',
        tag: 'settings',
        fields: {
          'action': 'rejected-running',
          'contestId': challenge.contestId,
        },
      );
      return;
    }
    final replacing = pendingChallenge != null;
    unawaited(_prefs.setString(_settingPendingChallenge, challenge.encode()));
    unawaited(_prefs.remove(_settingPendingReplayV2));
    unawaited(_prefs.remove(_settingPendingReplayRunId));
    _bumpSettingsRevision();
    log.info(
      'settings.challenge',
      tag: 'settings',
      fields: {
        'action': replacing ? 'replace' : 'arm',
        'contestId': challenge.contestId,
        'modeId': challenge.modeId,
        'difficultyId': challenge.difficultyId,
        'durationMinutes': challenge.durationMinutes,
      },
    );
  }

  void clearPendingChallenge() {
    final armed = pendingChallenge != null;
    unawaited(_prefs.remove(_settingPendingChallenge));
    _bumpSettingsRevision();
    if (armed) {
      log.info(
        'settings.challenge',
        tag: 'settings',
        fields: {'action': 'cancel'},
      );
    }
  }

  /// Commits a verified run plan immediately before the session starts. This
  /// is the only place arming turns into ordinary settings; one revision bump
  /// covers the three values and the cleared snapshot.
  void commitRunSpec(RunPlan plan) {
    unawaited(_prefs.setString(_settingContestId, plan.contestId));
    unawaited(_prefs.setString(_settingContestMode, plan.modeId));
    // An official replay keeps the historical behaviour of making its preset
    // the ordinary selection (the custom slot rides along untouched). A custom
    // replay or challenge stays scoped to its own run and never overwrites the
    // ordinary difficulty record.
    if (plan.difficultyId != DifficultyPresetRegistry.customId) {
      final selection = difficultySelection.selectPreset(plan.difficultyId);
      final raw = jsonEncode(encodeDifficultySelection(selection));
      unawaited(_prefs.setString(_settingDifficultyRecord, raw));
      _difficultyRecordRaw = raw;
      _difficultySelectionCache = selection;
      _difficultyIssueCache = DifficultyRecordIssue.none;
      _difficultySelectionLoaded = true;
      unawaited(_prefs.remove(_settingDifficulty));
    }
    unawaited(_prefs.remove(_settingPendingReplayV2));
    unawaited(_prefs.remove(_settingPendingReplayRunId));
    unawaited(_prefs.remove(_settingPendingChallenge));
    _bumpSettingsRevision();
  }

  /// Values displayed on standby. An armed snapshot (replay or challenge) wins
  /// so the whole UI shows the session that is about to run; they are not used
  /// while a run is live.
  String get effectiveContestId {
    final challenge = pendingChallenge;
    if (challenge != null) {
      final canonical = ContestRegistry.canonicalId(challenge.contestId);
      if (canonical != null) {
        return canonical;
      }
    }
    final replay = pendingReplay;
    if (replay != null && replay.hasKnownContest) {
      return ContestRegistry.canonicalId(replay.contestId) ?? replay.contestId;
    }
    return contestId;
  }

  String get effectiveModeId {
    final challenge = pendingChallenge;
    if (challenge != null && challenge.hasKnownMode) return challenge.modeId;
    final replay = pendingReplay;
    if (replay != null && replay.hasKnownMode) return replay.modeId;
    return contestModeId;
  }

  String get effectiveDifficultyId {
    final challenge = pendingChallenge;
    if (challenge != null && challenge.hasKnownDifficulty) {
      return challenge.difficultyId;
    }
    final replay = pendingReplay;
    if (replay != null && replay.hasKnownDifficulty) {
      return replay.difficultyId;
    }
    return difficultySelection.presetId;
  }

  bool get lockQuestionSeed =>
      _prefs.getBool(_settingLockQuestionSeed) ?? false;

  set lockQuestionSeed(bool value) =>
      _prefs.setBool(_settingLockQuestionSeed, value);

  bool get lockAudioSeed => _prefs.getBool(_settingLockAudioSeed) ?? false;

  set lockAudioSeed(bool value) => _prefs.setBool(_settingLockAudioSeed, value);

  void _setOptionalInt(String key, int? value) {
    if (value == null) {
      unawaited(_prefs.remove(key));
    } else {
      unawaited(_prefs.setInt(key, value));
    }
  }
}
