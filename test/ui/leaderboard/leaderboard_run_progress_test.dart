import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_run_progress.dart';

import 'leaderboard_ui_test_support.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  testWidgets('walks preparing, prechecking, starting, retry and restart', (
    tester,
  ) async {
    final poolCompleter = Completer<List<PoolEntry>>();
    final harness = await createUiHarness(
      poolLoader: DeferredPoolLoader(poolCompleter),
    );
    signInNative(harness);
    await harness.state.account.refresh();
    final pack = testPack();
    final ticket = testTicket(pack: pack);

    final meCompleter = Completer<LeaderboardMe>();
    harness.api.getMeHandler = () => meCompleter.future;
    final ticketCompleter = Completer<RankedTicket>();
    harness.api.issueTicketHandler = (_) => ticketCompleter.future;
    final startCompleter = Completer<StartTicketResult>();
    harness.api.startTicketHandler = (_) => startCompleter.future;

    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunProgressView()),
    );
    final prepareFuture = harness.state.run.prepare();
    await tester.pump();
    expect(harness.state.runState.phase, RankedRunPhase.preparing);
    expect(find.text(en.leaderboardPreparing), findsOneWidget);
    expect(find.text(en.leaderboardRunTitle), findsOneWidget);

    meCompleter.complete(testMe());
    await tester.pump();
    expect(harness.state.runState.phase, RankedRunPhase.preparing);
    ticketCompleter.complete(ticket);
    await tester.pump();
    expect(harness.state.runState.phase, RankedRunPhase.prechecking);
    expect(find.text(en.leaderboardPrechecking), findsOneWidget);

    poolCompleter.complete(testPool());
    await tester.pump();
    expect(harness.state.runState.phase, RankedRunPhase.starting);
    expect(find.text(en.leaderboardStarting), findsOneWidget);

    startCompleter.completeError(
      const LeaderboardApiFailure(statusCode: 503, code: 'not_committed'),
    );
    await prepareFuture;
    await tester.pump();
    expect(harness.scheduler.tasks, hasLength(1));

    harness.api.startTicketHandler = (_) async =>
        throw const LeaderboardApiFailure(
          statusCode: 503,
          code: 'not_committed',
        );
    await harness.scheduler.fireLast();
    await tester.pump();
    expect(harness.state.runState.phase, RankedRunPhase.startRetry);
    expect(find.text(en.leaderboardStartRetry), findsOneWidget);
    expect(find.text(en.leaderboardFailureGeneric), findsOneWidget);
    expect(
      find.byKey(const Key('leaderboardRetryStartButton')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('leaderboardAbandonTicketButton')),
      findsOneWidget,
    );

    harness.api.startTicketHandler = (_) async =>
        testStartResult(ticket: ticket);
    await tester.tap(find.byKey(const Key('leaderboardRetryStartButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(harness.state.runState.phase, RankedRunPhase.running);
    expect(harness.api.startedTicketIds, hasLength(3));
  });

  testWidgets('abandon from startRetry requires confirmation', (tester) async {
    final harness = await createUiHarness();
    signInNative(harness);
    await harness.state.account.refresh();
    final pack = testPack();
    final ticket = testTicket(pack: pack);
    harness.api.issueTicketHandler = (_) async => ticket;
    harness.api.startTicketHandler = (_) async =>
        throw const LeaderboardApiFailure(
          statusCode: 503,
          code: 'not_committed',
        );
    harness.api.abandonTicketHandler =
        (ticketId, reason, precheckReason) async => AbandonTicketResult(
          ticketId: ticketId,
          status: 'consumed',
          consumedReason: 'abandoned',
          statusCode: 202,
        );
    await harness.state.run.prepare();
    await harness.scheduler.fireLast();
    expect(harness.state.runState.phase, RankedRunPhase.startRetry);

    await harness.pump(
      tester,
      const Scaffold(body: LeaderboardRunProgressView()),
    );
    await tester.tap(find.byKey(const Key('leaderboardAbandonTicketButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(en.leaderboardAbandonDialogTitle), findsOneWidget);
    await tester.tap(find.byKey(const Key('leaderboardAbandonStay')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.api.abandonCalls, isEmpty);
    expect(harness.state.runState.phase, RankedRunPhase.startRetry);

    await tester.tap(find.byKey(const Key('leaderboardAbandonTicketButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('leaderboardAbandonConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.state.runState.phase, RankedRunPhase.abandoned);
    expect(harness.api.abandonCalls, hasLength(1));
    expect(harness.api.abandonCalls.single[1], 'user');
  });
}
