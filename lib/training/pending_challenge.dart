import 'dart:convert';

import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/share_payload.dart';

/// The next session's challenge intent (design §6.2).
///
/// Like an armed replay it describes the armed session without touching the
/// operator's ordinary settings. It is mutually exclusive with an armed replay.
class PendingChallenge {
  const PendingChallenge({
    required this.contestId,
    required this.contestName,
    required this.modeId,
    required this.difficultyId,
    required this.accentId,
    required this.durationMinutes,
    required this.questionSeed,
    required this.audioSeed,
    required this.target,
    required this.armedAtUtc,
  });

  final String contestId;
  final String contestName;
  final String modeId;
  final String difficultyId;
  final String accentId;
  final int durationMinutes;
  final int questionSeed;
  final int audioSeed;

  /// Opponent snapshot advertised by the challenge link.
  final ChallengeTarget target;
  final DateTime armedAtUtc;

  factory PendingChallenge.fromPayload(
    SharePayload payload, {
    DateTime? armedAtUtc,
  }) {
    final canonical =
        ContestRegistry.canonicalId(payload.contestId) ?? payload.contestId;
    final definition = ContestRegistry.byIdOrNull(canonical);
    return PendingChallenge(
      contestId: canonical,
      contestName: definition?.name ?? payload.contestId,
      modeId: payload.modeId,
      difficultyId: payload.difficultyId,
      accentId: payload.accentId,
      durationMinutes: payload.durationMinutes,
      questionSeed: payload.questionSeed,
      audioSeed: payload.audioSeed,
      target: payload.toChallengeTarget(),
      armedAtUtc: armedAtUtc ?? DateTime.now().toUtc(),
    );
  }

  bool get hasKnownContest => ContestRegistry.canonicalId(contestId) != null;

  bool get hasKnownMode =>
      const {'run', 'search-and-pounce', 'pileup'}.contains(modeId);

  bool get hasKnownDifficulty =>
      const {'beginner', 'standard', 'advanced'}.contains(difficultyId);

  bool get hasKnownAccent =>
      const {'auto', 'us', 'uk', 'jp', 'ru', 'in'}.contains(accentId);

  bool get hasValidDuration =>
      durationMinutes >= SharePayload.minDurationMinutes &&
      durationMinutes <= SharePayload.maxDurationMinutes;

  Map<String, Object?> toJson() => {
    'contestId': contestId,
    'contestName': contestName,
    'modeId': modeId,
    'difficultyId': difficultyId,
    'accentId': accentId,
    'durationMinutes': durationMinutes,
    'questionSeed': questionSeed,
    'audioSeed': audioSeed,
    'target': target.toJson(),
    'armedAtUtc': armedAtUtc.toIso8601String(),
  };

  String encode() => jsonEncode(toJson());

  factory PendingChallenge.fromJson(Map<String, dynamic> json) {
    final targetRaw = json['target'];
    final target = targetRaw is Map<String, dynamic>
        ? ChallengeTarget.fromJson(targetRaw)
        : const ChallengeTarget(
            score: 0,
            qsoCount: 0,
            correctCount: 0,
            effectiveDurationSeconds: 0,
          );
    final duration = json['durationMinutes'] as int? ?? 1;
    return PendingChallenge(
      contestId: _stringOrEmpty(json['contestId']),
      contestName: _stringOrEmpty(json['contestName']),
      modeId: _stringOrEmpty(json['modeId']),
      difficultyId: _stringOrEmpty(json['difficultyId']),
      accentId: _stringOrEmpty(json['accentId']),
      durationMinutes: duration
          .clamp(
            SharePayload.minDurationMinutes,
            SharePayload.maxDurationMinutes,
          )
          .toInt(),
      questionSeed: (json['questionSeed'] as int? ?? 0) & 0x7fffffff,
      audioSeed: (json['audioSeed'] as int? ?? 0) & 0x7fffffff,
      target: target,
      armedAtUtc: _parseDate(json['armedAtUtc']),
    );
  }

  static String _stringOrEmpty(Object? value) =>
      value is String ? value : '';

  static DateTime _parseDate(Object? value) {
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed.toUtc();
    }
    return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }
}
