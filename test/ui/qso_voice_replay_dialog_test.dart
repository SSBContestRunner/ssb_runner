import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/qso_result_mapping.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_voice_replay_dialog.dart';

import '../helpers/riverpod_test_harness.dart';
import 'qso_voice_replay_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    stubReplayAudioReady(ready: true);
  });

  tearDown(resetReplayAudioStub);

  testWidgets('lists every correction with its replay affordance', (
    tester,
  ) async {
    final harness = await _Harness.create();

    await _openDialog(tester, harness, _corrections());

    expect(find.text('Corrections · 4'), findsOneWidget);
    expect(
      find.text(
        'Replay plays the correct callsign and serial. Tap ▶ to listen.',
      ),
      findsOneWidget,
    );

    // Every row shows the correct serial and the record timestamp.
    expect(find.text('002'), findsWidgets);
    expect(find.text('00:00:10'), findsOneWidget);

    // The legacy row cannot be replayed and says why.
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('No correct value (legacy)'), findsOneWidget);

    // The pure duplicate is tagged and gets no action button.
    expect(find.text('DUPE'), findsOneWidget);

    // Only rows with a usable recording own a replay button: the legacy row
    // keeps a hint instead.
    expect(find.byIcon(Icons.replay_rounded), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a corrected call and exchange are shown as a comparison', (
    tester,
  ) async {
    final harness = await _Harness.create();

    await _openDialog(tester, harness, _corrections());

    expect(find.text('K1ABD'), findsWidgets);
    expect(find.text('K1ABC'), findsWidgets);
    expect(find.text('N0BAD'), findsOneWidget);
    expect(find.text('N0AAA'), findsOneWidget);
    expect(find.text('011'), findsOneWidget);
    expect(
      find.text('019'),
      findsNWidgets(2),
      reason: 'the correct exchange is both the serial cell and the right side',
    );
    expect(
      find.text('K1ABD 002'),
      findsOneWidget,
      reason: 'the legacy row keeps the heard values as one struck-out run',
    );
    expect(
      find.byIcon(Icons.arrow_right_alt_rounded),
      findsNWidgets(6),
      reason: 'three non-legacy rows show a call and an exchange pair',
    );
  });

  testWidgets('tapping play highlights the row and swaps the icon', (
    tester,
  ) async {
    final harness = await _Harness.create();
    final items = _corrections();

    await _openDialog(tester, harness, items);
    await tester.tap(find.byIcon(Icons.replay_rounded).first);
    await tester.pump();
    await tester.pump();

    expect(harness.replayState(tester).playingId, items.first.id);
    expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
    expect(find.byIcon(Icons.replay_rounded), findsNWidgets(2));
    expect(harness.player.played, hasLength(1));

    harness.player.endPlayback();
    await tester.pump();
    await tester.pump();

    expect(harness.replayState(tester).playingId, isNull);
    expect(find.byIcon(Icons.replay_rounded), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the header close button dismisses the dialog', (tester) async {
    final harness = await _Harness.create();

    await _openDialog(tester, harness, _corrections());
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    expect(find.byType(QsoVoiceReplayDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the footer button dismisses the dialog', (tester) async {
    final harness = await _Harness.create();

    await _openDialog(tester, harness, _corrections());
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();

    expect(find.byType(QsoVoiceReplayDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty correction list keeps the header and no rows', (
    tester,
  ) async {
    final harness = await _Harness.create();

    await _openDialog(tester, harness, const <QsoResult>[]);

    expect(find.text('Corrections · 0'), findsOneWidget);
    expect(find.byType(ListView), findsNothing);
    expect(find.byIcon(Icons.replay_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

/// One pure duplicate, one replayable correction, one legacy row and one row
/// with both fields wrong.
List<QsoResult> _corrections() {
  return qsoResultsFromRecords([
    replayableRecord(id: 3, utcInSeconds: 30),
    replayableRecord(),
    replayableRecord(id: 2, accentDir: null, utcInSeconds: 20),
    replayableRecord(
      id: 4,
      callsign: 'N0BAD',
      callsignCorrect: 'N0AAA',
      exchange: '011',
      exchangeCorrect: '019',
      utcInSeconds: 40,
    ),
  ]);
}

Future<void> _openDialog(
  WidgetTester tester,
  _Harness harness,
  List<QsoResult> items,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1100, 800);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  await pumpScopedApp(
    tester,
    Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () => showQsoVoiceReplayDialog(context, items),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
    overrides: [contestManagerProvider.overrideWithValue(harness.manager)],
  );

  await tester.tap(find.text('Open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

class _Harness {
  new({required this.manager, required this.player});

  static Future<_Harness> create() async {
    final settings = await createTestSettings();
    final loader = FakeReplayAudioLoader();
    final player = FakeReplayAudioPlayer();
    final manager = ReplayTestManager(
      contestDataManager: buildTestDataManager(
        settings,
        audioLoader: loader,
        audioPlayer: player,
      ),
    )..contestType = FakeContestType();
    addTearDown(manager.dispose);
    return _Harness(manager: manager, player: player);
  }

  final ReplayTestManager manager;
  final FakeReplayAudioPlayer player;

  QsoVoiceReplayState replayState(WidgetTester tester) =>
      ProviderScope.containerOf(
        tester.element(find.byType(QsoVoiceReplayDialog)),
      ).read(qsoVoiceReplayProvider);
}
