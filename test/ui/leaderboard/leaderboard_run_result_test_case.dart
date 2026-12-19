import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_precheck.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_run_result.dart';

import 'leaderboard_ui_test_support.dart';

Future<LeaderboardUiHarness> _started() async {
  final harness = await createUiHarness();
  signInNative(harness);
  await harness.state.account.refresh();
  configureHappyTicketFlow(harness);
  await harness.state.run.prepare();
  expect(harness.state.runState.phase, RankedRunPhase.running);
  return harness;
}

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  testWidgets('settled view shows server scores, honesty and owner actions', (
    tester,
  ) async {
    final harness = await _started();
    harness.api.submitResultHandler = (_, _) async => settledResult();
    await finishRun(harness);
    expect(harness.state.runState.phase, RankedRunPhase.result);
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunResultView()),
    );
    expect(find.text(en.leaderboardResultTitle), findsOneWidget);
    expect(find.text(en.leaderboardResultVerified), findsOneWidget);
    expect(find.text('${en.leaderboardResultScore}: 12'), findsOneWidget);
    expect(find.text('${en.leaderboardResultQso}: 2'), findsOneWidget);
    expect(
      find.text('${en.leaderboardResultNormalized}: 0.14'),
      findsOneWidget,
    );
    expect(find.text(en.leaderboardResultRecomputed), findsOneWidget);
    expect(find.text(en.leaderboardHonestyNotice), findsOneWidget);
    expect(find.text(en.leaderboardHideRunHint), findsOneWidget);

    await tester.tap(find.byKey(const Key('leaderboardResultShareButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(en.leaderboardResultShare), findsWidgets);
    expect(find.text(en.leaderboardHonestyNotice), findsWidgets);
    await tester.tap(find.text(en.leaderboardResultClose).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(en.leaderboardHonestyNotice), findsOneWidget);

    await tester.tap(find.byKey(const Key('leaderboardResultHideButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(en.leaderboardCancel));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.api.calls, isNot(contains('hideRun')));

    await tester.tap(find.byKey(const Key('leaderboardResultHideButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.api.calls, isNot(contains('hideRun')));

    harness.api.hideRunHandler = (runId, code) async {
      expect(code, 'CODE');
      return LeaderboardRunVisibilityResult(runId: runId, visibility: 'hidden');
    };
    await tester.tap(find.byKey(const Key('leaderboardResultHideButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(
      find.byKey(const Key('leaderboardRecoveryCodeField')),
      'CODE',
    );
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.api.calls, contains('hideRun'));
    expect(find.text(en.leaderboardVisibilityUpdated), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));

    harness.api.unhideRunHandler = (_, _) async =>
        throw const LeaderboardApiFailure(
          statusCode: 429,
          code: LeaderboardErrorCodes.rateLimited,
          details: LeaderboardApiFailureDetails(retryAfterSeconds: 6),
        );
    await tester.tap(find.byKey(const Key('leaderboardResultUnhideButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(
      find.byKey(const Key('leaderboardRecoveryCodeField')),
      'CODE',
    );
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.api.calls, contains('unhideRun'));
    expect(find.text(en.leaderboardFailureRateLimited(6)), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));

    final before = harness.api.calls.where((call) => call == 'getMe').length;
    await tester.tap(find.byKey(const Key('leaderboardResultCloseButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(harness.state.runState.phase, RankedRunPhase.idle);
    expect(
      harness.api.calls.where((call) => call == 'getMe').length,
      greaterThan(before),
    );
  });

  testWidgets('quarantined result is not shown as verified', (tester) async {
    final harness = await _started();
    harness.api.submitResultHandler = (_, _) async =>
        settledResult(status: 'quarantined');
    await finishRun(harness);
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunResultView()),
    );
    expect(find.text(en.leaderboardResultQuarantined), findsOneWidget);
    expect(find.text(en.leaderboardResultVerified), findsNothing);
    expect(find.text(en.leaderboardHonestyNotice), findsOneWidget);
  });

  testWidgets('pending result polls through query until settled', (
    tester,
  ) async {
    final harness = await _started();
    harness.api.submitResultHandler = (_, _) async =>
        const LeaderboardSubmitResult(
          outcome: LeaderboardSubmitOutcome.pending,
          retryAfterSeconds: 7,
        );
    await finishRun(harness);
    expect(harness.state.runState.phase, RankedRunPhase.pending);
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunResultView()),
    );
    expect(find.text(en.leaderboardPending(7)), findsOneWidget);
    expect(
      find.byKey(const Key('leaderboardQueryResultButton')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('leaderboardRetrySubmitButton')), findsNothing);
    expect(harness.api.submissions, hasLength(1));

    harness.api.getResultHandler = (_) async =>
        testRunResult(state: 'pending', retryAfter: 5);
    await tester.tap(find.byKey(const Key('leaderboardQueryResultButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text(en.leaderboardPending(5)), findsOneWidget);

    harness.api.getResultHandler = (_) async => testRunResult(
      verifiedScore: 5,
      verifiedQsoCount: 1,
      normalizedScore: 0.11,
    );
    await tester.tap(find.byKey(const Key('leaderboardQueryResultButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text(en.leaderboardResultVerified), findsOneWidget);
    expect(find.text('${en.leaderboardResultScore}: 5'), findsOneWidget);
    expect(harness.api.submissions, hasLength(1));
  });

  testWidgets('voided query result stops on a terminal notice', (tester) async {
    final harness = await _started();
    harness.api.submitResultHandler = (_, _) async =>
        const LeaderboardSubmitResult(
          outcome: LeaderboardSubmitOutcome.pending,
          retryAfterSeconds: 30,
        );
    await finishRun(harness);
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunResultView()),
    );
    harness.api.getResultHandler = (_) async => testRunResult(state: 'voided');
    await tester.tap(find.byKey(const Key('leaderboardQueryResultButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text(en.leaderboardResultVoided), findsOneWidget);
    expect(find.byKey(const Key('leaderboardQueryResultButton')), findsNothing);
    expect(find.byKey(const Key('leaderboardRetrySubmitButton')), findsNothing);
    await tester.tap(find.byKey(const Key('leaderboardResultCloseButton')));
    await tester.pump();
    expect(harness.state.runState.phase, RankedRunPhase.idle);
  });

  testWidgets('unknown submission can retry the same payload manually', (
    tester,
  ) async {
    final harness = await _started();
    var submits = 0;
    harness.api.submitResultHandler = (_, _) async {
      submits++;
      if (submits == 1) {
        throw LeaderboardApiFailure.transport(
          LeaderboardTransportFailure.offline,
        );
      }
      return settledResult(score: 3, qso: 1);
    };
    harness.api.getResultHandler = (_) async =>
        throw LeaderboardApiFailure.transport(
          LeaderboardTransportFailure.offline,
        );
    await finishRun(harness);
    expect(harness.state.runState.phase, RankedRunPhase.unknown);
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunResultView()),
    );
    expect(find.text(en.leaderboardUnknown), findsOneWidget);
    expect(
      find.byKey(const Key('leaderboardQueryResultButton')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('leaderboardRetrySubmitButton')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('leaderboardResultCloseButton')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('leaderboardRetrySubmitButton')));
    await pumpUntilFound(tester, find.text(en.leaderboardResultVerified));
    expect(submits, 2);
    expect(find.text('${en.leaderboardResultScore}: 3'), findsOneWidget);
  });

  testWidgets('failed start reports retry unavailable and can query expiry', (
    tester,
  ) async {
    final harness = await createUiHarness();
    signInNative(harness);
    await harness.state.account.refresh();
    final pack = testPack();
    final ticket = testTicket(pack: pack);
    harness.api.issueTicketHandler = (_) async => ticket;
    harness.api.startTicketHandler = (_) async =>
        throw const LeaderboardApiFailure(
          statusCode: 400,
          code: LeaderboardErrorCodes.invalidQuery,
        );
    await harness.state.run.prepare();
    expect(harness.state.runState.phase, RankedRunPhase.failed);
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunResultView()),
    );
    expect(find.text(en.leaderboardFailureGeneric), findsOneWidget);
    expect(
      find.byKey(const Key('leaderboardQueryResultButton')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('leaderboardRetrySubmitButton')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('leaderboardRetrySubmitButton')));
    await tester.pump();
    expect(find.text(en.leaderboardRetryUnavailable), findsOneWidget);
    expect(harness.state.runState.phase, RankedRunPhase.failed);

    harness.api.getResultHandler = (_) async => testRunResult(state: 'expired');
    await tester.tap(find.byKey(const Key('leaderboardQueryResultButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text(en.leaderboardResultExpired), findsOneWidget);
    expect(find.byKey(const Key('leaderboardQueryResultButton')), findsNothing);
    await tester.tap(find.byKey(const Key('leaderboardResultCloseButton')));
    await tester.pump();
    expect(harness.state.runState.phase, RankedRunPhase.idle);
  });

  testWidgets('semantic rejection shows a localized reason and close only', (
    tester,
  ) async {
    final harness = await _started();
    harness.api.submitResultHandler = (_, _) async =>
        const LeaderboardSubmitResult(
          outcome: LeaderboardSubmitOutcome.rejected,
          rejected: LeaderboardRejection(
            code: 'semantic_rejection',
            rejectReason: 'timeline_invalid',
          ),
        );
    await finishRun(harness);
    expect(harness.state.runState.phase, RankedRunPhase.rejected);
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunResultView()),
    );
    expect(
      find.text(
        en.leaderboardResultRejected(en.leaderboardRejectTimelineInvalid),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('leaderboardQueryResultButton')), findsNothing);
    expect(
      find.byKey(const Key('leaderboardResultCloseButton')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('leaderboardResultCloseButton')));
    await tester.pump();
    expect(harness.state.runState.phase, RankedRunPhase.idle);
  });

  testWidgets('precheck failure explains the cause and never starts', (
    tester,
  ) async {
    final harness = await createUiHarness();
    signInNative(harness);
    await harness.state.account.refresh();
    final pack = testPack();
    final ticket = testTicket(
      pack: pack,
      overrides: const {
        'packHash':
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      },
    );
    harness.api.issueTicketHandler = (_) async => ticket;
    harness.api.abandonTicketHandler =
        (ticketId, reason, precheckReason) async => AbandonTicketResult(
          ticketId: ticketId,
          status: 'consumed',
          consumedReason: 'precheck_fail',
          statusCode: 202,
        );
    await harness.state.run.prepare();
    expect(harness.state.runState.phase, RankedRunPhase.failed);
    expect(
      harness.state.runState.precheckFailure,
      RankedPrecheckFailure.packHashMismatch,
    );
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunResultView()),
    );
    expect(
      find.text(
        en.leaderboardPrecheckFailed(en.leaderboardPrecheckPackHashMismatch),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('leaderboardQueryResultButton')), findsNothing);
    expect(find.byKey(const Key('leaderboardRetrySubmitButton')), findsNothing);
    expect(harness.api.startedTicketIds, isEmpty);
    expect(harness.api.abandonCalls, hasLength(1));
    expect(harness.api.abandonCalls.single[1], 'precheck_fail');
    expect(harness.api.abandonCalls.single[2], 'packHashMismatch');
  });

  testWidgets('interrupted ticket can only be abandoned explicitly', (
    tester,
  ) async {
    final harness = await createUiHarness();
    final pack = testPack();
    signInNative(
      harness,
      me: testMe(
        currentTicket: testTicketJson(
          pack,
          overrides: const {'startedAt': testStartedAt, 'status': 'open'},
        ),
      ),
    );
    await harness.state.account.refresh();
    harness.api.abandonTicketHandler =
        (ticketId, reason, precheckReason) async => AbandonTicketResult(
          ticketId: ticketId,
          status: 'consumed',
          consumedReason: 'abandoned',
          statusCode: 202,
        );
    await harness.state.run.prepare();
    expect(harness.state.runState.phase, RankedRunPhase.interrupted);
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunResultView()),
    );
    expect(find.text(en.leaderboardInterruptedWarning), findsOneWidget);
    expect(
      find.byKey(const Key('leaderboardAbandonTicketButton')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('leaderboardAbandonTicketButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('leaderboardAbandonStay')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.api.abandonCalls, isEmpty);
    expect(harness.state.runState.phase, RankedRunPhase.interrupted);

    await tester.tap(find.byKey(const Key('leaderboardAbandonTicketButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('leaderboardAbandonConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(harness.state.runState.phase, RankedRunPhase.abandoned);
    expect(find.text(en.leaderboardResultAbandoned), findsOneWidget);
    expect(find.byKey(const Key('leaderboardQueryResultButton')), findsNothing);
    expect(harness.api.abandonCalls, hasLength(1));
    await tester.tap(find.byKey(const Key('leaderboardResultCloseButton')));
    await tester.pump();
    expect(harness.state.runState.phase, RankedRunPhase.idle);
  });

  testWidgets('submitting shows progress until the server answers', (
    tester,
  ) async {
    final harness = await _started();
    final completer = Completer<LeaderboardSubmitResult>();
    harness.api.submitResultHandler = (_, _) => completer.future;
    final anchor = harness.state.runState.anchor!;
    harness.clock.value = anchor.localAnchorMs + kDurationMs;
    final finishFuture = harness.state.run.handleTick();
    for (var index = 0; index < 10; index++) {
      if (harness.state.runState.phase == RankedRunPhase.submitting) {
        break;
      }
      await tester.pump();
    }
    expect(harness.state.runState.phase, RankedRunPhase.submitting);
    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunResultView()),
    );
    expect(find.text(en.leaderboardSubmitting), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byKey(const Key('leaderboardQueryResultButton')), findsNothing);
    expect(find.byKey(const Key('leaderboardResultCloseButton')), findsNothing);

    completer.complete(settledResult(score: 4, qso: 1));
    await finishFuture;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text(en.leaderboardResultVerified), findsOneWidget);
    expect(find.text('${en.leaderboardResultScore}: 4'), findsOneWidget);
  });
}
