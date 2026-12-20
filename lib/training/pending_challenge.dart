import 'dart:convert';

import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

/// Empty opponent snapshot used when a stored challenge has no readable target.
const ChallengeTarget _emptyTarget = ChallengeTarget(
  result: TrainingRunScore(score: 0, qsoCount: 0, correctCount: 0),
  effectiveDurationSeconds: 0,
);

/// The next session's challenge intent (design §6.2).
///
/// Like an armed replay it describes the armed session without touching the
/// operator's ordinary settings. It is mutually exclusive with an armed replay.
class PendingChallenge {
  new({
    required TrainingSession session,
    required TrainingSetup setup,
    required this.target,
    required this.armedAtUtc,
  }) : contestId = session.contestId,
       contestName = session.contestName,
       modeId = session.modeId,
       difficultyId = session.difficultyId,
       difficultySnapshot = session.difficultySnapshot,
       accentId = setup.accentId,
       durationMinutes = setup.durationMinutes,
       questionSeed = setup.seeds.questionSeed,
       audioSeed = setup.seeds.audioSeed,
       generation = setup.generation ?? TrainingGeneration.current;

  factory fromPayload(SharePayload payload, {DateTime? armedAtUtc}) {
    final canonical =
        ContestRegistry.canonicalId(payload.contestId) ?? payload.contestId;
    final definition = ContestRegistry.byIdOrNull(canonical);
    final version = payload.generatorVersion;
    final profile = payload.profile;
    final generation = version != null && profile != null && version > 0
        ? TrainingGeneration(generatorVersion: version, profile: profile)
        : TrainingGeneration.legacy;
    return PendingChallenge(
      session: TrainingSession(
        contestId: canonical,
        contestName: definition?.name ?? payload.contestId,
        modeId: payload.modeId,
        difficultyId: payload.difficultyId,
      ).withSnapshot(payload.difficultySnapshot),
      setup: TrainingSetup(
        seeds: TrainingSeeds(
          questionSeed: payload.questionSeed,
          audioSeed: payload.audioSeed,
        ),
        accentId: payload.accentId,
        durationMinutes: payload.durationMinutes,
        generation: generation,
      ),
      target: payload.toChallengeTarget(),
      armedAtUtc: armedAtUtc ?? DateTime.now().toUtc(),
    );
  }

  factory fromJson(Map<String, Object?> json) => PendingChallenge(
    session: TrainingSession(
      contestId: _stringOrEmpty(json['contestId']),
      contestName: _stringOrEmpty(json['contestName']),
      modeId: _stringOrEmpty(json['modeId']),
      difficultyId: _stringOrEmpty(json['difficultyId']),
    ).withSnapshot(DifficultySnapshot.fromJson(json['difficultySnapshot'])),
    setup: TrainingSetup(
      seeds: TrainingSeeds(
        questionSeed: _intOrZero(json['questionSeed']) & 0x7fffffff,
        audioSeed: _intOrZero(json['audioSeed']) & 0x7fffffff,
      ),
      accentId: _stringOrEmpty(json['accentId']),
      durationMinutes: _intOrDefault(
        json['durationMinutes'],
        1,
      ).clamp(SharePayload.minDurationMinutes, SharePayload.maxDurationMinutes),
      generation: _generationFromJson(json),
    ),
    target: _targetOrEmpty(json['target']),
    armedAtUtc: _parseDate(json['armedAtUtc']),
  );

  final String contestId;
  final String contestName;
  final String modeId;
  final String difficultyId;

  /// Effective difficulty carried by a v2 challenge, when present.
  final DifficultySnapshot? difficultySnapshot;
  final String accentId;
  final int durationMinutes;
  final int questionSeed;
  final int audioSeed;

  /// Opponent snapshot advertised by the challenge link.
  final ChallengeTarget target;
  final DateTime armedAtUtc;

  /// Generator identity advertised by the link; legacy links carry the
  /// incompatible sentinel so they are rejected before a run starts.
  final TrainingGeneration generation;

  bool get hasKnownContest => ContestRegistry.canonicalId(contestId) != null;

  bool get hasKnownMode =>
      const {'run', 'search-and-pounce', 'pileup'}.contains(modeId);

  bool get hasKnownDifficulty =>
      DifficultyPresetRegistry.isOfficialId(difficultyId) ||
      (difficultyId == DifficultyPresetRegistry.customId &&
          difficultySnapshot != null);

  bool get hasKnownAccent => IncomingAccent.isKnownId(accentId);

  bool get hasValidDuration =>
      durationMinutes >= SharePayload.minDurationMinutes &&
      durationMinutes <= SharePayload.maxDurationMinutes;

  Map<String, Object?> toJson() => {
    'contestId': contestId,
    'contestName': contestName,
    'modeId': modeId,
    'difficultyId': difficultyId,
    if (difficultySnapshot case final snapshot?)
      'difficultySnapshot': snapshot.toJson(),
    'accentId': accentId,
    'durationMinutes': durationMinutes,
    if (!generation.isLegacy) ...generation.toJson(),
    'questionSeed': questionSeed,
    'audioSeed': audioSeed,
    'target': target.toJson(),
    'armedAtUtc': armedAtUtc.toIso8601String(),
  };

  String encode() => jsonEncode(toJson());

  static String _stringOrEmpty(Object? value) => value is String ? value : '';

  static int _intOrZero(Object? value) => value == null ? 0 : value as int;

  static int _intOrDefault(Object? value, int fallback) =>
      value == null ? fallback : value as int;

  static ChallengeTarget _targetOrEmpty(Object? value) =>
      value is Map<String, Object?>
      ? ChallengeTarget.fromJson(value)
      : _emptyTarget;

  static DateTime _parseDate(Object? value) {
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed.toUtc();
    }
    return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }

  static TrainingGeneration _generationFromJson(Map<String, Object?> json) {
    final version = json['generatorVersion'];
    final profile = json['profile'];
    if (version is int &&
        version > 0 &&
        profile is String &&
        profile.isNotEmpty) {
      return TrainingGeneration(generatorVersion: version, profile: profile);
    }
    return TrainingGeneration.legacy;
  }
}
