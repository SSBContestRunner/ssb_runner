part of 'session_review.dart';

/// The decoded JSON object of a stored review.
Map<String, Object?> _jsonObject(Object? value) =>
    (value as Map<String, Object?>?)!;

/// An `int` field, defaulting to zero when absent.
///
/// A present value of another type still throws, exactly like the previous
/// `as int?` based decoder, so a corrupt recording cannot silently become a
/// zero score.
int _jsonInt(Object? value) => (value as int?) ?? 0;

/// A required `int` field.
int _jsonRequiredInt(Object? value) => (value as int?)!;

/// An optional `int` field.
int? _jsonOptionalInt(Object? value) => value as int?;

/// A required `String` field.
String _jsonRequiredText(Object? value) => (value as String?)!;

/// A `String` field with a fallback for absent values.
String _jsonTextOr(Object? value, String fallback) =>
    (value as String?) ?? fallback;

/// A trimmed, non-empty `String` field, or null.
String? _optionalText(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// A recorded pile-up caller list.
List<String> _jsonStringList(Object? value) {
  if (value is! List<Object?>) return const [];
  return value.cast<String>().toList();
}

/// A recorded pile-up exchange table.
Map<String, String> _jsonStringMap(Object? value) {
  if (value is! Map<String, Object?>) return const {};
  return {
    for (final entry in value.entries) entry.key: (entry.value as String?)!,
  };
}

ChallengeTarget? _challengeTargetOrNull(Object? value) =>
    value is Map<String, Object?> ? ChallengeTarget.fromJson(value) : null;

RankedRunSummary? _rankedFromJson(Object? value) =>
    value is Map<String, Object?> ? RankedRunSummary.fromJson(value) : null;

TrainingGeneration? _generationFromJson(Map<String, Object?> json) =>
    TrainingGeneration.fromJson({
      'generatorVersion': json['generatorVersion'],
      'profile': json['profile'],
    });

TrainingRunMetadata _metadataFromJson(
  Map<String, Object?> json,
  int legacySeed,
) => TrainingRunMetadata(
  session: TrainingSession(
    contestId: _jsonRequiredText(json['contestId']),
    contestName: _jsonRequiredText(json['contestName']),
    modeId: _jsonRequiredText(json['modeId']),
    difficultyId: _jsonRequiredText(json['difficultyId']),
  ).withSnapshot(DifficultySnapshot.fromJson(json['difficultySnapshot'])),
  environment: TrainingRunEnvironment(
    seeds: TrainingSeeds(
      questionSeed: _jsonOptionalInt(json['questionSeed']) ?? legacySeed,
      audioSeed: _jsonOptionalInt(json['audioSeed']) ?? legacySeed,
    ),
    accentId: _jsonTextOr(json['accentId'], 'auto'),
    configuredDurationMinutes: _jsonOptionalInt(
      json['configuredDurationMinutes'],
    ),
    generation: _generationFromJson(json),
  ),
  start: TrainingRunStart(
    runId: _jsonRequiredText(json['runId']),
    startedAt: DateTime.parse(_jsonRequiredText(json['startedAt'])),
    appVersion: _jsonTextOr(json['appVersion'], ''),
  ),
  challengeTarget: _challengeTargetOrNull(json['challengeTarget']),
);

TrainingRunTally _tallyFromJson(Map<String, Object?> json) => TrainingRunTally(
  score: TrainingRunScore(
    score: _jsonRequiredInt(json['score']),
    qsoCount: _jsonRequiredInt(json['qsoCount']),
    correctCount: _jsonRequiredInt(json['correctCount']),
  ),
  errors: TrainingRunErrors(
    callsignErrors: _jsonRequiredInt(json['callsignErrors']),
    exchangeErrors: _jsonRequiredInt(json['exchangeErrors']),
  ),
  duplicateCount: _jsonInt(json['duplicateCount']),
);

TrainingRunTiming _timingFromJson(Map<String, Object?> json) =>
    TrainingRunTiming(
      endedAt: DateTime.parse(_jsonRequiredText(json['endedAt'])),
      endReason: _jsonTextOr(json['endReason'], 'stopped'),
      pauseCount: _jsonInt(json['pauseCount']),
      pausedDuration: Duration(
        milliseconds: _jsonInt(json['pausedDurationMs']),
      ),
    );
