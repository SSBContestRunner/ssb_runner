import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Raised when a `v1` share token is malformed, corrupt or out of range.
class SharePayloadException implements Exception {
  const SharePayloadException(this.message);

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

  const ShareEndReason(this.code);

  final String code;

  static ShareEndReason? fromCode(String? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return null;
  }

  /// Maps the internal end reason strings used by [ContestManager].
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
  const SharePayload({
    required this.contestId,
    required this.modeId,
    required this.difficultyId,
    required this.accentId,
    required this.questionSeed,
    required this.audioSeed,
    required this.durationMinutes,
    required this.score,
    required this.qsoCount,
    required this.correctCount,
    required this.callsignErrors,
    required this.exchangeErrors,
    required this.effectiveDurationSeconds,
    required this.endedAtUtc,
    this.duplicateCount = 0,
    this.pauseCount = 0,
    this.pausedSeconds = 0,
    this.callsign,
    this.appVersion,
    this.endReason,
    this.languageId,
    this.themeId,
    this.challengeTarget,
  });

  static const int protocolVersion = 1;

  /// Upper bound accepted by the decoder; far above the ~250 generated chars.
  static const int maxTokenLength = 1024;

  /// Hard limit for the inflated JSON, so a malicious token cannot be a bomb.
  static const int maxJsonBytes = 2048;

  static const int minDurationMinutes = 1;
  static const int maxDurationMinutes = 180;

  /// Tolerant parser used by the "paste challenge" entry: it accepts a whole
  /// battle report, a bare link, a web `?challenge=` link or a plain token.
  static final RegExp tokenPattern = RegExp(r'v1[:=]([A-Za-z0-9_-]{20,600})');

  final String contestId;
  final String modeId;
  final String difficultyId;
  final String accentId;
  final int questionSeed;
  final int audioSeed;
  final int durationMinutes;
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

  double get accuracy => qsoCount <= 0 ? 0 : correctCount / qsoCount;

  double get qsosPerHour => effectiveDurationSeconds <= 0
      ? 0
      : qsoCount * 3600 / effectiveDurationSeconds;

  /// Builds a payload from a finished review.
  ///
  /// [stationCallsign] is the operator's ordinary station callsign (the review
  /// does not store it). [includeCallsign] implements the privacy switch: the
  /// field is omitted from the payload entirely, not masked in the UI.
  factory SharePayload.fromReview(
    TrainingRunReview review, {
    required String languageId,
    required String themeId,
    required bool includeCallsign,
    required bool includeChallengeTarget,
    String? stationCallsign,
  }) {
    final metadata = review.metadata;
    final durationMinutes =
        metadata.configuredDurationMinutes ??
        ((review.duration.inSeconds / 60).ceil()).clamp(
          minDurationMinutes,
          maxDurationMinutes,
        );
    return SharePayload(
      contestId:
          ContestRegistry.canonicalId(metadata.contestId) ?? metadata.contestId,
      modeId: TrainingMode.fromId(metadata.modeId).id,
      difficultyId: TrainingDifficulty.fromId(metadata.difficultyId).id,
      accentId: metadata.accentId,
      questionSeed: metadata.questionSeed & 0x7fffffff,
      audioSeed: metadata.audioSeed & 0x7fffffff,
      durationMinutes: durationMinutes,
      score: review.score < 0 ? 0 : review.score,
      qsoCount: review.qsoCount,
      correctCount: review.correctCount,
      callsignErrors: review.callsignErrors,
      exchangeErrors: review.exchangeErrors,
      duplicateCount: review.duplicateCount,
      effectiveDurationSeconds: review.duration.inSeconds < 1
          ? 1
          : review.duration.inSeconds,
      pauseCount: review.pauseCount,
      pausedSeconds: review.pausedDuration.inSeconds,
      endedAtUtc: review.endedAt.toUtc(),
      callsign: includeCallsign ? sanitizeCallsign(stationCallsign) : null,
      appVersion: sanitizeAppVersion(
        metadata.appVersion.isNotEmpty ? metadata.appVersion : AppInfo.version,
      ),
      endReason: ShareEndReason.fromReviewReason(review.endReason),
      languageId: languageId,
      themeId: themeId,
      challengeTarget: includeChallengeTarget
          ? metadata.challengeTarget
          : null,
    );
  }

  /// The challenge snapshot this payload represents, for the VS settlement.
  ChallengeTarget toChallengeTarget() => ChallengeTarget(
    challengerCallsign: callsign,
    score: score,
    qsoCount: qsoCount,
    correctCount: correctCount,
    effectiveDurationSeconds: effectiveDurationSeconds,
    sourceAppVersion: appVersion,
  );

  Map<String, Object> toJson() => {
    'v': protocolVersion,
    'c': contestId,
    'm': modeId,
    'd': difficultyId,
    'a': accentId,
    'qs': questionSeed,
    'as': audioSeed,
    'dm': durationMinutes,
    'sc': score,
    'q': qsoCount,
    'ok': correctCount,
    'ce': callsignErrors,
    'ee': exchangeErrors,
    if (duplicateCount > 0) 'du': duplicateCount,
    'es': effectiveDurationSeconds,
    if (pauseCount > 0) 'pc': pauseCount,
    if (pausedSeconds > 0) 'ps': pausedSeconds,
    'ts': endedAtUtc.millisecondsSinceEpoch ~/ 1000,
    if (callsign != null && callsign!.isNotEmpty) 'cs': callsign!,
    if (appVersion != null && appVersion!.isNotEmpty) 'av': appVersion!,
    if (endReason != null) 'er': endReason!.code,
    'l': ?languageId,
    'th': ?themeId,
    if (challengeTarget != null) 'vs': challengeTarget!.toJson(),
  };

  /// Unpadded Base64URL token (`v1` value only, no prefix).
  String get token {
    final jsonBytes = utf8.encode(jsonEncode(toJson()));
    final raw = _deflateRaw(jsonBytes);
    return base64Url.encode(raw).replaceAll('=', '');
  }

  String shareUrl({String? baseUrl}) =>
      '${_baseUrl(baseUrl)}/#v1=$token';

  String saveUrl({String? baseUrl}) => '${shareUrl(baseUrl: baseUrl)}&m=save';

  /// Deep link into the desktop web trainer.
  String webChallengeUrl({String? appBaseUrl}) =>
      '${_webBaseUrl(appBaseUrl)}/?challenge=v1:$token';

  /// Text token that the desktop client or the web trainer accepts.
  String get challengeToken => 'SSB-CHALLENGE-v1:$token';

  factory SharePayload.decodeToken(String token) {
    final normalized = token.trim();
    if (normalized.isEmpty) {
      throw const SharePayloadException('empty token');
    }
    if (normalized.length > maxTokenLength) {
      throw const SharePayloadException('token too long');
    }
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(normalized)) {
      throw const SharePayloadException('invalid token characters');
    }

    final Uint8List compressed;
    try {
      compressed = base64Url.decode(base64Url.normalize(normalized));
    } catch (_) {
      throw const SharePayloadException('invalid base64url');
    }

    final Uint8List jsonBytes;
    try {
      jsonBytes = ZLibDecoder().decodeBytes(
        compressed,
        raw: true,
        maxOutputSize: maxJsonBytes,
      );
    } catch (_) {
      throw const SharePayloadException('invalid deflate stream');
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(jsonBytes));
    } catch (_) {
      throw const SharePayloadException('invalid json');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const SharePayloadException('payload is not an object');
    }
    return SharePayload._fromJson(decoded);
  }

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
    // A bare token (no `v1:` prefix) is accepted too, so pasting only the
    // Base64URL part still works.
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

  factory SharePayload._fromJson(Map<String, dynamic> json) {
    int requireInt(String key, {int min = 0, int? max}) {
      final value = json[key];
      if (value is! int) {
        throw SharePayloadException('missing or invalid "$key"');
      }
      if (value < min || (max != null && value > max)) {
        throw SharePayloadException('"$key" out of range');
      }
      return value;
    }

    String requireId(String key, Iterable<String> allowed) {
      final value = json[key];
      if (value is! String || !allowed.contains(value)) {
        throw SharePayloadException('invalid "$key"');
      }
      return value;
    }

    String? optionalString(String key, {int maxLength = 24}) {
      final value = json[key];
      if (value == null) return null;
      if (value is! String || value.length > maxLength) {
        throw SharePayloadException('invalid "$key"');
      }
      return value;
    }

    if (json['v'] != protocolVersion) {
      throw const SharePayloadException('unsupported protocol version');
    }

    final contestId = requireId(
      'c',
      ContestRegistry.all.map((definition) => definition.id),
    );
    final modeId = requireId('m', TrainingMode.values.map((mode) => mode.id));
    final difficultyId = requireId(
      'd',
      TrainingDifficulty.values.map((difficulty) => difficulty.id),
    );
    final accentId = requireId(
      'a',
      IncomingAccent.values.map((accent) => accent.id),
    );

    final questionSeed = requireInt('qs', max: 0x7fffffff);
    final audioSeed = requireInt('as', max: 0x7fffffff);
    final durationMinutes = requireInt(
      'dm',
      min: minDurationMinutes,
      max: maxDurationMinutes,
    );
    final score = requireInt('sc');
    final qsoCount = requireInt('q', min: 1);
    final correctCount = requireInt('ok', max: qsoCount);
    final callsignErrors = requireInt('ce', max: qsoCount);
    final exchangeErrors = requireInt('ee', max: qsoCount);
    final effectiveDurationSeconds = requireInt('es', min: 1);
    final endedAtSeconds = requireInt('ts');

    final duplicateCount = json['du'] == null ? 0 : requireInt('du');
    final pauseCount = json['pc'] == null ? 0 : requireInt('pc');
    final pausedSeconds = json['ps'] == null ? 0 : requireInt('ps');

    final callsign = optionalString('cs', maxLength: 16);
    if (callsign != null && !RegExp(r'^[A-Z0-9/-]+$').hasMatch(callsign)) {
      throw const SharePayloadException('invalid "cs"');
    }
    final appVersion = optionalString('av');
    final languageId = optionalString('l', maxLength: 8);
    final themeId = optionalString('th', maxLength: 1);
    if (themeId != null && themeId != 'l' && themeId != 'd') {
      throw const SharePayloadException('invalid "th"');
    }

    final vsRaw = json['vs'];
    ChallengeTarget? challengeTarget;
    if (vsRaw != null) {
      if (vsRaw is! Map<String, dynamic>) {
        throw const SharePayloadException('invalid "vs"');
      }
      challengeTarget = ChallengeTarget.fromJson(vsRaw);
      if (challengeTarget.score < 0 ||
          challengeTarget.qsoCount < 0 ||
          challengeTarget.correctCount < 0 ||
          challengeTarget.correctCount > challengeTarget.qsoCount ||
          challengeTarget.effectiveDurationSeconds < 0) {
        throw const SharePayloadException('invalid "vs" values');
      }
    }

    return SharePayload(
      contestId: contestId,
      modeId: modeId,
      difficultyId: difficultyId,
      accentId: accentId,
      questionSeed: questionSeed,
      audioSeed: audioSeed,
      durationMinutes: durationMinutes,
      score: score,
      qsoCount: qsoCount,
      correctCount: correctCount,
      callsignErrors: callsignErrors,
      exchangeErrors: exchangeErrors,
      duplicateCount: duplicateCount,
      effectiveDurationSeconds: effectiveDurationSeconds,
      pauseCount: pauseCount,
      pausedSeconds: pausedSeconds,
      endedAtUtc: DateTime.fromMillisecondsSinceEpoch(
        endedAtSeconds * 1000,
        isUtc: true,
      ),
      callsign: callsign,
      appVersion: appVersion,
      endReason: ShareEndReason.fromCode(optionalString('er', maxLength: 1)),
      languageId: languageId,
      themeId: themeId,
      challengeTarget: challengeTarget,
    );
  }

  static String? sanitizeCallsign(String? value) {
    if (value == null) return null;
    final normalized = value.trim().toUpperCase();
    if (normalized.isEmpty) return null;
    final cleaned = normalized.replaceAll(RegExp(r'[^A-Z0-9/-]'), '');
    final truncated = cleaned.length > 16 ? cleaned.substring(0, 16) : cleaned;
    return truncated.isEmpty ? null : truncated;
  }

  static String? sanitizeAppVersion(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return trimmed.length > 24 ? trimmed.substring(0, 24) : trimmed;
  }

  static String _baseUrl(String? override) {
    final raw = (override ?? AppInfo.shareBaseUri).trim().replaceAll(
      RegExp(r'/+$'),
      '',
    );
    return raw.isEmpty ? 'https://s.ssbrunner.com' : raw;
  }

  static String _webBaseUrl(String? override) {
    final raw = (override ?? AppInfo.webBaseUrl).trim().replaceAll(
      RegExp(r'/+$'),
      '',
    );
    return raw.isEmpty ? 'https://app.ssbrunner.com' : raw;
  }

  /// Raw deflate (RFC 1951) at level 6.
  ///
  /// The public `archive` encoder always writes a zlib wrapper, so the 2-byte
  /// header and the 4-byte Adler-32 trailer are removed here. Both the native
  /// and web implementations write exactly that layout.
  static Uint8List _deflateRaw(List<int> jsonBytes) {
    final zlib = ZLibEncoder().encodeBytes(jsonBytes, level: 6);
    if (zlib.length > 6 &&
        (zlib[0] & 0x0f) == 8 &&
        (zlib[0] * 256 + zlib[1]) % 31 == 0) {
      return Uint8List.sublistView(zlib, 2, zlib.length - 4);
    }
    return zlib;
  }
}
