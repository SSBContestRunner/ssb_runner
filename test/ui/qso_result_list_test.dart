import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result_list.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result_list_cubit.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_voice_replay_cubit.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

import 'qso_voice_replay_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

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

    expect(harness.replay.state.playingId, rows.first.id);
    expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
    expect(harness.service.requests, hasLength(1));

    harness.service.endPlayback();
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

    harness.replay.stop();
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(harness.replay.state.notice?.seq, 1);

    expect(find.text('Replay stopped: K1ABC'), findsOneWidget);
    expect(harness.replay.state.playingId, isNull);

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

    harness.replay.play(rows.last);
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
  new({
    required this.replay,
    required this.service,
    required this.manager,
    required this.records,
  });

  static Future<_Harness> create() async {
    final settings = await createTestSettings();
    final manager = ReplayTestManager(
      contestDataManager: buildTestDataManager(settings),
    )..contestType = FakeContestType();
    final service = FakeReplayService();
    final replay = QsoVoiceReplayCubit(
      contestManager: manager,
      audioLoader: manager.audioLoader,
      audioPlayer: manager.audioPlayer,
      service: service,
      ensureAudioReady: () async => true,
    );
    final records = _StubRecordListCubit(
      appDatabase: neverOpenedDatabase,
      contestManager: manager,
    );
    return _Harness(
      replay: replay,
      service: service,
      manager: manager,
      records: records,
    );
  }

  final QsoVoiceReplayCubit replay;
  final FakeReplayService service;
  final ReplayTestManager manager;
  final _StubRecordListCubit records;

  Future<void> pump(WidgetTester tester, List<QsoResult> rows) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(() async {
      await replay.close();
      manager.dispose();
      service.endPlayback();
    });

    await tester.pumpWidget(
      ToastificationWrapper(
        child: MaterialApp(
          theme: AppTheme.light,
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MultiBlocProvider(
            providers: [
              BlocProvider<QsoRecordListCubit>.value(value: records),
              BlocProvider<QsoVoiceReplayCubit>.value(value: replay),
            ],
            child: const Scaffold(
              body: Center(
                child: SizedBox(
                  width: 640,
                  height: 400,
                  child: QsoRecordList(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    records.setRows(rows);
    await tester.pump();
    await tester.pump();
  }
}

/// Emits rows directly: the real cubit only projects the database.
class _StubRecordListCubit extends QsoRecordListCubit {
  new({required super.appDatabase, required super.contestManager});

  void setRows(List<QsoResult> rows) => emit(rows);
}
