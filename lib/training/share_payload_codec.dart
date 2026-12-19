part of 'share_payload.dart';

/// The contest identity of a review, canonicalised through the registry.
ShareSession _shareSession(TrainingRunReview review) {
  final metadata = review.metadata;
  return ShareSession(
    contestId:
        ContestRegistry.canonicalId(metadata.contestId) ?? metadata.contestId,
    modeId: TrainingMode.fromId(metadata.modeId).id,
    difficultyId: TrainingDifficulty.fromId(metadata.difficultyId).id,
  );
}

/// The environment of a review: seeds, accent and its locked duration.
TrainingSetup _shareSetup(TrainingRunReview review) {
  final metadata = review.metadata;
  final durationMinutes =
      metadata.configuredDurationMinutes ??
      (review.duration.inSeconds / 60).ceil().clamp(
        SharePayload.minDurationMinutes,
        SharePayload.maxDurationMinutes,
      );
  return TrainingSetup(
    seeds: TrainingSeeds(
      questionSeed: metadata.questionSeed & 0x7fffffff,
      audioSeed: metadata.audioSeed & 0x7fffffff,
    ),
    accentId: metadata.accentId,
    durationMinutes: durationMinutes,
    generation: metadata.generation,
  );
}

/// The numbers of a review, honouring the operator's privacy switches.
ShareResult _shareResult(
  TrainingRunReview review, {
  required SharePreferences preferences,
}) {
  final seconds = review.duration.inSeconds;
  return ShareResult(
    tally: TrainingRunTally(
      score: TrainingRunScore(
        score: review.score < 0 ? 0 : review.score,
        qsoCount: review.qsoCount,
        correctCount: review.correctCount,
      ),
      errors: TrainingRunErrors(
        callsignErrors: review.callsignErrors,
        exchangeErrors: review.exchangeErrors,
      ),
      duplicateCount: review.duplicateCount,
    ),
    effectiveDurationSeconds: seconds < 1 ? 1 : seconds,
    timing: ShareTiming(
      endedAtUtc: review.endedAt.toUtc(),
      pauseCount: review.pauseCount,
      pausedSeconds: review.pausedDuration.inSeconds,
    ),
    challengeTarget: preferences.includeChallengeTarget
        ? review.metadata.challengeTarget
        : null,
  );
}

/// The provenance of a review: station, version, end reason and display.
ShareOrigin _shareOrigin(
  TrainingRunReview review, {
  required SharePreferences preferences,
  String? stationCallsign,
}) {
  final metadata = review.metadata;
  return ShareOrigin(
    presentation: SharePresentation(
      languageId: preferences.languageId,
      themeId: preferences.themeId,
    ),
    callsign: preferences.includeCallsign
        ? SharePayload.sanitizeCallsign(stationCallsign)
        : null,
    appVersion: SharePayload.sanitizeAppVersion(
      metadata.appVersion.isNotEmpty ? metadata.appVersion : AppInfo.version,
    ),
    endReason: ShareEndReason.fromReviewReason(review.endReason),
  );
}

/// Trims and validates the character layout of a pasted token.
String _normalizeToken(String token) {
  final normalized = token.trim();
  if (normalized.isEmpty) {
    throw const SharePayloadException('empty token');
  }
  if (normalized.length > SharePayload.maxTokenLength) {
    throw const SharePayloadException('token too long');
  }
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(normalized)) {
    throw const SharePayloadException('invalid token characters');
  }
  return normalized;
}

/// Base64URL-decodes and inflates a token into its JSON bytes.
Uint8List _inflateToken(String normalized) {
  final Uint8List compressed;
  try {
    compressed = base64Url.decode(base64Url.normalize(normalized));
  } on Object catch (_) {
    throw const SharePayloadException('invalid base64url');
  }
  try {
    return const ZLibDecoder().decodeBytes(
      compressed,
      raw: true,
      maxOutputSize: SharePayload.maxJsonBytes,
    );
  } on Object catch (_) {
    throw const SharePayloadException('invalid deflate stream');
  }
}

/// Parses inflated bytes into a JSON object.
Map<String, Object?> _decodeJsonObject(Uint8List jsonBytes) {
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(jsonBytes));
  } on Object catch (_) {
    throw const SharePayloadException('invalid json');
  }
  if (decoded is! Map<String, Object?>) {
    throw const SharePayloadException('payload is not an object');
  }
  return decoded;
}

/// Validates the protocol version and builds a payload from its JSON object.
SharePayload _payloadFromJson(Map<String, Object?> json) {
  if (json['v'] != SharePayload.protocolVersion) {
    throw const SharePayloadException('unsupported protocol version');
  }

  final qsoCount = _requireInt(json, 'q', min: 1);
  final callsign = _optionalString(json, 'cs', maxLength: 16);
  _requireValidCallsign(callsign);
  final themeId = _optionalString(json, 'th', maxLength: 1);
  _requireValidTheme(themeId);

  return SharePayload(
    session: _sessionFromJson(json),
    setup: _setupFromJson(json),
    result: _resultFromJson(json, qsoCount: qsoCount),
    origin: _originFromJson(json, callsign: callsign, themeId: themeId),
  );
}

ShareSession _sessionFromJson(Map<String, Object?> json) => ShareSession(
  contestId: _requireId(
    json,
    'c',
    ContestRegistry.all.map((definition) => definition.id),
  ),
  modeId: _requireId(json, 'm', TrainingMode.values.map((mode) => mode.id)),
  difficultyId: _requireId(
    json,
    'd',
    TrainingDifficulty.values.map((difficulty) => difficulty.id),
  ),
);

TrainingSetup _setupFromJson(Map<String, Object?> json) => TrainingSetup(
  seeds: TrainingSeeds(
    questionSeed: _requireInt(json, 'qs', max: 0x7fffffff),
    audioSeed: _requireInt(json, 'as', max: 0x7fffffff),
  ),
  accentId: _requireId(
    json,
    'a',
    IncomingAccent.values.map((accent) => accent.id),
  ),
  durationMinutes: _requireInt(
    json,
    'dm',
    min: SharePayload.minDurationMinutes,
    max: SharePayload.maxDurationMinutes,
  ),
  generation: _setupGenerationFromJson(json),
);

TrainingGeneration? _setupGenerationFromJson(Map<String, Object?> json) {
  final version = json['gv'];
  final profile = json['pf'];
  if (version == null && profile == null) return null;
  if (version is! int || version <= 0) {
    throw const SharePayloadException('invalid "gv"');
  }
  if (profile is! String || profile.isEmpty) {
    throw const SharePayloadException('invalid "pf"');
  }
  return TrainingGeneration(generatorVersion: version, profile: profile);
}

ShareResult _resultFromJson(
  Map<String, Object?> json, {
  required int qsoCount,
}) => ShareResult(
  tally: TrainingRunTally(
    score: TrainingRunScore(
      score: _requireInt(json, 'sc'),
      qsoCount: qsoCount,
      correctCount: _requireInt(json, 'ok', max: qsoCount),
    ),
    errors: TrainingRunErrors(
      callsignErrors: _requireInt(json, 'ce', max: qsoCount),
      exchangeErrors: _requireInt(json, 'ee', max: qsoCount),
    ),
    duplicateCount: _optionalInt(json, 'du'),
  ),
  effectiveDurationSeconds: _requireInt(json, 'es', min: 1),
  timing: ShareTiming(
    endedAtUtc: DateTime.fromMillisecondsSinceEpoch(
      _requireInt(json, 'ts') * 1000,
      isUtc: true,
    ),
    pauseCount: _optionalInt(json, 'pc'),
    pausedSeconds: _optionalInt(json, 'ps'),
  ),
  challengeTarget: _parseChallengeTarget(json['vs']),
);

ShareOrigin _originFromJson(
  Map<String, Object?> json, {
  required String? callsign,
  required String? themeId,
}) => ShareOrigin(
  callsign: callsign,
  appVersion: _optionalString(json, 'av'),
  endReason: ShareEndReason.fromCode(_optionalString(json, 'er', maxLength: 1)),
  presentation: SharePresentation(
    languageId: _optionalString(json, 'l', maxLength: 8),
    themeId: themeId,
  ),
);

void _requireValidCallsign(String? callsign) {
  if (callsign != null && !RegExp(r'^[A-Z0-9/-]+$').hasMatch(callsign)) {
    throw const SharePayloadException('invalid "cs"');
  }
}

void _requireValidTheme(String? themeId) {
  if (themeId == null) return;
  if (themeId != 'l' && themeId != 'd') {
    throw const SharePayloadException('invalid "th"');
  }
}

int _requireInt(
  Map<String, Object?> json,
  String key, {
  int min = 0,
  int? max,
}) {
  final value = json[key];
  if (value is! int) {
    throw SharePayloadException('missing or invalid "$key"');
  }
  if (value < min || (max != null && value > max)) {
    throw SharePayloadException('"$key" out of range');
  }
  return value;
}

int _optionalInt(Map<String, Object?> json, String key) =>
    json[key] == null ? 0 : _requireInt(json, key);

String _requireId(
  Map<String, Object?> json,
  String key,
  Iterable<String> allowed,
) {
  final value = json[key];
  if (value is! String || !allowed.contains(value)) {
    throw SharePayloadException('invalid "$key"');
  }
  return value;
}

String? _optionalString(
  Map<String, Object?> json,
  String key, {
  int maxLength = 24,
}) {
  final value = json[key];
  if (value == null) return null;
  if (value is! String || value.length > maxLength) {
    throw SharePayloadException('invalid "$key"');
  }
  return value;
}

ChallengeTarget? _parseChallengeTarget(Object? vsRaw) {
  if (vsRaw == null) return null;
  if (vsRaw is! Map<String, Object?>) {
    throw const SharePayloadException('invalid "vs"');
  }
  final target = ChallengeTarget.fromJson(vsRaw);
  _requireValidTarget(target);
  return target;
}

void _requireValidTarget(ChallengeTarget target) {
  if (target.score < 0 || target.qsoCount < 0 || target.correctCount < 0) {
    throw const SharePayloadException('invalid "vs" values');
  }
  if (target.correctCount > target.qsoCount ||
      target.effectiveDurationSeconds < 0) {
    throw const SharePayloadException('invalid "vs" values');
  }
}
