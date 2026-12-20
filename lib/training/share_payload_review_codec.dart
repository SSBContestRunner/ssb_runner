part of 'share_payload.dart';

/// The contest identity of a review, canonicalised through the registry.
///
/// Official presets keep their id. A valid custom snapshot travels as a `v2`
/// snapshot; anything unrecognisable or unusable falls back to the standard
/// baseline, matching the legacy behaviour for unknown ids.
ShareSession _shareSession(TrainingRunReview review) {
  final metadata = review.metadata;
  final modeId = TrainingMode.fromId(metadata.modeId).id;
  final difficultyId = metadata.difficultyId;
  final snapshot = metadata.difficultySnapshot;
  DifficultySnapshot? usableSnapshot;
  var resolvedId = DifficultyPresetRegistry.defaultId;
  if (difficultyId == DifficultyPresetRegistry.customId || snapshot != null) {
    final restored = restoreSessionDifficulty(
      difficultyId: difficultyId,
      modeId: modeId,
      snapshot: snapshot,
    );
    if (restored != null) {
      resolvedId = restored.identity.presetId;
      usableSnapshot = DifficultySnapshot.capture(restored);
    }
  } else if (DifficultyPresetRegistry.isOfficialId(difficultyId)) {
    resolvedId = difficultyId;
  }
  return ShareSession(
    contestId:
        ContestRegistry.canonicalId(metadata.contestId) ?? metadata.contestId,
    modeId: modeId,
    difficultyId: resolvedId,
    difficultySnapshot: usableSnapshot,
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
