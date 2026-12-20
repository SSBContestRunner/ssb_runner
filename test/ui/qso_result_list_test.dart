import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/qso_result_mapping.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result_list.dart';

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

  testWidgets('an empty log renders an empty box without a scroll view', (
    tester,
  ) async {
    final harness = await _Harness.create();

    await harness.pump(tester, const <QsoResult>[]);

    expect(find.byType(ListView), findsNothing);
    expect(find.byType(Scrollbar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rows expose the UTC, call, RST, exchange and corrections', (
    tester,
  ) async {
    final harness = await _Harness.create();
    final rows = _mixedRows();

    await harness.pump(tester, rows);

    expect(find.text('00:00:10'), findsOneWidget);
    expect(find.text('00:00:20'), findsOneWidget);
    expect(find.text('K1ABD'), findsOneWidget);
    expect(find.text('JA1XYZ'), findsOneWidget);
    expect(find.text('59'), findsNWidgets(2));
    expect(find.text('001'), findsOneWidget);
    // The clean row has no correction and shows the placeholder instead.
    expect(find.text('—'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the list jumps to the newest row after every change', (
    tester,
  ) async {
    final harness = await _Harness.create();

    await harness.pump(tester, _manyRows(24));

    final scrollable = find.descendant(
      of: find.byType(QsoRecordList),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;

    expect(position.maxScrollExtent, greaterThan(0));
    expect(
      position.pixels,
      position.maxScrollExtent,
      reason: 'the newest QSO must stay visible while running',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a replayable row plays its own recording', (tester) async {
    final harness = await _Harness.create();
    final rows = _mixedRows();

    await harness.pump(tester, rows);

    expect(
      find.byIcon(Icons.replay_rounded),
      findsOneWidget,
      reason: 'only the corrected row owns a replay button',
    );
    await tester.tap(find.byIcon(Icons.replay_rounded));
    await tester.pump();
    await tester.pump();

    expect(
      harness.replayState(tester).playingId,
      rows.first.id,
      reason: 'the tapped row owns the playing slot',
    );
    expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
    expect(harness.player.played, hasLength(1));

    harness.player.endPlayback();
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.graphic_eq_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stopping a replay reports it once as a toast', (tester) async {
    final harness = await _Harness.create();

    await harness.pump(tester, _mixedRows());
    await tester.tap(find.byIcon(Icons.replay_rounded));
    await tester.pump();
    await tester.pump();

    harness.notifier(tester).stop();
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(harness.replayState(tester).notice?.seq, 1);

    expect(find.text('Replay stopped: K1ABC'), findsOneWidget);
    expect(harness.replayState(tester).playingId, isNull);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('an interrupted replay names the next station', (tester) async {
    final harness = await _Harness.create();
    final rows = _manyRows(2);

    await harness.pump(tester, rows);
    await tester.tap(find.byIcon(Icons.replay_rounded).first);
    await tester.pump();
    await tester.pump();

    harness.notifier(tester).play(rows.last);
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(
      find.text('Interrupted K1ABC, replaying JA1XYZ'),
      findsOneWidget,
      reason: 'the operator must know which replay was cut short',
    );

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets('blind and failed notices use generic copy', (tester) async {
    final harness = await _Harness.create();
    final noticeNotifier = _NoticeNotifier();

    await harness.pump(
      tester,
      _mixedRows(),
      extraOverrides: [
        qsoVoiceReplayProvider.overrideWith(() => noticeNotifier),
      ],
    );

    noticeNotifier.emit(
      const QsoVoiceReplayNotice(
        seq: 1,
        kind: QsoVoiceReplayNoticeKind.interrupted,
        calls: QsoVoiceReplayCalls(fromCall: 'K1ABC', toCall: 'JA1XYZ'),
        blind: true,
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(find.text('Interrupted previous clip'), findsOneWidget);

    noticeNotifier.emit(
      const QsoVoiceReplayNotice(
        seq: 2,
        kind: QsoVoiceReplayNoticeKind.stopped,
        calls: QsoVoiceReplayCalls(fromCall: 'K1ABC'),
        blind: true,
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(find.text('Replay stopped'), findsOneWidget);

    noticeNotifier.emit(
      const QsoVoiceReplayNotice(
        seq: 3,
        kind: QsoVoiceReplayNoticeKind.failed,
        calls: QsoVoiceReplayCalls(fromCall: 'K1ABC'),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(find.text('Replay failed'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

class _NoticeNotifier extends QsoVoiceReplayNotifier {
  @override
  QsoVoiceReplayState build() => const QsoVoiceReplayState();

  void emit(QsoVoiceReplayNotice notice) {
    state = QsoVoiceReplayState(notice: notice);
  }
}

/// One corrected row followed by a clean one, so the placeholder and the
/// replay column are visible in the same list.
List<QsoResult> _mixedRows() {
  return qsoResultsFromRecords([
    replayableRecord(),
    replayableRecord(
      id: 2,
      callsign: 'JA1XYZ',
      callsignCorrect: 'JA1XYZ',
      exchange: '001',
      exchangeCorrect: '001',
      utcInSeconds: 20,
    ),
  ]);
}

const _correctCalls = ['K1ABC', 'JA1XYZ', 'DL1AA', 'VK2TT'];

List<QsoResult> _manyRows(int count) {
  return qsoResultsFromRecords([
    for (var index = 0; index < count; index++)
      replayableRecord(
        id: index + 1,
        callsign: 'AA${(index + 1).toString().padLeft(3, '0')}',
        callsignCorrect: _correctCalls[index % _correctCalls.length],
        exchange: (index + 1).toString().padLeft(3, '0'),
        exchangeCorrect: (index + 1).toString().padLeft(3, '0'),
        utcInSeconds: (index + 1) * 10,
      ),
  ]);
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

  ProviderContainer _container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(QsoRecordList)));

  QsoVoiceReplayState replayState(WidgetTester tester) =>
      _container(tester).read(qsoVoiceReplayProvider);

  QsoVoiceReplayNotifier notifier(WidgetTester tester) =>
      _container(tester).read(qsoVoiceReplayProvider.notifier);

  Future<void> pump(
    WidgetTester tester,
    List<QsoResult> rows, {
    List<Override> extraOverrides = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await pumpScopedApp(
      tester,
      const Scaffold(
        body: Center(
          child: SizedBox(width: 640, height: 400, child: QsoRecordList()),
        ),
      ),
      overrides: [
        contestManagerProvider.overrideWithValue(manager),
        qsoRecordListProvider.overrideWith(
          () => FakeQsoRecordListNotifier(rows),
        ),
        ...extraOverrides,
      ],
    );
    await tester.pump();
    await tester.pump();
  }
}
