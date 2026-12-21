import 'package:ssb_runner/contest_run/ranked/ranked_precheck.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api_failure.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_operation_failure.dart';

/// Localized message for a controller or API failure.
String leaderboardFailureMessage(
  AppLocalizations l10n,
  LeaderboardOperationFailure? failure,
) {
  if (failure == null) {
    return l10n.leaderboardFailureGeneric;
  }
  final api = failure.api;
  if (api != null) {
    return _apiFailureMessage(l10n, api);
  }
  final client = failure.client;
  if (client == null) {
    return l10n.leaderboardFailureGeneric;
  }
  return _clientFailureMessage(l10n, client);
}

/// Localized label for a precheck failure reason.
String leaderboardPrecheckReason(
  AppLocalizations l10n,
  RankedPrecheckFailure failure,
) {
  return switch (failure) {
    RankedPrecheckFailure.unsupportedConfiguration =>
      l10n.leaderboardPrecheckUnsupportedConfiguration,
    RankedPrecheckFailure.latencyVersionMismatch =>
      l10n.leaderboardPrecheckLatencyVersionMismatch,
    RankedPrecheckFailure.invalidTicket =>
      l10n.leaderboardPrecheckInvalidTicket,
    RankedPrecheckFailure.generationFailed =>
      l10n.leaderboardPrecheckGenerationFailed,
    RankedPrecheckFailure.maxScoreMismatch =>
      l10n.leaderboardPrecheckMaxScoreMismatch,
    RankedPrecheckFailure.packHashMismatch =>
      l10n.leaderboardPrecheckPackHashMismatch,
  };
}

/// Localized explanation for a server rejection reason.
String leaderboardRejectReason(AppLocalizations l10n, String? reason) {
  return switch (reason) {
    'not_started' => l10n.leaderboardRejectNotStarted,
    'pack_hash_mismatch' => l10n.leaderboardRejectPackHashMismatch,
    'timeline_invalid' => l10n.leaderboardRejectTimelineInvalid,
    'event_invalid' => l10n.leaderboardRejectEventInvalid,
    'malformed_attempts_exceeded' => l10n.leaderboardRejectMalformed,
    _ => l10n.leaderboardRejectUnknown,
  };
}

/// Formats a millisecond duration as `mm:ss`, clamping negative values to zero.
String formatLeaderboardDuration(int milliseconds) {
  final clamped = milliseconds > 0 ? milliseconds : 0;
  final totalSeconds = clamped ~/ 1000;
  final minutes = _twoDigits(totalSeconds ~/ 60);
  final seconds = _twoDigits(totalSeconds % 60);
  return '$minutes:$seconds';
}

/// Formats a UTC epoch timestamp as `HH:mm UTC`.
String formatLeaderboardUtcTime(int epochMs) {
  final utc = DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true);
  return '${_twoDigits(utc.hour)}:${_twoDigits(utc.minute)} UTC';
}

/// Formats a nullable UTC epoch timestamp as `YYYY-MM-DD`, or `-` when absent.
String formatLeaderboardUtcDate(int? epochMs) {
  if (epochMs == null) {
    return '-';
  }
  final utc = DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true);
  return '${utc.year}-${_twoDigits(utc.month)}-${_twoDigits(utc.day)}';
}

/// Formats an optional score with two decimals, or `-` when absent.
String formatLeaderboardScore(double? value) =>
    value == null ? '-' : value.toStringAsFixed(2);

String _apiFailureMessage(AppLocalizations l10n, LeaderboardApiFailure api) {
  if (api.isEndpointNotConfigured) {
    return l10n.leaderboardFailureNotConfigured;
  }
  if (api.isRateLimited) {
    return l10n.leaderboardFailureRateLimited(api.retryAfterSeconds ?? 0);
  }
  if (api.isUnauthorized) {
    return l10n.leaderboardFailureUnauthorized;
  }
  if (api.isPendingDeletion) {
    return l10n.leaderboardFailureDeletion;
  }
  return api.isTransport
      ? _transportFailureMessage(l10n, api.transportFailure!)
      : l10n.leaderboardFailureGeneric;
}

String _transportFailureMessage(
  AppLocalizations l10n,
  LeaderboardTransportFailure failure,
) {
  return switch (failure) {
    LeaderboardTransportFailure.timeout => l10n.leaderboardFailureTimeout,
    LeaderboardTransportFailure.offline => l10n.leaderboardFailureOffline,
    _ => l10n.leaderboardFailureGeneric,
  };
}

String _clientFailureMessage(
  AppLocalizations l10n,
  LeaderboardClientFailure client,
) {
  return switch (client) {
    LeaderboardClientFailure.endpointNotConfigured =>
      l10n.leaderboardFailureNotConfigured,
    LeaderboardClientFailure.quotaExhausted => l10n.leaderboardFailureQuota,
    LeaderboardClientFailure.consentRequired => l10n.leaderboardFailureConsent,
    LeaderboardClientFailure.pendingDeletionRestricted =>
      l10n.leaderboardFailureDeletion,
    LeaderboardClientFailure.precheckFailed => l10n.leaderboardFailurePrecheck,
    LeaderboardClientFailure.credentialStorageUnavailable =>
      l10n.leaderboardFailureStorage,
    LeaderboardClientFailure.latencyUnavailable => l10n.leaderboardFailurePool,
    LeaderboardClientFailure.poolUnavailable =>
      l10n.leaderboardFailurePoolBudget,
    _ => _otherClientFailureMessage(l10n, client),
  };
}

String _otherClientFailureMessage(
  AppLocalizations l10n,
  LeaderboardClientFailure client,
) {
  return switch (client) {
    LeaderboardClientFailure.invalidTimeAnchor ||
    LeaderboardClientFailure.timeAnchorBudgetExceeded ||
    LeaderboardClientFailure.firstQuestionWindowMissed =>
      l10n.leaderboardFailureTimeAnchor,
    _ => l10n.leaderboardFailureGeneric,
  };
}

String _twoDigits(int value) => value.toString().padLeft(2, '0');
