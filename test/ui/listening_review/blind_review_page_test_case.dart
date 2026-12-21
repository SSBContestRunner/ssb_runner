import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/ui/listening_review/blind_review_page.dart';
import 'package:ssb_runner/ui/listening_review/replay_player_bar.dart';

import '../../helpers/riverpod_test_harness.dart';
import 'listening_review_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<void> pumpFrames(WidgetTester tester, {int frames = 12}) async {
    for (var frame = 0; frame < frames; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<ReviewHarness> pumpBlind(
    WidgetTester tester, {
    required List<QsoResult> rows,
    String runId = 'run-1',
    String? contestId = 'CQ-WPX',
  }) async {
    final harness = await ReviewHarness.create();
    addTearDown(harness.dispose);
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpScopedApp(
      tester,
      Builder(
        builder: (context) => TextButton(
          key: const Key('openBlind'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => BlindReviewPage(
                runId: runId,
                rows: rows,
                contestId: contestId,
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
      overrides: harness.overrides,
    );
    await tester.tap(find.byKey(const Key('openBlind')));
    await pumpFrames(tester);
    return harness;
  }

  /// Leaves the route so the focused input releases its cursor timer, then
  /// lets any queued toast close before the database is closed.
  Future<void> finish(WidgetTester tester, ReviewHarness harness) async {
    await tester.tap(find.byKey(const Key('blindExitButton')));
    await pumpFrames(tester, frames: 20);
    await settleToasts(tester);
    await harness.dispose();
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(
        tester.element(find.byKey(const Key('openBlind'), skipOffstage: false)),
        listen: false,
      );

  QsoVoiceReplayTarget targetFor(QsoResult row) => QsoVoiceReplayTarget(
    key: QsoVoiceReplayKey(
      runId: 'run-1',
      qsoId: row.id,
      content: ReplayContent.callOnly,
      call: row.correctCall,
    ),
    row: row,
    contestId: 'CQ-WPX',
    blind: true,
  );

  testWidgets('an empty queue shows the completed card without progress', (
    tester,
  ) async {
    final harness = await pumpBlind(tester, rows: const []);

    expect(find.text(l10n.blindCompleted), findsOneWidget);
    expect(find.text(l10n.blindProgress(1, 1)), findsNothing);
    expect(find.byKey(const Key('blindInputField')), findsNothing);

    await finish(tester, harness);
  });

  testWidgets('plays, stops and replays the current record', (tester) async {
    final harness = await pumpBlind(tester, rows: [reviewRow()]);

    expect(find.text(l10n.blindPlay), findsOneWidget);
    expect(find.text(l10n.replayContentCallOnly), findsOneWidget);

    await tester.tap(find.byKey(const Key('blindPlayButton')));
    await pumpFrames(tester);

    expect(find.text(l10n.playerStop), findsOneWidget);
    expect(find.byType(WaveformBars), findsOneWidget);
    expect(harness.replay.requests, hasLength(1));

    await tester.tap(find.byKey(const Key('blindPlayButton')));
    await pumpFrames(tester, frames: 2);

    expect(find.text(l10n.blindPlay), findsOneWidget);
    expect(find.byType(WaveformBars), findsNothing);

    await tester.tap(find.byKey(const Key('blindReplayButton')));
    await pumpFrames(tester);

    expect(find.text(l10n.playerStop), findsOneWidget);
    expect(harness.replay.requests, hasLength(2));

    await finish(tester, harness);
  });

  testWidgets('reveals the answer from the button', (tester) async {
    final harness = await pumpBlind(tester, rows: [reviewRow()]);

    expect(find.byKey(const Key('blindInputField')), findsOneWidget);
    expect(find.byKey(const Key('blindAnswerView')), findsNothing);

    await tester.tap(find.byKey(const Key('blindRevealButton')));
    await pumpFrames(tester, frames: 4);

    expect(find.byKey(const Key('blindAnswerView')), findsOneWidget);
    expect(find.byKey(const Key('blindInputField')), findsNothing);
    expect(find.text(l10n.blindNext), findsNothing);
    expect(find.text(l10n.blindFinish), findsOneWidget);

    await finish(tester, harness);
  });

  testWidgets('reveals the answer from the Enter key', (tester) async {
    final harness = await pumpBlind(tester, rows: [reviewRow()]);

    // A key-up, another key and a composing input are all ignored.
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(find.byKey(const Key('blindAnswerView')), findsNothing);

    final field = tester.widget<TextField>(
      find.byKey(const Key('blindInputField')),
    );
    field.controller!.value = const TextEditingValue(
      text: 'K1',
      composing: TextRange(start: 0, end: 2),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.byKey(const Key('blindAnswerView')), findsNothing);

    field.controller!.value = const TextEditingValue(text: 'K1');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await pumpFrames(tester, frames: 4);

    expect(find.byKey(const Key('blindAnswerView')), findsOneWidget);

    // A revealed answer ignores Enter.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text(l10n.blindCompleted), findsNothing);

    await finish(tester, harness);
  });

  testWidgets('walks the queue and finishes on the last record', (
    tester,
  ) async {
    final harness = await pumpBlind(
      tester,
      rows: [
        reviewRow(),
        reviewRow(
          id: 2,
          call: 'K2XYZ',
          correctCall: 'K2XYZ',
          callCorrect: true,
          exchange: '005',
          correctExchange: '006',
        ),
        reviewRow(
          id: 3,
          call: 'K3AAA',
          correctCall: 'K3AAA',
          callCorrect: true,
          exchangeCorrect: true,
        ),
      ],
    );

    expect(find.text(l10n.blindProgress(1, 3)), findsOneWidget);

    await tester.tap(find.byKey(const Key('blindRevealButton')));
    await pumpFrames(tester, frames: 4);
    expect(
      find.text('${l10n.blindCallError} · ${l10n.blindExchangeError}'),
      findsOneWidget,
    );
    expect(find.text(l10n.blindNext), findsOneWidget);

    await tester.tap(find.byKey(const Key('blindNextButton')));
    await pumpFrames(tester, frames: 4);

    expect(find.text(l10n.blindProgress(2, 3)), findsOneWidget);
    expect(find.byKey(const Key('blindInputField')), findsOneWidget);

    await tester.tap(find.byKey(const Key('blindRevealButton')));
    await pumpFrames(tester, frames: 4);
    expect(find.text(l10n.blindExchangeError), findsOneWidget);

    await tester.tap(find.byKey(const Key('blindNextButton')));
    await pumpFrames(tester, frames: 4);

    expect(find.text(l10n.blindProgress(3, 3)), findsOneWidget);

    await tester.tap(find.byKey(const Key('blindRevealButton')));
    await pumpFrames(tester, frames: 4);
    expect(find.text(l10n.blindResultCorrect), findsOneWidget);
    expect(find.text(l10n.blindFinish), findsOneWidget);

    await tester.tap(find.byKey(const Key('blindNextButton')));
    await pumpFrames(tester, frames: 4);

    expect(find.text(l10n.blindCompleted), findsOneWidget);
    expect(find.byKey(const Key('blindAnswerView')), findsNothing);

    // A completed queue ignores Enter.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tester.takeException(), isNull);

    await finish(tester, harness);
  });

  testWidgets('a callsign-only error shows the call error', (tester) async {
    final harness = await pumpBlind(
      tester,
      rows: [reviewRow(exchangeCorrect: true)],
    );

    await tester.tap(find.byKey(const Key('blindRevealButton')));
    await pumpFrames(tester, frames: 4);

    expect(find.text(l10n.blindCallError), findsOneWidget);

    await finish(tester, harness);
  });

  testWidgets('toasts an interrupted replay notice', (tester) async {
    final rows = [
      reviewRow(),
      reviewRow(id: 2, call: 'K2XYZ', correctCall: 'K2XYZ'),
    ];
    final harness = await pumpBlind(tester, rows: rows);
    final notifier = containerOf(tester).read(qsoVoiceReplayProvider.notifier)
      ..playReview(targetFor(rows.first));
    await pumpFrames(tester, frames: 4);
    notifier.playReview(targetFor(rows.last));
    await pumpToastFrames(tester);

    expect(find.text(l10n.replayInterruptedGeneric), findsOneWidget);

    await finish(tester, harness);
  });

  testWidgets('toasts a stopped replay notice', (tester) async {
    final harness = await pumpBlind(tester, rows: [reviewRow()]);

    await tester.tap(find.byKey(const Key('blindPlayButton')));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const Key('blindPlayButton')));
    await pumpToastFrames(tester);

    expect(find.text(l10n.replayStoppedGeneric), findsOneWidget);

    await finish(tester, harness);
  });

  testWidgets('toasts a failed replay notice', (tester) async {
    final harness = await pumpBlind(tester, rows: [reviewRow()]);
    harness.replay.pcm = const <int>[];

    await tester.tap(find.byKey(const Key('blindPlayButton')));
    await pumpFrames(tester);
    await pumpToastFrames(tester);

    expect(find.text(l10n.replayFailedGeneric), findsOneWidget);

    await finish(tester, harness);
  });

  testWidgets('stops the replay when the route leaves', (tester) async {
    final harness = await pumpBlind(tester, rows: [reviewRow()]);

    await tester.tap(find.byKey(const Key('blindPlayButton')));
    await pumpFrames(tester);

    final finishes = harness.replay.finishCalls;

    await tester.tap(find.byKey(const Key('blindExitButton')));
    await pumpFrames(tester, frames: 20);

    expect(find.byType(BlindReviewPage), findsNothing);
    expect(harness.replay.finishCalls, greaterThan(finishes));
    expect(tester.takeException(), isNull);

    await settleToasts(tester);
    await harness.dispose();
  });
}
