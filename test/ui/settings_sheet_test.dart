import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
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
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_controls.dart';
import 'package:ssb_runner/ui/main_page/settings_select_field.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

import '../helpers/riverpod_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('theme mode defaults to light and persists across instances', () async {
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = AppSettings(prefs: prefs);
    expect(settings.themeMode, ThemeMode.light);

    settings.themeMode = ThemeMode.dark;
    expect(settings.themeMode, ThemeMode.dark);
    expect(AppSettings(prefs: prefs).themeMode, ThemeMode.dark);
  });

  test('saving function keys bumps the revision for live views', () async {
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = AppSettings(prefs: prefs);
    final before = settings.functionKeysRevision.value;

    await settings.setFunctionKeyBindings([
      for (final key in FunctionKey.values) FunctionKeyBinding(key, null),
    ]);

    expect(settings.functionKeysRevision.value, before + 1);
  });

  testWidgets('selecting pile-up shows the target cue', (tester) async {
    await _pumpSheet(tester);
    await _openTab(tester, 'Training');

    await tester.tap(find.text('Pile-up'));
    await tester.pump();

    expect(
      find.text(
        'Multiple callers answer at once; pull any station by full or partial callsign.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Japanese labels fit inside the 480px drawer', (tester) async {
    await _pumpSheet(tester, locale: const Locale('ja'));

    expect(find.text('設定'), findsOneWidget);
    expect(find.text('コンテストと局'), findsOneWidget);
    expect(find.text('トレーニング'), findsOneWidget);
    expect(find.text('オーディオ'), findsOneWidget);
    expect(find.text('システム'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the drawer exposes four categories and merges contest/station', (
    tester,
  ) async {
    await _pumpSheet(tester);

    expect(find.text('Contest & station'), findsOneWidget);
    expect(find.text('Training'), findsOneWidget);
    expect(find.text('Audio'), findsOneWidget);
    expect(find.text('System'), findsOneWidget);

    expect(find.text('Contest'), findsOneWidget);
    expect(find.text('My station'), findsOneWidget);
    expect(find.text('Name'), findsOneWidget);
    // CQ WPX has no station exchange field, only the contest exchange line.
    expect(find.text('Exchange'), findsOneWidget);

    await _openTab(tester, 'Training');
    expect(find.text('Training mode'), findsOneWidget);
    expect(find.text('Run'), findsOneWidget);
    expect(find.text('S&P'), findsOneWidget);
    expect(find.text('Pile-up'), findsOneWidget);
    expect(find.text('Callers answer your CQ in sequence.'), findsOneWidget);
    expect(find.text('Duration'), findsOneWidget);
    expect(find.text('Training environment'), findsOneWidget);
    expect(find.text('Beginner'), findsWidgets);
    expect(find.text('Standard'), findsWidgets);
    expect(find.text('Advanced'), findsWidgets);
    expect(find.text('Custom'), findsWidgets);

    await _openTab(tester, 'Audio');
    expect(find.textContaining('Incoming audio'), findsOneWidget);
    expect(find.text('Incoming accent'), findsOneWidget);
    expect(find.text('Phonic type'), findsOneWidget);
    expect(find.text('Play test sound'), findsOneWidget);
    expect(find.text('Warn about low volume'), findsOneWidget);

    await _openTab(tester, 'System');
    expect(find.text('Function keys'), findsOneWidget);
    expect(find.text('Past sessions'), findsOneWidget);
    expect(find.text('Verbose logging'), findsOneWidget);
    expect(find.text('Copy diagnostics'), findsOneWidget);
    expect(find.text('Export logs'), findsOneWidget);
    expect(find.text('Back up history'), findsOneWidget);
    expect(find.text('Restore history'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('the low-volume warning switch persists', (tester) async {
    final harness = await _pumpSheet(tester);
    expect(harness.settings.audioPreflightLowVolumeWarning, isTrue);

    await _openTab(tester, 'Audio');
    await tester.tap(find.text('Warn about low volume'));
    await tester.pump();

    expect(harness.settings.audioPreflightLowVolumeWarning, isFalse);

    // Turning it back on restores the blocking pre-flight.
    await tester.tap(find.text('Warn about low volume'));
    await tester.pump();
    expect(harness.settings.audioPreflightLowVolumeWarning, isTrue);
  });

  testWidgets('the test tone reports a failure when nothing can play', (
    tester,
  ) async {
    await _pumpSheet(tester);

    await _openTab(tester, 'Audio');
    await tester.tap(find.text('Play test sound'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    // No engine is initialised in a widget test, so the shared notification
    // must carry the failure instead of failing silently.
    expect(find.text('Audio playback failed'), findsOneWidget);

    // Let the toast auto-close so no timer survives the test.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('CQ WPX explains the serial instead of showing an input', (
    tester,
  ) async {
    await _pumpSheet(tester);

    expect(
      find.text(
        'The serial is generated automatically from your completed QSOs.',
      ),
      findsOneWidget,
    );
    // Only the contest exchange line still shows "59 #".
    expect(find.text('59 #'), findsOneWidget);
    // The preview connects the upcoming serial to the fixed RST.
    expect(find.text('Transmitted'), findsOneWidget);
    expect(find.text('59 001'), findsOneWidget);
    expect(find.text('RST fixed at 59'), findsOneWidget);
    expect(
      find.text(
        'The serial follows your QSO count; the console shows it read-only.',
      ),
      findsOneWidget,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('the station panel previews the configured exchange as spoken', (
    tester,
  ) async {
    await _pumpSheet(
      tester,
      configure: (settings) {
        settings
          ..contestId = 'CQ-WW-SSB'
          ..setStationExchangeValue('CQ-WW-SSB', 'cqZone', '5');
      },
    );

    expect(find.text('59 05'), findsOneWidget);
    expect(find.text('RST fixed at 59'), findsOneWidget);
    expect(
      find.text('05 comes from CQ Zone above; the console shows it read-only.'),
      findsOneWidget,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the callsign requests an uppercase keyboard, numeric fields do not',
    (tester) async {
      await _pumpSheet(
        tester,
        configure: (settings) => settings.contestId = 'CQ-WW-SSB',
      );

      expect(
        tester
            .widget<TextField>(find.byKey(const Key('station-callsign')))
            .textCapitalization,
        TextCapitalization.characters,
      );
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'CQ Zone'))
            .textCapitalization,
        TextCapitalization.none,
      );

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('blur commits a station callsign left lowercase by the IME', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);
    final field = tester.widget<TextField>(
      find.byKey(const Key('station-callsign')),
    );
    field.focusNode!.requestFocus();
    await tester.pump();

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'bg1xyz',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 0, end: 6),
      ),
    );
    await tester.pump();
    expect(field.controller!.text, 'bg1xyz');

    field.focusNode!.unfocus();
    await tester.pump();

    expect(field.controller!.text, 'BG1XYZ');
    expect(field.controller!.value.composing, TextRange.empty);
    expect(harness.settings.stationCallsign, 'BG1XYZ');
    expect(harness.container.read(stationCallsignProvider), 'BG1XYZ');

    expect(tester.takeException(), isNull);
  });

  testWidgets('blur commits an open composition on a station exchange', (
    tester,
  ) async {
    final harness = await _pumpSheet(
      tester,
      configure: (settings) => settings.contestId = 'CQ-WW-SSB',
    );
    final field = tester.widget<TextField>(
      find.widgetWithText(TextField, 'CQ Zone'),
    );
    field.focusNode!.requestFocus();
    await tester.pump();

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '07',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await tester.pump();

    field.focusNode!.unfocus();
    await tester.pump();

    expect(field.controller!.value.composing, TextRange.empty);
    final config = harness.settings.stationExchangeConfig('CQ-WW-SSB');
    expect(config['cqZone'], '07');

    expect(tester.takeException(), isNull);
  });

  testWidgets('the preview follows the field while typing', (tester) async {
    await _pumpSheet(
      tester,
      configure: (settings) => settings.contestId = 'CQ-WW-SSB',
    );

    expect(find.text('Not set'), findsOneWidget);
    expect(
      find.text('Fill CQ Zone in My station; a run cannot start without it.'),
      findsOneWidget,
    );

    await tester.enterText(find.widgetWithText(TextField, 'CQ Zone'), '24');
    await tester.pump();

    expect(find.text('59 24'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('switching contest updates contest and station fields at once', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);

    expect(find.text('59 #'), findsOneWidget);
    expect(
      find.text(
        'The serial is generated automatically from your completed QSOs.',
      ),
      findsOneWidget,
    );

    harness.container.read(settingsStateProvider.notifier).contestId =
        'CQ-WW-SSB';
    await tester.pump();
    await tester.pump();

    expect(find.text('59 #'), findsNothing);
    expect(
      find.text(
        'The serial is generated automatically from your completed QSOs.',
      ),
      findsNothing,
    );
    expect(find.text('59 Zone'), findsOneWidget);
    expect(find.text('CQ Zone'), findsOneWidget);
    expect(find.text('My station'), findsOneWidget);

    harness.container.read(settingsStateProvider.notifier).contestId =
        'ARRL-DX';
    await tester.pump();

    expect(
      find.text('59 State/Province (W/VE) / 59 Power (DX)'),
      findsOneWidget,
    );
    expect(find.text('Power'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('running a session locks contest and station but keeps rules', (
    tester,
  ) async {
    await _pumpSheet(tester, running: true);

    expect(
      find.text(
        "Settings can't be changed while a session runs. Stop it first.",
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<SettingsSelectField<String>>(
            find.byType(SettingsSelectField<String>),
          )
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('station-callsign')))
          .enabled,
      isFalse,
    );

    await tester.tap(find.text('Contest rules'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('CQ WPX rules'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'an armed replay locks contest controls and cancelling restores them',
    (tester) async {
      final harness = await _pumpSheet(
        tester,
        configure: (settings) {
          settings
            ..contestId = 'CQ-WW-SSB'
            ..stationCallsign = 'BI1QJQ'
            ..contestDuration = 30
            ..setStationExchangeValue('CQ-WW-SSB', 'cqZone', '5')
            ..armReplay(
              PendingReplay(
                runId: 'wpx-run',
                session: const TrainingSession(
                  contestId: 'CQ-WPX',
                  contestName: 'CQ WPX',
                  modeId: 'run',
                  difficultyId: 'standard',
                ),
                seeds: const TrainingSeeds(questionSeed: 42, audioSeed: 43),
                armedAtUtc: DateTime.utc(2026, 1, 1, 10, 30),
              ),
            );
        },
      );

      expect(find.text('Replay armed'), findsOneWidget);
      expect(find.textContaining('Replaying CQ WPX'), findsOneWidget);
      expect(
        tester
            .widget<SettingsSelectField<String>>(
              find.byType(SettingsSelectField<String>),
            )
            .enabled,
        isFalse,
      );

      await _openTab(tester, 'Training');
      expect(
        tester
            .widget<SegmentedButton<TrainingMode>>(
              find.byType(SegmentedButton<TrainingMode>),
            )
            .onSelectionChanged,
        isNull,
      );
      expect(
        tester
            .widget<DifficultySegmented<String>>(
              find.byType(DifficultySegmented<String>),
            )
            .onChanged,
        isNull,
      );

      await tester.tap(find.text('Cancel replay'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Replay armed'), findsNothing);
      expect(harness.settings.pendingReplay, isNull);
      expect(harness.settings.contestId, 'CQ-WW-SSB');

      await _openTab(tester, 'Contest & station');
      expect(
        tester
            .widget<SettingsSelectField<String>>(
              find.byType(SettingsSelectField<String>),
            )
            .enabled,
        isTrue,
      );
      await _openTab(tester, 'Training');
      expect(
        tester
            .widget<SegmentedButton<TrainingMode>>(
              find.byType(SegmentedButton<TrainingMode>),
            )
            .onSelectionChanged,
        isNotNull,
      );

      // Let the cancellation toast (and its undo offer) close before the test
      // ends.
      await tester.pump(const Duration(seconds: 6));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('past sessions are disabled while a session runs', (
    tester,
  ) async {
    await _pumpSheet(tester, running: true);
    await _openTab(tester, 'System');

    expect(
      find.text("Past sessions can't be opened while a session runs."),
      findsOneWidget,
    );

    await tester.tap(find.text('Past sessions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('No completed sessions yet.'), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('duration clamps to the maximum like the previous settings', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);
    await _openTab(tester, 'Training');

    await tester.enterText(find.byType(TextFormField), '999');
    await tester.pump();

    expect(harness.container.read(trainingOptionsProvider).duration, 120);
    expect(_durationText(tester), '120');
    // Let the "max duration" toast close so no timer stays pending.
    await tester.pump(const Duration(seconds: 3));

    expect(tester.takeException(), isNull);
  });

  testWidgets('a cleared duration box falls back to the stored value on blur', (
    tester,
  ) async {
    final harness = await _pumpSheet(
      tester,
      configure: (settings) => settings.contestDuration = 25,
    );
    await _openTab(tester, 'Training');
    expect(_durationText(tester), '25');

    final duration = find.byType(TextFormField);
    final focusNode = tester
        .widget<EditableText>(
          find.descendant(of: duration, matching: find.byType(EditableText)),
        )
        .focusNode;
    await tester.tap(duration);
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    await tester.enterText(duration, '');
    await tester.pump();
    expect(_durationText(tester), isEmpty);

    // A change made elsewhere (a run starting, a replay being armed) must not
    // fight the operator while the box still has focus.
    harness.container.read(settingsStateProvider.notifier).setDuration(25);
    await tester.pump();
    expect(_durationText(tester), isEmpty);

    focusNode.unfocus();
    await tester.pump();

    expect(
      _durationText(tester),
      '25',
      reason: 'the field must never show a blank duration after blur',
    );
    expect(harness.container.read(trainingOptionsProvider).duration, 25);
    expect(tester.takeException(), isNull);
  });

  testWidgets('incoming accent selection is persisted from the audio tab', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);
    await _openTab(tester, 'Audio');

    expect(harness.settings.incomingAccent, IncomingAccent.auto);

    await tester.tap(find.byType(SettingsSelectField<IncomingAccent>));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('UK').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(harness.settings.incomingAccent, IncomingAccent.uk);
    expect(
      harness.container.read(trainingOptionsProvider).incomingAccent,
      IncomingAccent.uk,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('function keys open the reference and customize all twelve', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);
    await _openTab(tester, 'System');

    await tester.tap(find.text('Function keys'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Keyboard reference'), findsOneWidget);

    await tester.tap(find.text('Customize function keys'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(DropdownButtonFormField<String>), findsNWidgets(12));

    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(harness.settings.functionKeyBindings, hasLength(12));
    expect(
      harness.settings.functionKeyBindings[FunctionKey.f12.index].action,
      OperationAction.wipe,
    );

    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Keyboard reference'), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('a deep link opens the drawer on the requested tab', (
    tester,
  ) async {
    await _pumpSheet(tester, initialTab: SettingsTab.training);

    expect(find.text('Training mode'), findsOneWidget);
    expect(find.text('Duration'), findsOneWidget);
    // The contest/station page stays offstage.
    expect(find.text('My station'), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('a deep link marks the offending field with its issue', (
    tester,
  ) async {
    await _pumpSheet(tester, focusFieldKey: SettingsFocusKeys.stationCallsign);

    expect(find.text('Please set station callsign'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('station-callsign')))
          .autofocus,
      isTrue,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('an exchange deep link marks and focuses the station field', (
    tester,
  ) async {
    await _pumpSheet(
      tester,
      configure: (settings) => settings
        ..contestId = 'CQ-WW-SSB'
        ..stationCallsign = 'BI1QJQ'
        ..contestDuration = 30,
      focusFieldKey: SettingsFocusKeys.exchangeField('cqZone'),
    );

    expect(find.text('59 Zone'), findsOneWidget);
    expect(find.text('Please set CQ Zone'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('a deep link stays read-only while a session runs', (
    tester,
  ) async {
    await _pumpSheet(
      tester,
      running: true,
      focusFieldKey: SettingsFocusKeys.stationCallsign,
    );

    final field = tester.widget<TextField>(
      find.byKey(const Key('station-callsign')),
    );
    expect(field.enabled, isFalse);
    expect(field.autofocus, isFalse);
    // Readiness is frozen during a live session, so the deep link cannot
    // surface an issue hint; the lock note explains why nothing is editable.
    expect(find.text('Please set station callsign'), findsNothing);
    expect(
      find.text(
        "Settings can't be changed while a session runs. Stop it first.",
      ),
      findsOneWidget,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('an active challenge is shown read-only in the drawer', (
    tester,
  ) async {
    final harness = await _pumpSheet(
      tester,
      running: true,
      activeRun: _activeChallengeRun(),
      configure: (settings) {
        settings
          ..contestId = 'CQ-WW-SSB'
          ..contestModeId = TrainingMode.run.id
          ..difficulty = TrainingDifficulty.beginner
          ..incomingAccent = IncomingAccent.auto
          ..contestDuration = 10;
      },
    );

    expect(find.byKey(const Key('challengeArmedBanner')), findsOneWidget);
    expect(find.text('Challenge active'), findsOneWidget);
    expect(find.textContaining('CQ WPX'), findsWidgets);
    expect(find.textContaining('Pile-up'), findsWidgets);
    expect(find.textContaining('Advanced'), findsWidgets);
    expect(find.textContaining('15 min'), findsWidgets);
    expect(find.text('Incoming accent: Japan'), findsOneWidget);
    expect(
      find.textContaining('locked to the challenge parameters'),
      findsWidgets,
    );
    expect(find.text('Cancel challenge'), findsNothing);
    expect(
      find.text(
        'Contest, mode, difficulty, accent and duration are locked by the challenge.',
      ),
      findsNothing,
    );

    // The training tab carries the same read-only banner and locked values.
    await _openTab(tester, 'Training');
    expect(find.byKey(const Key('challengeArmedBanner')), findsOneWidget);
    final options = harness.container.read(trainingOptionsProvider);
    expect(options.mode, TrainingMode.pileup);
    expect(options.duration, 15);

    expect(tester.takeException(), isNull);
  });

  testWidgets('tabs with unfinished settings are labelled for screen readers', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pumpSheet(tester);

    expect(
      find.bySemanticsLabel(RegExp('Contest & station.*1 item to fix')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp('Training.*1 item to fix')),
      findsOneWidget,
    );

    semantics.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the duration deep link lands on the training error', (
    tester,
  ) async {
    await _pumpSheet(
      tester,
      initialTab: SettingsTab.training,
      focusFieldKey: SettingsFocusKeys.trainingDuration,
    );

    expect(
      find.text('Duration must be set and greater than 0'),
      findsOneWidget,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('practice seed and history dialogs open from the drawer', (
    tester,
  ) async {
    await _pumpSheet(tester);

    await _openTab(tester, 'Training');
    await tester.tap(find.text('Practice seed').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Copy question seed'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await _openTab(tester, 'System');
    await tester.tap(find.text('Past sessions'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('No completed sessions yet.'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
  });
}

Future<void> _openTab(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

String _durationText(WidgetTester tester) {
  return tester
      .widget<EditableText>(
        find.descendant(
          of: find.byType(TextFormField),
          matching: find.byType(EditableText),
        ),
      )
      .controller
      .text;
}

typedef _Harness = ({AppSettings settings, ProviderContainer container});

TrainingRunMetadata _activeChallengeRun() => TrainingRunMetadata(
  session: TrainingSession(
    contestId: 'CQ-WPX',
    contestName: 'CQ WPX',
    modeId: TrainingMode.pileup.id,
    difficultyId: TrainingDifficulty.advanced.id,
  ),
  environment: TrainingRunEnvironment(
    seeds: const TrainingSeeds(questionSeed: 778899, audioSeed: 112233),
    accentId: IncomingAccent.japan.id,
    configuredDurationMinutes: 15,
  ),
  start: TrainingRunStart(
    runId: 'challenge-run',
    startedAt: DateTime.utc(2026, 12, 13),
  ),
  challengeTarget: const ChallengeTarget(
    result: TrainingRunScore(score: 9870, qsoCount: 33, correctCount: 32),
    effectiveDurationSeconds: 900,
    challengerCallsign: 'BA4YYY',
  ),
);

Future<_Harness> _pumpSheet(
  WidgetTester tester, {
  bool running = false,
  TrainingRunMetadata? activeRun,
  Locale locale = const Locale('en'),
  SettingsTab initialTab = SettingsTab.contestStation,
  String? focusFieldKey,
  void Function(AppSettings settings)? configure,
}) async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  final settings = AppSettings(prefs: prefs);
  configure?.call(settings);
  final database = _createNeverOpenedDatabase();
  final dxccManager = DxccManager(database: database);
  final dataManager = ContestDataManager(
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
  );
  final manager = running || activeRun != null
      ? _RunningContestManager(
          contestDataManager: dataManager,
          activeRun: activeRun,
        )
      : ContestManager(contestDataManager: dataManager);

  final container = createTestContainer(
    overrides: [
      appBootProvider.overrideWith(() => _ReadyBootNotifier(settings)),
      appDatabaseProvider.overrideWithValue(database),
      dxccManagerProvider.overrideWithValue(dxccManager),
      contestManagerProvider.overrideWithValue(manager),
    ],
  );

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: ToastificationWrapper(
        child: MaterialApp(
          theme: AppTheme.light,
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) {
            AppL10n.current = AppLocalizations.of(context);
            return child ?? const SizedBox.shrink();
          },
          home: Scaffold(
            body: SettingsSheet(
              initialTab: initialTab,
              focusFieldKey: focusFieldKey,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();

  return (settings: settings, container: container);
}

/// Boots straight to `AppBootReady` so the settings providers resolve the
/// injected [AppSettings] without running the startup sequence.
class _ReadyBootNotifier extends AppBootNotifier {
  new(this._settings);

  final AppSettings _settings;

  @override
  AppBootState build() => AppBootReady(AppBootDeps(settings: _settings));
}

class _RunningContestManager extends ContestManager {
  new({required super.contestDataManager, this.activeRun});

  @override
  final TrainingRunMetadata? activeRun;

  @override
  bool get isContestRunning => true;

  @override
  ContestSessionPhase get sessionPhase => ContestSessionPhase.running;

  @override
  Stream<bool> get isContestRunningStream => const Stream<bool>.empty();
}

AppDatabase? _neverOpenedDatabase;

/// The settings widgets may not touch the database, so a lazy executor keeps
/// the tests free of platform channels and the native sqlite library.
AppDatabase _createNeverOpenedDatabase() =>
    _neverOpenedDatabase ??= AppDatabase(
      LazyDatabase(
        () async => throw StateError(
          'The settings widgets must not touch the database.',
        ),
      ),
    );
