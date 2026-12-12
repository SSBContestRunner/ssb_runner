import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/main_page/qso_log_panel.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result_list_cubit.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_voice_replay_cubit.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_voice_replay_dialog.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

import 'qso_voice_replay_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('an empty log counts zero rows and offers no corrections chip', (
    tester,
  ) async {
    final harness = await _Harness.create();

    await harness.pump(tester, const <QsoResult>[]);

    expect(find.text('QSO Records'), findsOneWidget);
    expect(find.text('Logged automatically in UTC order'), findsOneWidget);
    expect(find.text('0 entries'), findsOneWidget);
    expect(find.text('0 corrections'), findsNothing);
    expect(find.byIcon(Icons.error_outline), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the corrections chip counts only rows that need a correction', (
    tester,
  ) async {
    final harness = await _Harness.create();

    await harness.pump(tester, _rows());

    expect(find.text('3 entries'), findsOneWidget);
    expect(find.text('2 corrections'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the corrections chip opens the replay dialog for those rows', (
    tester,
  ) async {
    final harness = await _Harness.create();

    await harness.pump(tester, _rows());
    await tester.tap(find.text('2 corrections'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(QsoVoiceReplayDialog), findsOneWidget);
    expect(find.text('Corrections · 2'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(QsoVoiceReplayDialog),
        matching: find.byIcon(Icons.replay_rounded),
      ),
      findsNWidgets(2),
    );

    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();

    expect(find.byType(QsoVoiceReplayDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

/// Two corrected rows and one clean row.
List<QsoResult> _rows() {
  return qsoResultsFromRecords([
    replayableRecord(),
    replayableRecord(
      id: 2,
      callsign: 'JA1XYZ',
      callsignCorrect: 'JA1XYZ',
      utcInSeconds: 20,
    ),
    replayableRecord(
      id: 3,
      callsign: 'DL1AA',
      callsignCorrect: 'DL1AB',
      exchange: '003',
      exchangeCorrect: '030',
      utcInSeconds: 30,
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
    tester.view.physicalSize = const Size(1000, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(() async {
      await replay.close();
      manager.dispose();
      service.endPlayback();
    });

    await tester.pumpWidget(
      MaterialApp(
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
              child: SizedBox(width: 640, height: 480, child: QsoLogPanel()),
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

class _StubRecordListCubit extends QsoRecordListCubit {
  new({required super.appDatabase, required super.contestManager});

  void setRows(List<QsoResult> rows) => emit(rows);
}
