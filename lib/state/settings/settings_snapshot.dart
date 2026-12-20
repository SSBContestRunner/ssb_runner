import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/training/difficulty/difficulty_planning.dart';
import 'package:ssb_runner/training/difficulty/difficulty_record.dart';
import 'package:ssb_runner/training/difficulty/difficulty_selection.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';

/// One contest selection: the raw stored ids and the resolved ones.
@immutable
class SettingsSelection {
  const new({
    required this.contestId,
    required this.modeId,
    required this.difficultyId,
  });

  final String contestId;
  final String modeId;
  final String difficultyId;
}

/// Difficulty choice, stored-record health and the next-run decision.
@immutable
class SettingsDifficulty {
  const new({
    required this.selection,
    required this.issue,
    required this.planned,
  });

  final DifficultySelection selection;
  final DifficultyRecordIssue issue;
  final PlannedDifficulty planned;
}

/// Contest-related settings of one revision.
@immutable
class SettingsContest {
  const new({
    required this.selection,
    required this.effective,
    required this.duration,
    required this.difficulty,
  });

  /// What the operator picked in the settings sheet.
  final SettingsSelection selection;

  /// What the next run actually uses once fallbacks are applied.
  final SettingsSelection effective;

  final int duration;
  final SettingsDifficulty difficulty;
}

/// Audio-related settings of one revision.
@immutable
class SettingsAudio {
  const new({
    required this.phonicType,
    required this.incomingAccent,
    required this.volume,
    required this.lowVolumeWarning,
  });

  final PhonicType phonicType;
  final IncomingAccent incomingAccent;
  final double volume;
  final bool lowVolumeWarning;
}

/// Session-related settings of one revision.
@immutable
class SettingsSession {
  const new({
    required this.stationCallsign,
    required this.pendingReplay,
    required this.pendingChallenge,
    required this.verboseLogging,
  });

  final String stationCallsign;
  final PendingReplay? pendingReplay;
  final PendingChallenge? pendingChallenge;
  final bool verboseLogging;
}

/// The two revision counters that define snapshot identity.
@immutable
class SettingsRevisions {
  const new({required this.settings, required this.functionKeys});

  final int settings;
  final int functionKeys;
}

/// Immutable projection of `AppSettings` for the UI layer.
///
/// Every relevant write bumps `AppSettings.settingsRevision` (or
/// `functionKeysRevision`), so the revision pair is also the identity used by
/// `==`: a snapshot is "the same" when no persisted setting changed.
@immutable
class SettingsSnapshot {
  const new({
    required this.contest,
    required this.audio,
    required this.session,
    required this.revisions,
  });

  final SettingsContest contest;
  final SettingsAudio audio;
  final SettingsSession session;
  final SettingsRevisions revisions;

  String get contestId => contest.selection.contestId;

  String get contestModeId => contest.selection.modeId;

  String get difficultyId => contest.selection.difficultyId;

  String get effectiveContestId => contest.effective.contestId;

  String get effectiveModeId => contest.effective.modeId;

  String get effectiveDifficultyId => contest.effective.difficultyId;

  int get contestDuration => contest.duration;

  DifficultySelection get difficultySelection => contest.difficulty.selection;

  DifficultyRecordIssue get difficultyRecordIssue => contest.difficulty.issue;

  PlannedDifficulty get plannedDifficulty => contest.difficulty.planned;

  PhonicType get phonicType => audio.phonicType;

  IncomingAccent get incomingAccent => audio.incomingAccent;

  double get audioVolume => audio.volume;

  bool get audioPreflightLowVolumeWarning => audio.lowVolumeWarning;

  String get stationCallsign => session.stationCallsign;

  PendingReplay? get pendingReplay => session.pendingReplay;

  PendingChallenge? get pendingChallenge => session.pendingChallenge;

  bool get verboseLogging => session.verboseLogging;

  int get functionKeysRevision => revisions.functionKeys;

  int get revision => revisions.settings;

  @override
  bool operator ==(Object other) =>
      other is SettingsSnapshot &&
      other.revisions.settings == revisions.settings &&
      other.revisions.functionKeys == revisions.functionKeys;

  @override
  int get hashCode => Object.hash(revisions.settings, revisions.functionKeys);
}
