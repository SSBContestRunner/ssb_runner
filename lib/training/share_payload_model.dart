part of 'share_payload.dart';

/// The contest identity a share payload carries.
///
/// The payload stores no contest name: the decoder resolves it from the
/// registry, so renaming a contest keeps previously shared tokens decodable.
class ShareSession {
  const new({
    required this.contestId,
    required this.modeId,
    required this.difficultyId,
  });

  final String contestId;
  final String modeId;
  final String difficultyId;
}

/// The presentation settings and privacy switches used to build a payload.
class SharePreferences {
  const new({
    required this.languageId,
    required this.themeId,
    required this.includeCallsign,
    required this.includeChallengeTarget,
  });

  final String languageId;
  final String themeId;

  /// Whether the operator's station callsign is embedded in the payload.
  final bool includeCallsign;

  /// Whether the opponent snapshot of a challenge run is embedded.
  final bool includeChallengeTarget;
}

/// The display settings a payload carries, so a shared report renders the same
/// way on the receiving device.
class SharePresentation {
  const new({this.languageId, this.themeId});

  final String? languageId;
  final String? themeId;
}

/// When the shared run ended, and how long it stayed paused.
class ShareTiming {
  const new({
    required this.endedAtUtc,
    this.pauseCount = 0,
    this.pausedSeconds = 0,
  });

  final DateTime endedAtUtc;
  final int pauseCount;
  final int pausedSeconds;
}

/// The numbers of the shared run: tally, effective time and opponent snapshot.
class ShareResult {
  const new({
    required this.tally,
    required this.effectiveDurationSeconds,
    required this.timing,
    this.challengeTarget,
  });

  final TrainingRunTally tally;
  final int effectiveDurationSeconds;
  final ShareTiming timing;
  final ChallengeTarget? challengeTarget;
}

/// Where a payload came from: station, app version, end reason and display.
class ShareOrigin {
  const new({
    required this.presentation,
    this.callsign,
    this.appVersion,
    this.endReason,
  });

  final String? callsign;
  final String? appVersion;
  final ShareEndReason? endReason;
  final SharePresentation presentation;
}
