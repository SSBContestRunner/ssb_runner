part of 'share_payload.dart';

/// Validates the protocol version and builds a payload from its JSON object.
SharePayload _payloadFromJson(
  Map<String, Object?> json, {
  int? expectedVersion,
}) {
  final version = json['v'];
  if (version is! int ||
      (version != SharePayload.v1ProtocolVersion &&
          version != SharePayload.v2ProtocolVersion)) {
    throw const SharePayloadException('unsupported protocol version');
  }
  if (expectedVersion != null && expectedVersion != version) {
    throw const SharePayloadException('protocol marker mismatch');
  }

  final qsoCount = _requireInt(json, 'q', min: 1);
  final callsign = _optionalString(json, 'cs', maxLength: 16);
  _requireValidCallsign(callsign);
  final themeId = _optionalString(json, 'th', maxLength: 1);
  _requireValidTheme(themeId);

  return SharePayload(
    session: _sessionFromJson(json, version),
    setup: _setupFromJson(json),
    result: _resultFromJson(json, qsoCount: qsoCount),
    origin: _originFromJson(json, callsign: callsign, themeId: themeId),
  );
}

ShareSession _sessionFromJson(Map<String, Object?> json, int protocol) {
  final contestId = _requireId(
    json,
    'c',
    ContestRegistry.all.map((definition) => definition.id),
  );
  final modeId = _requireId(
    json,
    'm',
    TrainingMode.values.map((mode) => mode.id),
  );
  final difficultyId = _requireDifficultyId(json, protocol);
  final snapshot = protocol == SharePayload.v2ProtocolVersion
      ? _difficultySnapshotFromJson(
          json,
          difficultyId: difficultyId,
          modeId: modeId,
        )
      : null;
  return ShareSession(
    contestId: contestId,
    modeId: modeId,
    difficultyId: difficultyId,
    difficultySnapshot: snapshot,
  );
}

String _requireDifficultyId(Map<String, Object?> json, int protocol) {
  final value = json['d'];
  if (value is! String) {
    throw const SharePayloadException('invalid "d"');
  }
  if (DifficultyPresetRegistry.isOfficialId(value)) return value;
  if (protocol == SharePayload.v2ProtocolVersion &&
      value == DifficultyPresetRegistry.customId) {
    return value;
  }
  throw const SharePayloadException('invalid "d"');
}

/// Rebuilds and validates the `v2` difficulty snapshot. A missing field, a
/// newer behaviour version, a fingerprint mismatch or a snapshot that does
/// not match its identity rejects the whole payload.
DifficultySnapshot _difficultySnapshotFromJson(
  Map<String, Object?> json, {
  required String difficultyId,
  required String modeId,
}) {
  final mappingVersion = json['mv'];
  final timingVersion = json['tv'];
  if (mappingVersion != DifficultyMapping.version ||
      timingVersion != DifficultyVersions.timingAlgorithm) {
    throw const SharePayloadException('unsupported difficulty version');
  }
  final snapshot = DifficultySnapshot.fromJson(<String, Object?>{
    'fp': json['fp'],
    'c': json['df'],
  });
  if (snapshot == null) {
    throw const SharePayloadException('invalid difficulty config');
  }
  _requireTimingTierConsistent(json, snapshot.config);
  final restored = restoreSessionDifficulty(
    difficultyId: difficultyId,
    modeId: modeId,
    snapshot: snapshot,
  );
  if (restored == null) {
    throw const SharePayloadException('invalid difficulty config');
  }
  return DifficultySnapshot.capture(restored);
}

/// Optional timing range/derivation fields, when present, must agree with the
/// overlap tier carried by the config.
void _requireTimingTierConsistent(
  Map<String, Object?> json,
  DifficultyConfig config,
) {
  final overlap = config.pileup.layout.overlap;
  if (json.containsKey('tmin') && json['tmin'] != overlap.minGapMs) {
    throw const SharePayloadException('invalid timing tier');
  }
  if (json.containsKey('tmax') && json['tmax'] != overlap.maxGapMs) {
    throw const SharePayloadException('invalid timing tier');
  }
  if (json.containsKey('tid') && json['tid'] != overlap.derivationId) {
    throw const SharePayloadException('invalid timing tier');
  }
}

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
