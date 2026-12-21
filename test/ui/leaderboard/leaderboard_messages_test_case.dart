import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_precheck.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api_failure.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_operation_failure.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_messages.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  group('leaderboardFailureMessage', () {
    test('null and empty failures fall back to the generic message', () {
      expect(leaderboardFailureMessage(en, null), en.leaderboardFailureGeneric);
      expect(
        leaderboardFailureMessage(en, const LeaderboardOperationFailure()),
        en.leaderboardFailureGeneric,
      );
    });

    test('maps API rate limits, auth, deletion and transport failures', () {
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            api: LeaderboardApiFailure(
              statusCode: 429,
              code: LeaderboardErrorCodes.rateLimited,
              details: LeaderboardApiFailureDetails(retryAfterSeconds: 7),
            ),
          ),
        ),
        en.leaderboardFailureRateLimited(7),
      );
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            api: LeaderboardApiFailure(
              statusCode: 429,
              code: LeaderboardErrorCodes.rateLimited,
            ),
          ),
        ),
        en.leaderboardFailureRateLimited(0),
      );
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            api: LeaderboardApiFailure(
              statusCode: 401,
              code: LeaderboardErrorCodes.unauthorized,
            ),
          ),
        ),
        en.leaderboardFailureUnauthorized,
      );
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            api: LeaderboardApiFailure(
              statusCode: 409,
              code: LeaderboardErrorCodes.accountPendingDeletion,
            ),
          ),
        ),
        en.leaderboardFailureDeletion,
      );
      expect(
        leaderboardFailureMessage(
          en,
          LeaderboardOperationFailure(
            api: LeaderboardApiFailure.transport(
              LeaderboardTransportFailure.timeout,
            ),
          ),
        ),
        en.leaderboardFailureTimeout,
      );
      expect(
        leaderboardFailureMessage(
          en,
          LeaderboardOperationFailure(
            api: LeaderboardApiFailure.transport(
              LeaderboardTransportFailure.offline,
            ),
          ),
        ),
        en.leaderboardFailureOffline,
      );
      expect(
        leaderboardFailureMessage(
          en,
          LeaderboardOperationFailure(
            api: LeaderboardApiFailure.transport(
              LeaderboardTransportFailure.insecure,
            ),
          ),
        ),
        en.leaderboardFailureGeneric,
      );
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            api: LeaderboardApiFailure(statusCode: 500, code: 'server_error'),
          ),
        ),
        en.leaderboardFailureGeneric,
      );
    });

    test('maps disabled endpoint failures to the not-configured message', () {
      expect(
        leaderboardFailureMessage(
          en,
          LeaderboardOperationFailure(
            api: LeaderboardApiFailure.endpointNotConfigured(),
          ),
        ),
        en.leaderboardFailureNotConfigured,
      );
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            client: LeaderboardClientFailure.endpointNotConfigured,
          ),
        ),
        en.leaderboardFailureNotConfigured,
      );
    });

    test('maps client failures to dedicated explanations', () {
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            client: LeaderboardClientFailure.quotaExhausted,
          ),
        ),
        en.leaderboardFailureQuota,
      );
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            client: LeaderboardClientFailure.consentRequired,
          ),
        ),
        en.leaderboardFailureConsent,
      );
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            client: LeaderboardClientFailure.pendingDeletionRestricted,
          ),
        ),
        en.leaderboardFailureDeletion,
      );
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            client: LeaderboardClientFailure.precheckFailed,
          ),
        ),
        en.leaderboardFailurePrecheck,
      );
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            client: LeaderboardClientFailure.credentialStorageUnavailable,
          ),
        ),
        en.leaderboardFailureStorage,
      );
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            client: LeaderboardClientFailure.latencyUnavailable,
          ),
        ),
        en.leaderboardFailurePool,
      );
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            client: LeaderboardClientFailure.poolUnavailable,
          ),
        ),
        en.leaderboardFailurePoolBudget,
      );
      for (final failure in const [
        LeaderboardClientFailure.invalidTimeAnchor,
        LeaderboardClientFailure.timeAnchorBudgetExceeded,
        LeaderboardClientFailure.firstQuestionWindowMissed,
      ]) {
        expect(
          leaderboardFailureMessage(
            en,
            LeaderboardOperationFailure(client: failure),
          ),
          en.leaderboardFailureTimeAnchor,
        );
      }
      expect(
        leaderboardFailureMessage(
          en,
          const LeaderboardOperationFailure(
            client: LeaderboardClientFailure.invalidState,
          ),
        ),
        en.leaderboardFailureGeneric,
      );
    });
  });

  test('maps every precheck failure to a localized reason', () {
    expect(
      leaderboardPrecheckReason(
        en,
        RankedPrecheckFailure.unsupportedConfiguration,
      ),
      en.leaderboardPrecheckUnsupportedConfiguration,
    );
    expect(
      leaderboardPrecheckReason(
        en,
        RankedPrecheckFailure.latencyVersionMismatch,
      ),
      en.leaderboardPrecheckLatencyVersionMismatch,
    );
    expect(
      leaderboardPrecheckReason(en, RankedPrecheckFailure.invalidTicket),
      en.leaderboardPrecheckInvalidTicket,
    );
    expect(
      leaderboardPrecheckReason(en, RankedPrecheckFailure.generationFailed),
      en.leaderboardPrecheckGenerationFailed,
    );
    expect(
      leaderboardPrecheckReason(en, RankedPrecheckFailure.maxScoreMismatch),
      en.leaderboardPrecheckMaxScoreMismatch,
    );
    expect(
      leaderboardPrecheckReason(en, RankedPrecheckFailure.packHashMismatch),
      en.leaderboardPrecheckPackHashMismatch,
    );
  });

  test('maps server reject reasons with an unknown fallback', () {
    expect(
      leaderboardRejectReason(en, 'not_started'),
      en.leaderboardRejectNotStarted,
    );
    expect(
      leaderboardRejectReason(en, 'pack_hash_mismatch'),
      en.leaderboardRejectPackHashMismatch,
    );
    expect(
      leaderboardRejectReason(en, 'timeline_invalid'),
      en.leaderboardRejectTimelineInvalid,
    );
    expect(
      leaderboardRejectReason(en, 'event_invalid'),
      en.leaderboardRejectEventInvalid,
    );
    expect(
      leaderboardRejectReason(en, 'malformed_attempts_exceeded'),
      en.leaderboardRejectMalformed,
    );
    expect(leaderboardRejectReason(en, 'other'), en.leaderboardRejectUnknown);
    expect(leaderboardRejectReason(en, null), en.leaderboardRejectUnknown);
  });

  test('formats durations, UTC times, dates and scores', () {
    expect(formatLeaderboardDuration(-5000), '00:00');
    expect(formatLeaderboardDuration(0), '00:00');
    expect(formatLeaderboardDuration(61000), '01:01');
    expect(formatLeaderboardDuration(kDurationMs), '30:00');
    final epoch = DateTime.utc(2026, 12, 19, 10, 5).millisecondsSinceEpoch;
    expect(formatLeaderboardUtcTime(epoch), '10:05 UTC');
    expect(formatLeaderboardUtcDate(epoch), '2026-12-19');
    expect(formatLeaderboardUtcDate(null), '-');
    expect(formatLeaderboardScore(null), '-');
    expect(formatLeaderboardScore(10), '10.00');
    expect(formatLeaderboardScore(0.14), '0.14');
  });
}
