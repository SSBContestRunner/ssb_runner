import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result.dart';

import '../helpers/riverpod_test_harness.dart';
import '../ui/qso_voice_replay_fakes.dart';

QsoTableCompanion _qso({
  required String heardCall,
  String correctCall = 'K1ABC',
  String exchange = '001',
  String correctExchange = '001',
}) {
  return QsoTableCompanion.insert(
    utcInSeconds: 12,
    runId: 'run-1',
    stationCallsign: 'N1MM',
    callsign: heardCall,
    callsignCorrect: correctCall,
    exchange: exchange,
    exchangeCorrect: correctExchange,
    accentDir: const Value('US'),
    phonicType: const Value('standard'),
    callPhonicDirs: const Value('C,D'),
    exchangePhonicDirs: const Value('N,N,N'),
  );
}

Future<void> _waitForRows(
  ProviderContainer container,
  bool Function(List<QsoResult>) predicate,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!predicate(container.read(qsoRecordListProvider))) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for QSO rows');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    database = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await database.close();
  });

  test(
    'a non-empty run id subscribes to database rows and tracks session phase',
    () async {
      final settings = await createTestSettings();
      final manager = ReplayTestManager(
        contestDataManager: buildTestDataManager(settings, database: database),
      )..contestType = FakeContestType();
      addTearDown(manager.dispose);
      final phase = FakeSessionPhaseNotifier(ContestSessionPhase.idle);
      final container = createTestContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          contestManagerProvider.overrideWithValue(manager),
          sessionPhaseProvider.overrideWith(() => phase),
        ],
      )..read(sessionPhaseProvider);
      addTearDown(container.dispose);

      // With no run id yet the provider stays empty and does not query.
      expect(container.read(qsoRecordListProvider), isEmpty);

      await database.into(database.qsoTable).insert(_qso(heardCall: 'K1ABD'));
      manager.pushRunId('run-1');
      await _waitForRows(container, (rows) => rows.isNotEmpty);
      final first = container.read(qsoRecordListProvider).single;
      expect(first.display.call.data, 'K1ABD');
      expect(first.canReplay, isTrue);

      // The stream listener updates state when another row arrives.
      await database
          .into(database.qsoTable)
          .insert(_qso(heardCall: 'K2ABC', exchange: '002'));
      await _waitForRows(container, (rows) => rows.length == 2);
      expect(
        container
            .read(qsoRecordListProvider)
            .map((row) => row.display.call.data),
        <String>['K1ABD', 'K2ABC'],
      );

      // Entering a running session rewrites the replay availability.
      phase.setPhase(ContestSessionPhase.running);
      await _waitForRows(
        container,
        (rows) => rows.every((row) => !row.canReplay),
      );
      expect(container.read(qsoRecordListProvider).first.canReplay, isFalse);

      // Returning to idle re-enables replay on corrected rows.
      phase.setPhase(ContestSessionPhase.idle);
      await _waitForRows(
        container,
        (rows) => rows.every((row) => row.canReplay),
      );
    },
  );

  test('disposing the container cancels the row subscription', () async {
    final settings = await createTestSettings();
    final manager = ReplayTestManager(
      contestDataManager: buildTestDataManager(settings, database: database),
    )..contestType = FakeContestType();
    addTearDown(manager.dispose);
    final phase = FakeSessionPhaseNotifier(ContestSessionPhase.idle);
    final container = createTestContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        contestManagerProvider.overrideWithValue(manager),
        sessionPhaseProvider.overrideWith(() => phase),
      ],
    )..read(sessionPhaseProvider);
    expect(container.read(qsoRecordListProvider), isEmpty);
    manager.pushRunId('run-1');
    await database.into(database.qsoTable).insert(_qso(heardCall: 'K1ABD'));
    await _waitForRows(container, (rows) => rows.isNotEmpty);

    // Disposal must cancel the Drift stream without touching a closed
    // container; later writes must not be delivered anywhere.
    container.dispose();
    await database
        .into(database.qsoTable)
        .insert(_qso(heardCall: 'K3ABC', exchange: '003'));
    await Future<void>.delayed(const Duration(milliseconds: 30));
  });
}
