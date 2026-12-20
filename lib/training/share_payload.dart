import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/training/share_payload_types.dart';

part 'share_payload_codec.dart';
part 'share_payload_encoding.dart';
part 'share_payload_review_codec.dart';
part 'share_payload_token_codec.dart';

/// Raised when a share token (`v1` or `v2`) is malformed, corrupt or out of
/// range.
class SharePayloadException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => 'SharePayloadException: $message';
}

/// End reason short codes carried by the payload (`er`).
enum ShareEndReason {
  timer('t'),
  stopped('s'),
  callsignPoolExhausted('e'),
  replayCompleted('r');

  new(this.code);

  final String code;

  static ShareEndReason? fromCode(String? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }

  /// Maps the internal end reason strings used by `ContestManager`.
  static ShareEndReason fromReviewReason(String reason) => switch (reason) {
    'duration_elapsed' => timer,
    'callsign_pool_exhausted' => callsignPoolExhausted,
    'replay_completed' => replayCompleted,
    _ => stopped,
  };
}

/// The stateless `v1` share payload (design §3).
///
/// A single compact JSON object is deflated (RFC 1951, level 6) and encoded as
/// unpadded Base64URL. The same token drives the poster QR code, the share
/// link, the `?challenge=` deep link and the text challenge token.
class SharePayload {
  /// The grouped arguments are unpacked into the flat fields below, which are
  /// the read API of a payload; four parameters are all the strict gates allow
  /// (docs/design/quality_gates_strict.md §3).
  new({
    required ShareSession session,
    required TrainingSetup setup,
    required ShareResult result,
    required ShareOrigin origin,
  }) : contestId = session.contestId,
       modeId = session.modeId,
       difficultyId = session.difficultyId,
       difficultySnapshot = session.difficultySnapshot,
       accentId = setup.accentId,
       questionSeed = setup.seeds.questionSeed,
       audioSeed = setup.seeds.audioSeed,
       durationMinutes = setup.durationMinutes,
       generatorVersion = setup.generation?.generatorVersion,
       profile = setup.generation?.profile,
       score = result.tally.score.score,
       qsoCount = result.tally.score.qsoCount,
       correctCount = result.tally.score.correctCount,
       callsignErrors = result.tally.errors.callsignErrors,
       exchangeErrors = result.tally.errors.exchangeErrors,
       duplicateCount = result.tally.duplicateCount,
       effectiveDurationSeconds = result.effectiveDurationSeconds,
       pauseCount = result.timing.pauseCount,
       pausedSeconds = result.timing.pausedSeconds,
       endedAtUtc = result.timing.endedAtUtc,
       challengeTarget = result.challengeTarget,
       callsign = origin.callsign,
       appVersion = origin.appVersion,
       endReason = origin.endReason,
       languageId = origin.presentation.languageId,
       themeId = origin.presentation.themeId;

  /// Builds a payload from a finished review.
  ///
  /// [preferences] carries the display language, theme and the two privacy
  /// switches: the callsign and the opponent snapshot are omitted from the
  /// payload entirely, not masked in the UI.
  factory fromReview(
    TrainingRunReview review, {
    required SharePreferences preferences,
    String? stationCallsign,
  }) => SharePayload(
    session: _shareSession(review),
    setup: _shareSetup(review),
    result: _shareResult(review, preferences: preferences),
    origin: _shareOrigin(
      review,
      preferences: preferences,
      stationCallsign: stationCallsign,
    ),
  );

  factory decodeToken(String token) => _payloadFromJson(
    _decodeJsonObject(_inflateToken(_normalizeToken(token))),
    expectedVersion: _tokenVersionPrefix(token),
  );

  final String contestId;
  final String modeId;
  final String difficultyId;

  /// Complete effective configuration of a `v2` payload, or null on `v1`.
  final DifficultySnapshot? difficultySnapshot;
  final String accentId;
  final int questionSeed;
  final int audioSeed;
  final int durationMinutes;

  /// Generator identity; null on legacy links that predate version pinning.
  final int? generatorVersion;
  final String? profile;
  final int score;
  final int qsoCount;
  final int correctCount;
  final int callsignErrors;
  final int exchangeErrors;
  final int duplicateCount;
  final int effectiveDurationSeconds;
  final int pauseCount;
  final int pausedSeconds;
  final DateTime endedAtUtc;
  final String? callsign;
  final String? appVersion;
  final ShareEndReason? endReason;
  final String? languageId;
  final String? themeId;
  final ChallengeTarget? challengeTarget;

  int get version => protocolVersion;

  /// `v1` is only used for official baseline presets that still behave exactly
  /// like the legacy protocol; custom or changed semantics require `v2`.
  int get protocolVersion {
    final snapshot = difficultySnapshot;
    if (difficultyId == DifficultyPresetRegistry.customId) {
      return v2ProtocolVersion;
    }
    final preset = DifficultyPresetRegistry.presetForId(difficultyId);
    if (preset == null) return v2ProtocolVersion;
    if (snapshot != null && snapshot.config != preset.config) {
      return v2ProtocolVersion;
    }
    return DifficultyVersions.supportsLegacyShare
        ? v1ProtocolVersion
        : v2ProtocolVersion;
  }

  double get accuracy => qsoCount <= 0 ? 0 : correctCount / qsoCount;

  double get qsosPerHour => effectiveDurationSeconds <= 0
      ? 0
      : qsoCount * 3600 / effectiveDurationSeconds;

  /// The challenge snapshot this payload represents, for the VS settlement.
  ChallengeTarget toChallengeTarget() => ChallengeTarget(
    result: TrainingRunScore(
      score: score,
      qsoCount: qsoCount,
      correctCount: correctCount,
    ),
    effectiveDurationSeconds: effectiveDurationSeconds,
    challengerCallsign: callsign,
    sourceAppVersion: appVersion,
  );

  /// Extracts the first decodable token from free-form text, or null.
  static SharePayload? tryExtract(String text) {
    for (final match in tokenPattern.allMatches(text)) {
      final token = match.group(1);
      if (token == null) continue;
      try {
        return SharePayload.decodeToken(token);
      } on SharePayloadException {
        continue;
      }
    }
    // A bare token (no `v1:`/`v2:` prefix) is accepted too, so pasting only
    // the Base64URL part still works.
    final candidate = text.trim();
    if (candidate.length >= 20 &&
        candidate.length <= maxTokenLength &&
        RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(candidate)) {
      try {
        return SharePayload.decodeToken(candidate);
      } on SharePayloadException {
        return null;
      }
    }
    return null;
  }

  static String? sanitizeCallsign(String? value) {
    if (value == null) return null;
    final normalized = value.trim().toUpperCase();
    if (normalized.isEmpty) return null;
    final cleaned = normalized.replaceAll(RegExp('[^A-Z0-9/-]'), '');
    final truncated = cleaned.length > 16 ? cleaned.substring(0, 16) : cleaned;
    return truncated.isEmpty ? null : truncated;
  }

  static String? sanitizeAppVersion(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return trimmed.length > 24 ? trimmed.substring(0, 24) : trimmed;
  }

  static const int v1ProtocolVersion = 1;
  static const int v2ProtocolVersion = 2;

  /// Upper bound accepted by the decoder; covers the largest v2 payloads.
  static const int maxTokenLength = 1024;

  /// Hard limit for the inflated JSON, so a malicious token cannot be a bomb.
  static const int maxJsonBytes = 2048;

  static const int minDurationMinutes = 1;
  static const int maxDurationMinutes = 180;

  /// Tolerant parser used by the "paste challenge" entry: it accepts a whole
  /// battle report, a bare link, a web `?challenge=` link or a plain token.
  static final RegExp tokenPattern = RegExp(
    'v[12][:=]([A-Za-z0-9_-]{20,$maxTokenLength})',
  );
}
