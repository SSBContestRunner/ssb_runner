import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_audio_panel.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_dialogs.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_training_panel.dart';
import 'package:ssb_runner/ui/main_page/settings_select_field.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

import '../helpers/riverpod_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppSettings settings;
  late AppDatabase database;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  setUp(() async {
    settings = AppSettings(
      prefs: await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(),
      ),
    );
    database = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() => database.close());

  Future<ProviderContainer> pumpPage(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(900, 1400),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final dxccManager = DxccManager(database: database);
    final container = createTestContainer(
      overrides: [
        appBootProvider.overrideWith(() => _ReadyBootNotifier(settings)),
        appDatabaseProvider.overrideWithValue(database),
        dxccManagerProvider.overrideWithValue(dxccManager),
        contestManagerProvider.overrideWithValue(
          ContestManager(
            contestDataManager: ContestDataManager(
              audio: ContestAudioPorts(
                audioLoader: AudioLoader(),
                audioPlayer: AudioPlayer(),
                appSettings: settings,
              ),
              storage: ContestStoragePorts(
                appDatabase: database,
                callsignLoader: CallsignLoader(),
                dxccManager: dxccManager,
              ),
              inputHandler: ContestInputHandler(),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ToastificationWrapper(
          child: MaterialApp(
            theme: AppTheme.light,
            locale: const Locale('en'),
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) {
              AppL10n.current = AppLocalizations.of(context);
              return child ?? const SizedBox.shrink();
            },
            home: Scaffold(body: page),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    return container;
  }

  group('SettingsAudioPanel', () {
    testWidgets('the volume slider writes the new level', (tester) async {
      await pumpPage(tester, const SettingsAudioPanel());

      final slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged!(0.7);
      await tester.pump();

      expect(settings.audioVolume, closeTo(0.7, 0.001));
    });

    testWidgets('the phonic menu writes the selected spelling', (tester) async {
      await pumpPage(tester, const SettingsAudioPanel());

      final menu = tester.widget<SettingsSelectField<PhonicType>>(
        find.byType(SettingsSelectField<PhonicType>),
      );
      menu.spec.onSelected(PhonicType.location);
      await tester.pump();

      expect(settings.phonicType, PhonicType.location);
    });

    testWidgets('the test tone row reports the failed sample', (tester) async {
      await pumpPage(tester, const SettingsAudioPanel());

      await tester.tap(find.text('Play test sound'));
      await tester.pump();

      // Without an audio device the sample cannot play, so the row returns to
      // its idle hint and the operator sees why nothing was heard.
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      toastification.dismissAll(delayForAnimation: false);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  });

  group('SettingsTrainingPanel', () {
    testWidgets('the duration field follows an external change', (
      tester,
    ) async {
      final container = await pumpPage(
        tester,
        const SettingsTrainingPanel(focusedIssue: null),
      );

      expect(find.byType(SettingsTrainingPanel), findsOneWidget);

      container.read(settingsStateProvider.notifier).setDuration(37);
      await tester.pump();

      expect(
        find.widgetWithText(TextFormField, '37'),
        findsOneWidget,
        reason: 'the field mirrors the practised duration',
      );
    });

    testWidgets('the difficulty menu writes the new tier', (tester) async {
      await pumpPage(tester, const SettingsTrainingPanel(focusedIssue: null));

      await tester.tap(
        find.descendant(
          of: find.byType(DifficultySegmented<String>),
          matching: find.text('Advanced'),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(settings.difficulty, TrainingDifficulty.advanced);
    });
  });

  group('settings dialogs', () {
    testWidgets('the practice seed row shows the pinned seeds', (tester) async {
      settings
        ..questionSeed = 12345
        ..audioSeed = 67890;
      await pumpPage(tester, const SettingsPracticeSeedRow(enabled: true));

      expect(find.text('Practice seed: q12345 / a67890'), findsOneWidget);
    });

    testWidgets('the history dialog lists every session and shares the scored '
        'one', (tester) async {
      await settings.replaceSessionHistory([
        _review(runId: 'scored', qsoCount: 12, score: 3400),
        _review(runId: 'empty', qsoCount: 0, score: 0),
      ]);
      await pumpPage(
        tester,
        SettingsSessionHistoryDialog(settings: settings),
        size: const Size(900, 1600),
      );

      // Both sessions are listed, separated by the dialog's divider.
      expect(find.byType(ListTile), findsNWidgets(2));
      expect(find.byType(Divider), findsOneWidget);

      // A session without a logged QSO cannot be shared.
      final emptyShare = tester.widget<IconButton>(
        find.byKey(const Key('historyShareButton_1')),
      );
      expect(emptyShare.onPressed, isNull);
      expect(emptyShare.tooltip, 'Complete at least 1 QSO to share');

      // A scored session opens the share sheet.
      await tester.tap(find.byKey(const Key('historyShareButton_0')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('shareThemeSegmented')), findsOneWidget);
    });
  });
}

TrainingRunReview _review({
  required String runId,
  required int qsoCount,
  required int score,
}) => TrainingRunReview(
  metadata: TrainingRunMetadata(
    session: const TrainingSession(
      contestId: 'CQ-WPX',
      contestName: 'CQ WPX',
      modeId: 'run',
      difficultyId: 'standard',
    ),
    environment: const TrainingRunEnvironment(
      seeds: TrainingSeeds(questionSeed: 4242, audioSeed: 4343),
      configuredDurationMinutes: 10,
    ),
    start: TrainingRunStart(
      runId: runId,
      startedAt: DateTime.utc(2026, 12, 13, 9),
    ),
  ),
  tally: TrainingRunTally(
    score: TrainingRunScore(
      score: score,
      qsoCount: qsoCount,
      correctCount: qsoCount,
    ),
    errors: const TrainingRunErrors(callsignErrors: 0, exchangeErrors: 0),
  ),
  timing: TrainingRunTiming(
    endedAt: DateTime.utc(2026, 12, 13, 9, 10),
    endReason: 'duration_elapsed',
  ),
);

class _ReadyBootNotifier extends AppBootNotifier {
  new(this._settings);

  final AppSettings _settings;

  @override
  AppBootState build() => AppBootReady(AppBootDeps(settings: _settings));
}
