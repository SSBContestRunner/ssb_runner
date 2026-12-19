import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_messages.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_run_active.dart';

import 'leaderboard_ui_test_support.dart';

Future<LeaderboardUiHarness> _active(
  WidgetTester tester, {
  RankedJournal? journal,
}) async {
  final harness = await createUiHarness(journal: journal);
  signInNative(harness);
  await harness.state.account.refresh();
  configureHappyTicketFlow(harness);
  await harness.state.run.prepare();
  expect(harness.state.runState.phase, RankedRunPhase.running);
  await harness.pump(tester, const Scaffold(body: LeaderboardRunActiveView()));
  return harness;
}

void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  testWidgets('records answers and skips with immediate feedback', (
    tester,
  ) async {
    final harness = await _active(tester);
    final anchor = harness.state.runState.anchor!;
    final servedAt = anchor.atMsFor(harness.clock.nowMs());
    final timeText = tester
        .widget<Text>(find.byKey(const Key('leaderboardRunTimeLeft')))
        .data;
    expect(
      timeText,
      en.leaderboardRunTimeLeft(
        formatLeaderboardDuration(kDurationMs - servedAt),
      ),
    );
    expect(find.text(en.leaderboardRunQuestion(1)), findsOneWidget);
    expect(find.text(en.leaderboardRunCounts(1, 0)), findsOneWidget);
    expect(find.text(en.leaderboardRunListening), findsOneWidget);
    expect(find.text(en.leaderboardRunRules), findsOneWidget);
    expect(find.byIcon(Icons.pause), findsNothing);
    expect(find.byIcon(Icons.replay), findsNothing);

    await tester.enterText(
      find.byKey(const Key('leaderboardRunCallsignField')),
      'K1AAA',
    );
    await tester.enterText(
      find.byKey(const Key('leaderboardRunExchangeField')),
      '001',
    );
    await tester.tap(find.byKey(const Key('leaderboardRunSubmitButton')));
    await tester.pump();
    expect(find.text(en.leaderboardRunTooEarly), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const Key('leaderboardRunCallsignField')),
          )
          .controller!
          .text,
      'K1AAA',
    );

    final item = harness.state.runState.currentItem!;
    harness.clock.value =
        anchor.localAnchorMs + servedAt + item.minAnswerMs + 5;
    await tester.pump(const Duration(milliseconds: 200));
    await tester.showKeyboard(
      find.byKey(const Key('leaderboardRunExchangeField')),
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await pumpUntilFound(tester, find.text(en.leaderboardRunCounts(1, 1)));
    expect(harness.state.runState.answerCount, 1);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const Key('leaderboardRunCallsignField')),
          )
          .controller!
          .text,
      isEmpty,
    );
    expect(find.byKey(const Key('leaderboardRunFeedback')), findsNothing);

    await harness.scheduler.fireLast();
    await tester.pump();
    expect(find.text(en.leaderboardRunQuestion(2)), findsOneWidget);
    expect(find.text(en.leaderboardRunCounts(2, 1)), findsOneWidget);

    await tester.tap(find.byKey(const Key('leaderboardRunSkipButton')));
    await tester.pump();
    expect(find.text(en.leaderboardRunTooEarly), findsOneWidget);
    expect(harness.state.runState.currentOrdinal, 1);

    harness.clock.value = anchor.localAnchorMs + servedAt + 600000;
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(
      find.byKey(const Key('leaderboardRunCallsignField')),
      'W2BBB',
    );
    await tester.tap(find.byKey(const Key('leaderboardRunSkipButton')));
    await pumpUntilFound(tester, find.text(en.leaderboardRunQuestion(3)));
    expect(harness.state.runState.currentOrdinal, 2);
    expect(find.text(en.leaderboardRunCounts(3, 1)), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const Key('leaderboardRunCallsignField')),
          )
          .controller!
          .text,
      isEmpty,
    );

    harness.clock.value = anchor.localAnchorMs + servedAt + 700000;
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('leaderboardRunSkipButton')));
    await pumpUntilFound(tester, find.text(en.leaderboardRunQuestion(4)));
    expect(harness.state.runState.currentOrdinal, 3);

    harness.clock.value = anchor.localAnchorMs + servedAt + 800000;
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('leaderboardRunSkipButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(harness.state.runState.servedCount, 4);
    expect(find.text(en.leaderboardRunQuestion(4)), findsOneWidget);
    expect(find.byKey(const Key('leaderboardRunFeedback')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'submitting at the deadline finishes and later input is rejected',
    (tester) async {
      final harness = await _active(tester);
      final anchor = harness.state.runState.anchor!;
      harness.clock.value = anchor.localAnchorMs + kDurationMs;
      await tester.tap(find.byKey(const Key('leaderboardRunSubmitButton')));
      await pumpUntilFound(tester, find.text(en.leaderboardRunFinished));
      expect(harness.state.runState.phase, RankedRunPhase.result);
      await tester.tap(find.byKey(const Key('leaderboardRunSkipButton')));
      await tester.pump();
      expect(find.text(en.leaderboardRunNotRunning), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('skipping at the deadline finishes and later input is rejected', (
    tester,
  ) async {
    final harness = await _active(tester);
    final anchor = harness.state.runState.anchor!;
    harness.clock.value = anchor.localAnchorMs + kDurationMs;
    await tester.tap(find.byKey(const Key('leaderboardRunSkipButton')));
    await pumpUntilFound(tester, find.text(en.leaderboardRunFinished));
    expect(harness.state.runState.phase, RankedRunPhase.result);
    await tester.tap(find.byKey(const Key('leaderboardRunSubmitButton')));
    await tester.pump();
    expect(find.text(en.leaderboardRunNotRunning), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('abandon requires confirmation and surfaces failures', (
    tester,
  ) async {
    final harness = await _active(tester);
    await tester.tap(find.byKey(const Key('leaderboardRunAbandonButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(en.leaderboardAbandonDialogTitle), findsOneWidget);
    await tester.tap(find.byKey(const Key('leaderboardAbandonStay')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.api.abandonCalls, isEmpty);
    expect(harness.state.runState.phase, RankedRunPhase.running);

    harness.api.abandonTicketHandler = (_, _, _) async =>
        throw LeaderboardApiFailure.transport(
          LeaderboardTransportFailure.offline,
        );
    await tester.tap(find.byKey(const Key('leaderboardRunAbandonButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('leaderboardAbandonConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(en.leaderboardFailureOffline), findsOneWidget);
    expect(harness.state.runState.phase, RankedRunPhase.running);
    expect(harness.api.abandonCalls, hasLength(1));

    harness.api.abandonTicketHandler =
        (ticketId, reason, precheckReason) async => AbandonTicketResult(
          ticketId: ticketId,
          status: 'consumed',
          consumedReason: 'abandoned',
          statusCode: 202,
        );
    await tester.tap(find.byKey(const Key('leaderboardRunAbandonButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('leaderboardAbandonConfirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.state.runState.phase, RankedRunPhase.abandoned);
    expect(harness.api.abandonCalls, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('does not update feedback after being disposed mid-answer', (
    tester,
  ) async {
    final gate = Completer<void>();
    final harness = await _active(
      tester,
      journal: SlowLeaderboardJournal(gate),
    );
    final anchor = harness.state.runState.anchor!;
    final servedAt = anchor.atMsFor(harness.clock.nowMs());
    final item = harness.state.runState.currentItem!;
    harness.clock.value =
        anchor.localAnchorMs + servedAt + item.minAnswerMs + 5;
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(
      find.byKey(const Key('leaderboardRunCallsignField')),
      'K1AAA',
    );
    await tester.tap(find.byKey(const Key('leaderboardRunSubmitButton')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    gate.complete();
    await tester.pump();
    expect(harness.state.runState.answerCount, 1);
  });

  testWidgets('does not update feedback after being disposed mid-skip', (
    tester,
  ) async {
    final gate = Completer<void>();
    final harness = await _active(
      tester,
      journal: SlowLeaderboardJournal(gate),
    );
    final anchor = harness.state.runState.anchor!;
    harness.clock.value = anchor.localAnchorMs + 600000;
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('leaderboardRunSkipButton')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    gate.complete();
    await tester.pump();
    expect(harness.state.runState.currentOrdinal, 1);
  });
}
