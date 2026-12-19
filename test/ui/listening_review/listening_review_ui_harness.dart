import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/practice_run_mark_store.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';

import '../../helpers/qso_result_fixture.dart';
import '../qso_voice_replay_fakes.dart';

/// Installs the in-memory preferences backend every review widget test needs.
void useEmptyPreferences() {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
}

/// Pumps enough frames for a freshly queued toast to reach the overlay.
Future<void> pumpToastFrames(WidgetTester tester) async {
  for (var frame = 0; frame < 4; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Lets the auto-close timers of the queued toasts run out.
Future<void> settleToasts(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await tester.pumpAndSettle();
}

/// Widens the test surface so the desktop review layouts do not overflow.
void useWideSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

/// One catalogue row, inserted straight into the table so the widgets read the
/// same denormalised columns production reads.
Future<void> insertReviewRun(
  AppDatabase database, {
  required String runId,
  int? startedAtUtc,
  bool estimated = false,
  String? contestId,
  String? contestName,
  String? modeId,
  String? difficultyId,
  String? reviewJson,
  String source = 'qso',
  int effective = 0,
  int correct = 0,
  int total = 0,
  int errors = 0,
  int marked = 0,
}) async {
  await database
      .into(database.practiceRunTable)
      .insertOnConflictUpdate(
        PracticeRunTableCompanion.insert(
          runId: runId,
          startedAtUtc: Value(startedAtUtc),
          startedAtEstimated: Value(estimated),
          contestId: Value(contestId),
          contestName: Value(contestName),
          modeId: Value(modeId),
          difficultyId: Value(difficultyId),
          reviewJson: Value(reviewJson),
          summarySource: source,
          effectiveQsoCount: Value(effective),
          correctQsoCount: Value(correct),
          totalRecordCount: Value(total),
          errorRecordCount: Value(errors),
          markedRecordCount: Value(marked),
        ),
      );
}

/// One QSO row of a catalogue run.
Future<int> insertReviewQso(
  AppDatabase database, {
  required String runId,
  int utcInSeconds = 0,
  String callsign = 'A1AAA',
  String callsignCorrect = 'A1AAA',
  String exchange = '001',
  String exchangeCorrect = '001',
  bool isMarked = false,
  String? accentDir,
  String? phonicType,
  String? callPhonicDirs,
  String? exchangePhonicDirs,
  String? exchangeReadText,
}) {
  return database
      .into(database.qsoTable)
      .insert(
        QsoTableCompanion.insert(
          utcInSeconds: utcInSeconds,
          runId: runId,
          stationCallsign: 'MYCALL',
          callsign: callsign,
          callsignCorrect: callsignCorrect,
          exchange: exchange,
          exchangeCorrect: exchangeCorrect,
          isMarked: Value(isMarked),
          accentDir: Value(accentDir),
          phonicType: Value(phonicType),
          callPhonicDirs: Value(callPhonicDirs),
          exchangePhonicDirs: Value(exchangePhonicDirs),
          exchangeReadText: Value(exchangeReadText),
        ),
      );
}

/// One review row with replay metadata that satisfies the availability checks.
QsoResult reviewRow({
  int id = 1,
  String runId = 'run-1',
  String call = 'K1ABD',
  String correctCall = 'K1ABC',
  bool callCorrect = false,
  String exchange = '002',
  String correctExchange = '002',
  bool exchangeCorrect = false,
  bool isMarked = false,
  bool replayable = true,
  String? exchangeReadText,
  String utc = '00:00',
}) {
  final spoken =
      exchangeReadText ?? (replayable ? 'zero zero $correctExchange' : null);
  return qsoResultFixture(
    id: id,
    runId: runId,
    call: call,
    correctCall: correctCall,
    callCorrect: callCorrect,
    exchange: exchange,
    correctExchange: correctExchange,
    exchangeCorrect: exchangeCorrect,
    isMarked: isMarked,
    utc: utc,
    hasCorrection: !callCorrect || !exchangeCorrect,
    accentDir: replayable ? 'US' : null,
    phonicTypeId: replayable ? 'standard' : null,
    callPhonicDirs: replayable
        ? List<String>.filled(correctCall.length, 'ICAO')
        : null,
    exchangePhonicDirs: replayable && spoken != null
        ? List<String>.filled(spoken.length, 'Number')
        : null,
    exchangeReadText: spoken,
    canReplay: replayable && (!callCorrect || !exchangeCorrect),
    isLegacy: !replayable,
  );
}

/// The production wiring a review page expects, with the audio and the contest
/// manager replaced by controllable fakes.
class ReviewHarness {
  new({
    required this.database,
    required this.settings,
    required this.manager,
    required this.replay,
    this.markStore,
  });

  static Future<ReviewHarness> create({bool fakeMarkStore = false}) async {
    useEmptyPreferences();
    stubReplayAudioReady(ready: true);
    final settings = await createTestSettings();
    return ReviewHarness(
      database: AppDatabase(NativeDatabase.memory()),
      settings: settings,
      manager: ReplayTestManager(
        contestDataManager: buildTestDataManager(settings),
      ),
      replay: FakeReplayService(),
      markStore: fakeMarkStore ? _AcceptingMarkStore() : null,
    );
  }

  final AppDatabase database;
  final AppSettings settings;
  final ReplayTestManager manager;
  final FakeReplayService replay;
  final PracticeRunMarkStore? markStore;

  bool _disposed = false;

  /// Idempotent, because the Drift in-memory database only closes reliably
  /// while the widget tree is still mounted. Tests therefore call this at the
  /// end of the body and keep the `addTearDown` registration as a fallback.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    manager.dispose();
    resetReplayAudioStub();
    await database.close();
  }

  List<Override> get overrides => [
    appDatabaseProvider.overrideWithValue(database),
    appSettingsProvider.overrideWithValue(settings),
    contestManagerProvider.overrideWithValue(manager),
    qsoVoiceReplayServiceProvider.overrideWithValue(replay),
    if (markStore != null)
      practiceRunMarkStoreProvider.overrideWithValue(markStore!),
  ];
}

/// Accepts every mark write so the optimistic overlay stays in place.
class _AcceptingMarkStore extends PracticeRunMarkStore {
  new() : super(neverOpenedDatabase);

  @override
  Future<bool> setMarked({
    required String runId,
    required int qsoId,
    required bool marked,
  }) async => true;
}
