import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/ui/main_page/training_review_overlay.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

import 'qso_voice_replay_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('a replay run explains that every answer was replayed', (
    tester,
  ) async {
    final harness = await _pumpOverlay(
      tester,
      _review(endReason: 'replay_completed'),
    );

    expect(find.text('Session review'), findsOneWidget);
    expect(
      find.text('Replay completed. All recorded answers have been replayed.'),
      findsOneWidget,
    );
    expect(
      find.text('Training completed. All available stations have been used.'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await harness.tearDown(tester);
  });

  testWidgets('an exhausted callsign pool is explained separately', (
    tester,
  ) async {
    final harness = await _pumpOverlay(
      tester,
      _review(endReason: 'callsign_pool_exhausted'),
    );

    expect(
      find.text('Training completed. All available stations have been used.'),
      findsOneWidget,
    );
    expect(
      find.text('Replay completed. All recorded answers have been replayed.'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await harness.tearDown(tester);
  });

  testWidgets('duplicates are only shown when the run logged any', (
    tester,
  ) async {
    final withDuplicates = await _pumpOverlay(
      tester,
      _review(duplicateCount: 3),
    );

    final l10n = AppLocalizations.of(
      tester.element(find.byType(TrainingReviewOverlay)),
    );
    expect(find.text(l10n.statDuplicates), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    await withDuplicates.tearDown(tester);

    final clean = await _pumpOverlay(tester, _review());
    expect(find.text(l10n.statDuplicates), findsNothing);
    await clean.tearDown(tester);
  });

  testWidgets('Close dismisses the review without arming a replay', (
    tester,
  ) async {
    final harness = await _pumpOverlay(tester, _review());

    await tester.tap(find.text('Close'));
    await tester.pump();

    expect(find.text('Session review'), findsNothing);
    expect(harness.settings.pendingReplay, isNull);
    expect(tester.takeException(), isNull);
    await harness.tearDown(tester);
  });

  testWidgets('Replay this session arms the seed and confirms with a snack', (
    tester,
  ) async {
    final harness = await _pumpOverlay(tester, _review());

    await tester.tap(find.text('Replay this session'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final pending = harness.settings.pendingReplay;
    expect(pending, isNotNull);
    expect(pending!.questionSeed, 7);
    expect(pending.contestId, 'CQ-WPX');
    expect(
      find.text('Next session will replay practice seed 7.'),
      findsOneWidget,
    );
    expect(
      find.text('Session review'),
      findsNothing,
      reason: 'the review closes once the replay is armed',
    );
    expect(tester.takeException(), isNull);
    await harness.tearDown(tester);
  });
}

TrainingRunReview _review({
  String endReason = 'stopped',
  int duplicateCount = 0,
}) {
  return TrainingRunReview(
    metadata: TrainingRunMetadata(
      runId: 'review-run',
      contestId: 'CQ-WPX',
      contestName: 'CQ WPX',
      modeId: 'run',
      difficultyId: 'standard',
      questionSeed: 7,
      audioSeed: 8,
      startedAt: DateTime.utc(2026, 1, 1, 10),
    ),
    endedAt: DateTime.utc(2026, 1, 1, 10, 5),
    qsoCount: 12,
    correctCount: 10,
    callsignErrors: 1,
    exchangeErrors: 1,
    score: 120,
    duplicateCount: duplicateCount,
    endReason: endReason,
  );
}

Future<_Harness> _pumpOverlay(
  WidgetTester tester,
  TrainingRunReview review,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1024, 700);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  final settings = AppSettings(prefs: prefs);
  final manager = _ReviewManager(
    contestDataManager: buildTestDataManager(settings),
  );

  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      locale: const Locale('en'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MultiRepositoryProvider(
        providers: [
          RepositoryProvider<ContestManager>.value(value: manager),
          RepositoryProvider<AppSettings>.value(value: settings),
        ],
        child: const Scaffold(body: TrainingReviewOverlay()),
      ),
    ),
  );
  await tester.pump();
  manager.emit(review);
  await tester.pump();
  await tester.pump();
  return _Harness(manager: manager, settings: settings);
}

class _Harness {
  new({required this.manager, required this.settings});

  final _ReviewManager manager;
  final AppSettings settings;

  Future<void> tearDown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    manager.dispose();
  }
}

class _ReviewManager extends ContestManager {
  new({required super.contestDataManager});

  final _reviews = StreamController<TrainingRunReview>.broadcast();

  @override
  Stream<TrainingRunReview> get reviewStream => _reviews.stream;

  @override
  ContestSessionPhase get sessionPhase => ContestSessionPhase.idle;

  void emit(TrainingRunReview review) => _reviews.add(review);

  void dispose() => unawaited(_reviews.close());
}
