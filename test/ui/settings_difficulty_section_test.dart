import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/services.dart';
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
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings/difficulty_draft.dart';
import 'package:ssb_runner/state/settings/training_options_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/difficulty/difficulty_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/difficulty/difficulty_types.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_draft_bar.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_editor.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_effect_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_option_rows.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_section_parts.dart';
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

  testWidgets('the expanded editor exposes every run-mode group', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);

    expect(find.text('Training environment'), findsOneWidget);
    expect(find.text('Adjust settings'), findsOneWidget);
    expect(find.byType(DifficultySummary), findsOneWidget);
    expect(find.byType(DifficultyEditor), findsNothing);

    await _expand(tester);

    expect(find.text('Hide settings'), findsOneWidget);
    expect(find.byType(DifficultyEditor), findsOneWidget);
    for (final group in [
      'Caller voice',
      'Base noise',
      'Caller signal',
      'Advanced voice',
      'Atmospheric noise',
      'Station interference',
      'Operating aids',
    ]) {
      expect(find.text(group), findsOneWidget, reason: group);
    }
    expect(find.text('Caller separation'), findsNothing);
    expect(find.text('Reset'), findsOneWidget);
    expect(find.text('Clear interference'), findsOneWidget);
    expect(harness.settings.difficultySelection.presetId, 'standard');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the duration field keeps its clock icon and minute unit', (
    tester,
  ) async {
    await _pumpSheet(tester);
    expect(find.byIcon(Icons.access_time), findsOneWidget);
    expect(find.text('min'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing a preset creates a draft that can collapse and cancel', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);
    await _expand(tester);

    _slider(tester, 'Caller speed').onChanged!(115);
    await tester.pump();

    var draft = harness.container.read(difficultyDraftProvider)!;
    expect(draft.incoming.voice.speedPercent, 115);
    expect(draft.sourcePresetId, 'standard');
    expect(harness.settings.difficultySelection.presetId, 'standard');
    expect(find.text('Custom · Unsaved'), findsOneWidget);
    expect(find.byType(DifficultyDraftBar), findsOneWidget);

    // Collapse without losing the draft.
    await _tapText(tester, 'Hide settings');
    expect(find.byType(DifficultyEditor), findsNothing);
    expect(find.text('1.15×'), findsOneWidget);
    expect(find.byType(DifficultyDraftBar), findsOneWidget);

    await _expand(tester);
    draft = harness.container.read(difficultyDraftProvider)!;
    expect(draft.incoming.voice.speedPercent, 115);

    await _tapInDraftBar(tester, 'Cancel');
    expect(harness.container.read(difficultyDraftProvider), isNull);
    expect(find.byType(DifficultyDraftBar), findsNothing);
    expect(_slider(tester, 'Caller speed').value, 108);
    expect(harness.settings.difficultySelection.presetId, 'standard');
    expect(harness.settings.difficultySelection.slot, isNull);
  });

  testWidgets('draft edits cover sliders, switches, tiers and effects', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);
    await _expand(tester);

    _slider(tester, 'Base SNR').onChanged!(12);
    _switchTile(tester, 'Receiver hiss').onChanged!(false);
    _switchTile(tester, 'In-signal noise').onChanged!(false);
    _switchTile(tester, 'Stage hints').onChanged!(true);
    await tester.pump();

    var draft = harness.container.read(difficultyDraftProvider)!;
    expect(draft.incoming.noise.targetSnrDb, 12);
    expect(draft.incoming.noise.receiverHiss, isFalse);
    expect(draft.incoming.noise.inSignalNoise, isFalse);
    expect(draft.incoming.stageHints, isTrue);

    // With both base-noise sources off the SNR slider is disabled and the
    // reference note explains why.
    expect(_slider(tester, 'Base SNR').onChanged, isNull);
    expect(
      find.text(
        'Base noise is off. The saved SNR still sets the reference for interference.',
      ),
      findsOneWidget,
    );
    _switchTile(tester, 'Receiver hiss').onChanged!(true);
    _switchTile(tester, 'In-signal noise').onChanged!(true);
    await tester.pump();
    expect(_slider(tester, 'Base SNR').onChanged, isNotNull);

    _tierRow(tester, 'TX compression').spec.onChanged!(DifficultyTier.strong);
    await tester.pump();
    draft = harness.container.read(difficultyDraftProvider)!;
    expect(draft.incoming.voice.compression, DifficultyTier.strong);

    // Tier and enabled state are independent records.
    _effectTier(tester, DifficultyEffectId.qsb).onChanged!(
      DifficultyTier.strong,
    );
    await tester.pump();
    _effectCheckbox(tester, DifficultyEffectId.qsb).onChanged!(false);
    await tester.pump();
    draft = harness.container.read(difficultyDraftProvider)!;
    expect(effectOf(draft, DifficultyEffectId.qsb).enabled, isFalse);
    expect(effectOf(draft, DifficultyEffectId.qsb).tier, DifficultyTier.strong);
    _effectCheckbox(tester, DifficultyEffectId.qsb).onChanged!(true);
    await tester.pump();

    // A disabled adjacent-station parent disables its children but keeps
    // their remembered tier and selection.
    _effectCheckbox(tester, DifficultyEffectId.adjacent).onChanged!(false);
    await tester.pump();
    expect(_effectCheckbox(tester, DifficultyEffectId.leak).onChanged, isNull);
    expect(_effectTier(tester, DifficultyEffectId.splatter).onChanged, isNull);
    _effectCheckbox(tester, DifficultyEffectId.adjacent).onChanged!(true);
    await tester.pump();
    expect(
      _effectCheckbox(tester, DifficultyEffectId.leak).onChanged,
      isNotNull,
    );
    expect(
      _effectTier(tester, DifficultyEffectId.splatter).onChanged,
      isNotNull,
    );

    // RTTY starts disabled with a weak remembered tier and can be enabled.
    expect(effectOf(draft, DifficultyEffectId.rtty).enabled, isFalse);
    _effectCheckbox(tester, DifficultyEffectId.rtty).onChanged!(true);
    await tester.pump();
    draft = harness.container.read(difficultyDraftProvider)!;
    expect(effectOf(draft, DifficultyEffectId.rtty).enabled, isTrue);
    expect(effectOf(draft, DifficultyEffectId.rtty).tier, DifficultyTier.weak);
  });

  testWidgets('clear interference off but keeps separation and hints', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);
    await _expand(tester);

    await _tapText(tester, 'Clear interference');
    final draft = harness.container.read(difficultyDraftProvider)!;
    expect(draft.incoming.noise.receiverHiss, isFalse);
    expect(draft.incoming.noise.inSignalNoise, isFalse);
    for (final id in interferenceEffectIds) {
      expect(effectOf(draft, id).enabled, isFalse, reason: id.name);
    }
    expect(
      draft.pileup.separation,
      DifficultyPresetRegistry.standardConfig.pileup.separation,
    );
    expect(draft.incoming.voice.speedPercent, 108);
    expect(draft.incoming.stageHints, isFalse);

    await _tapText(tester, 'Hide settings');
    expect(find.text('No interference'), findsOneWidget);

    // Reset restores every value of the source preset.
    await _expand(tester);
    await _tapText(tester, 'Reset');
    final reset = harness.container.read(difficultyDraftProvider)!;
    expect(reset, DifficultyPresetRegistry.standardConfig);
  });

  testWidgets('selecting custom initializes the slot from the current preset', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);

    await _tapDifficultyOption(tester, 'Custom');
    var selection = harness.settings.difficultySelection;
    expect(selection.isCustom, isTrue);
    expect(selection.slot, DifficultyPresetRegistry.standardConfig);
    expect(find.text('Hide settings'), findsOneWidget);
    expect(find.text('From Standard'), findsOneWidget);

    await _tapDifficultyOption(tester, 'Advanced');
    selection = harness.settings.difficultySelection;
    expect(selection.presetId, 'advanced');
    expect(selection.slot, DifficultyPresetRegistry.standardConfig);

    await _tapDifficultyOption(tester, 'Custom');
    selection = harness.settings.difficultySelection;
    expect(selection.isCustom, isTrue);
    expect(selection.slot, DifficultyPresetRegistry.standardConfig);
  });

  testWidgets('applying a draft saves the custom slot and the header source', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);
    await _expand(tester);

    _slider(tester, 'Caller speed').onChanged!(115);
    await tester.pump();
    await _tapInDraftBar(tester, 'Apply');
    await tester.pump(const Duration(milliseconds: 300));

    final selection = harness.settings.difficultySelection;
    expect(selection.isCustom, isTrue);
    expect(selection.slot!.incoming.voice.speedPercent, 115);
    expect(harness.container.read(difficultyDraftProvider), isNull);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('From Standard'), findsOneWidget);

    // Let the toast timer finish before the test ends.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('applying over an existing slot asks before replacing it', (
    tester,
  ) async {
    final custom = editSpeedPercent(
      DifficultyPresetRegistry.standardConfig,
      120,
    );
    final harness = await _pumpSheet(
      tester,
      selection: DifficultySelection.custom(custom),
    );
    await _tapDifficultyOption(tester, 'Standard');
    await _expand(tester);

    _slider(tester, 'Caller speed').onChanged!(115);
    await tester.pump();
    await _tapInDraftBar(tester, 'Apply');
    await tester.pump();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Replace custom settings?'), findsOneWidget);
    expect(find.textContaining('Custom (from Standard)'), findsOneWidget);

    await _tapDialog(tester, 'Cancel');
    expect(harness.settings.difficultySelection.presetId, 'standard');
    expect(harness.container.read(difficultyDraftProvider), isNotNull);

    await _tapInDraftBar(tester, 'Apply');
    await tester.pump();
    await _tapDialog(tester, 'Replace');
    await tester.pump(const Duration(milliseconds: 300));

    final selection = harness.settings.difficultySelection;
    expect(selection.isCustom, isTrue);
    expect(selection.slot!.incoming.voice.speedPercent, 115);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
    'switching presets discards an unsaved draft after confirmation',
    (tester) async {
      final harness = await _pumpSheet(tester);
      await _expand(tester);
      _slider(tester, 'Caller speed').onChanged!(115);
      await tester.pump();

      await _tapDifficultyOption(tester, 'Beginner');
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Unsaved'), findsOneWidget);
      expect(
        find.text('Switching discards your unsaved draft.'),
        findsOneWidget,
      );

      await _tapDialog(tester, 'Cancel');
      expect(harness.settings.difficultySelection.presetId, 'standard');
      expect(harness.container.read(difficultyDraftProvider), isNotNull);

      await _tapDifficultyOption(tester, 'Beginner');
      await tester.pump();
      await _tapDialog(tester, 'Discard changes');
      await tester.pump(const Duration(milliseconds: 300));

      expect(harness.settings.difficultySelection.presetId, 'beginner');
      expect(harness.container.read(difficultyDraftProvider), isNull);
    },
  );

  testWidgets(
    'pile-up controls prompt, reset and switch modes while keeping values',
    (tester) async {
      final harness = await _pumpSheet(tester);
      await _tapMode(tester, 'Pile-up');
      await _expand(tester);

      expect(find.text('Caller separation'), findsOneWidget);
      expect(find.text('Start interval · 350–600 ms'), findsOneWidget);
      expect(find.text('Base letter gap'), findsOneWidget);
      expect(find.text('Weakest caller SNR'), findsOneWidget);

      // Changing the station count asks first and a cancel leaves no draft.
      _stations(tester).onChanged!(4);
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text(
          'Changing the station count may change the question sequence.',
        ),
        findsOneWidget,
      );
      await _tapDialog(tester, 'Cancel');
      expect(harness.container.read(difficultyDraftProvider), isNull);

      // A draft without a station-change resets directly to the source preset.
      _overlap(tester).onChanged!(PileupOverlap.high);
      await tester.pump();
      expect(
        harness.container.read(difficultyDraftProvider)!.pileup.layout.overlap,
        PileupOverlap.high,
      );
      await _tapText(tester, 'Reset');
      expect(
        harness.container.read(difficultyDraftProvider),
        DifficultyPresetRegistry.standardConfig,
      );

      // Changing the station count after editing asks on reset too.
      _stations(tester).onChanged!(4);
      await tester.pump();
      await _tapDialog(tester, 'Continue');
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        harness.container.read(difficultyDraftProvider)!.pileup.layout.stations,
        4,
      );
      await _tapText(tester, 'Reset');
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);
      await _tapDialog(tester, 'Continue');
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        harness.container.read(difficultyDraftProvider),
        DifficultyPresetRegistry.standardConfig,
      );

      // Choosing the already-selected count is a no-op.
      _stations(tester).onChanged!(4);
      await tester.pump();
      await _tapDialog(tester, 'Continue');
      await tester.pump(const Duration(milliseconds: 300));
      _pileupOption(tester, DifficultyPileupControl.stations).actions.onCount!(
        4,
      );
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);

      _overlap(tester).onChanged!(PileupOverlap.high);
      _slider(tester, 'Weakest caller SNR').onChanged!(12);
      await tester.pump();
      final draft = harness.container.read(difficultyDraftProvider)!;
      expect(draft.pileup.layout.overlap, PileupOverlap.high);
      expect(draft.pileup.layout.weakestSnrDb, 12);
      expect(find.text('Start interval · 250–450 ms'), findsOneWidget);

      // A draft that changed the count also adds the count warning when a
      // preset is selected.
      await _tapDifficultyOption(tester, 'Beginner');
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.textContaining('Changing the station count may change'),
        findsOneWidget,
      );
      expect(find.textContaining('Switching discards'), findsOneWidget);
      await _tapDialog(tester, 'Cancel');

      // Switching to Run hides the pile-up-only groups but keeps the draft.
      await _tapMode(tester, 'Run');
      expect(find.text('Caller separation'), findsNothing);
      expect(find.byType(DifficultyEditor), findsOneWidget);
      expect(harness.container.read(difficultyDraftProvider), isNotNull);
    },
  );

  testWidgets('choosing a different-count preset asks without a draft', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester);
    await _tapMode(tester, 'Pile-up');
    await _tapDifficultyOption(tester, 'Advanced');
    await tester.pump();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Total stations'), findsWidgets);
    await _tapDialog(tester, 'Cancel');
    expect(harness.settings.difficultySelection.presetId, 'standard');

    await _tapDifficultyOption(tester, 'Advanced');
    await tester.pump();
    await _tapDialog(tester, 'Continue');
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.settings.difficultySelection.presetId, 'advanced');
  });

  testWidgets('a corrupt stored record shows the fallback note', (
    tester,
  ) async {
    final harness = await _pumpSheet(tester, rawRecord: '{broken');
    expect(harness.settings.difficultyRecordIssue.name, 'corrupt');
    expect(
      find.text('Saved settings unavailable. Using Standard.'),
      findsOneWidget,
    );
    expect(harness.settings.difficultySelection.presetId, 'standard');
  });

  testWidgets('a pending replay locks the environment to its snapshot', (
    tester,
  ) async {
    final replay = _pendingReplay();
    await _pumpSheet(
      tester,
      configure: (settings) => settings.armReplay(replay),
    );

    expect(find.text('View settings'), findsOneWidget);
    await _tapText(tester, 'View settings');

    expect(find.byType(DifficultyEditor), findsOneWidget);
    expect(find.text('From Standard'), findsOneWidget);
    final selector = tester.widget<DifficultySegmented<String>>(
      find.byType(DifficultySegmented<String>),
    );
    expect(selector.selected, 'custom');
    expect(selector.onChanged, isNull);
    expect(_slider(tester, 'Caller speed').value, 122);
    expect(_slider(tester, 'Caller speed').onChanged, isNull);
    expect(find.text('Reset'), findsNothing);
  });

  testWidgets('a pending challenge also locks the snapshot view', (
    tester,
  ) async {
    final challenge = _pendingChallenge();
    await _pumpSheet(
      tester,
      configure: (settings) => settings.armChallenge(challenge),
    );

    expect(find.text('View settings'), findsOneWidget);
    await _tapText(tester, 'View settings');
    expect(find.text('From Standard'), findsOneWidget);
    expect(_slider(tester, 'Caller speed').value, 122);
    expect(_slider(tester, 'Caller speed').onChanged, isNull);
  });

  testWidgets('a live run shows the frozen snapshot read-only', (tester) async {
    final snapshot = _snapshot(modeId: 'pileup');
    final metadata = _runMetadata(modeId: 'pileup', snapshot: snapshot);
    await _pumpSheet(tester, activeRun: metadata);

    expect(find.text('Read only'), findsOneWidget);
    expect(
      find.text('Viewing a session snapshot. Your settings stay intact.'),
      findsOneWidget,
    );
    expect(find.text('View settings'), findsOneWidget);
    await _tapText(tester, 'View settings');
    expect(_slider(tester, 'Caller speed').onChanged, isNull);
    expect(find.text('Reset'), findsNothing);
  });

  testWidgets('a live run with an unusable snapshot falls back to Standard', (
    tester,
  ) async {
    final metadata = _runMetadata(modeId: 'run');
    final harness = await _pumpSheet(tester, activeRun: metadata);

    expect(
      harness.container.read(trainingOptionsProvider).difficultyId,
      'standard',
    );
    expect(find.text('Read only'), findsOneWidget);
  });

  testWidgets('closing the sheet guards an unsaved draft', (tester) async {
    final harness = await _pumpSheet(tester);
    await _expand(tester);
    _slider(tester, 'Caller speed').onChanged!(115);
    await tester.pump();

    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Unsaved'), findsOneWidget);
    await _tapDialog(tester, 'Cancel');
    expect(find.byType(SettingsSheet), findsOneWidget);
    expect(harness.container.read(difficultyDraftProvider), isNotNull);

    // Escape and the system back gesture both route through the guard.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AlertDialog), findsOneWidget);
    await _tapDialog(tester, 'Cancel');

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AlertDialog), findsOneWidget);
    await _tapDialog(tester, 'Discard changes');
    await tester.pump(const Duration(milliseconds: 300));
    expect(harness.container.read(difficultyDraftProvider), isNull);
    expect(find.byType(SettingsSheet), findsNothing);
  });

  testWidgets('a rejected difficulty write shows the save error', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance = _FailingWritePreferences();
    final harness = await _pumpSheet(tester);

    await _tapDifficultyOption(tester, 'Advanced');
    await tester.pump(const Duration(milliseconds: 200));

    expect(harness.settings.difficultySelection.presetId, 'standard');
    expect(
      find.text('Cannot save. Check storage permissions and try again.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets('closing without a draft needs no confirmation', (tester) async {
    await _pumpSheet(tester);
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SettingsSheet), findsNothing);
  });
}

Future<void> _expand(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Adjust settings'));
  await tester.pump();
  await tester.tap(find.text('Adjust settings'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Slider _slider(WidgetTester tester, String label) {
  final row = find.byWidgetPredicate(
    (widget) => widget is DifficultySliderRow && widget.spec.label == label,
  );
  return tester.widget<Slider>(
    find.descendant(of: row, matching: find.byType(Slider)),
  );
}

CheckboxListTile _switchTile(WidgetTester tester, String label) {
  final row = find.byWidgetPredicate(
    (widget) => widget is DifficultySwitchRow && widget.spec.label == label,
  );
  return tester.widget<CheckboxListTile>(
    find.descendant(of: row, matching: find.byType(CheckboxListTile)),
  );
}

DifficultyTierRow _tierRow(WidgetTester tester, String label) {
  final row = find.byWidgetPredicate(
    (widget) => widget is DifficultyTierRow && widget.spec.label == label,
  );
  return tester.widget<DifficultyTierRow>(row);
}

Finder _effectRow(DifficultyEffectId id) => find.byWidgetPredicate(
  (widget) => widget is DifficultyEffectOptionRow && widget.option.id == id,
);

Checkbox _effectCheckbox(WidgetTester tester, DifficultyEffectId id) =>
    tester.widget<Checkbox>(
      find.descendant(of: _effectRow(id), matching: find.byType(Checkbox)),
    );

DifficultySegmented<DifficultyTier> _effectTier(
  WidgetTester tester,
  DifficultyEffectId id,
) => tester.widget<DifficultySegmented<DifficultyTier>>(
  find.descendant(
    of: _effectRow(id),
    matching: find.byType(DifficultySegmented<DifficultyTier>),
  ),
);

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pump();
  await tester.tap(find.text(text));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tapInDraftBar(WidgetTester tester, String text) async {
  final finder = find.descendant(
    of: find.byType(DifficultyDraftBar),
    matching: find.text(text),
  );
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tapDifficultyOption(WidgetTester tester, String label) async {
  final finder = find.descendant(
    of: find.byType(DifficultySegmented<String>),
    matching: find.text(label),
  );
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tapDialog(WidgetTester tester, String label) async {
  final finder = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.text(label),
  );
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tapMode(WidgetTester tester, String label) async {
  final finder = find.descendant(
    of: find.byType(SegmentedButton<TrainingMode>),
    matching: find.text(label),
  );
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

DifficultySegmented<int> _stations(WidgetTester tester) => tester
    .widget<DifficultySegmented<int>>(find.byType(DifficultySegmented<int>));

DifficultySegmented<PileupOverlap> _overlap(WidgetTester tester) =>
    tester.widget<DifficultySegmented<PileupOverlap>>(
      find.byType(DifficultySegmented<PileupOverlap>),
    );

DifficultyPileupOptionRow _pileupOption(
  WidgetTester tester,
  DifficultyPileupControl kind,
) => tester.widget<DifficultyPileupOptionRow>(
  find.byWidgetPredicate(
    (widget) => widget is DifficultyPileupOptionRow && widget.kind == kind,
  ),
);

DifficultySnapshot _snapshot({String modeId = 'run', int speed = 122}) =>
    DifficultySnapshot.capture(
      resolveDifficulty(
        editSpeedPercent(DifficultyPresetRegistry.standardConfig, speed),
        modeId: modeId,
        custom: true,
      ),
    );

PendingReplay _pendingReplay({String modeId = 'run'}) => PendingReplay(
  runId: 'replay-1',
  session: TrainingSession(
    contestId: 'CQ-WW-SSB',
    contestName: 'CQ WW',
    modeId: modeId,
    difficultyId: 'custom',
  ).withSnapshot(_snapshot(modeId: modeId)),
  seeds: const TrainingSeeds(questionSeed: 3, audioSeed: 4),
  armedAtUtc: DateTime.utc(2026),
);

PendingChallenge _pendingChallenge() => PendingChallenge(
  session: const TrainingSession(
    contestId: 'CQ-WW-SSB',
    contestName: 'CQ WW',
    modeId: 'run',
    difficultyId: 'custom',
  ).withSnapshot(_snapshot()),
  setup: const TrainingSetup(
    seeds: TrainingSeeds(questionSeed: 5, audioSeed: 6),
    durationMinutes: 10,
  ),
  target: const ChallengeTarget(
    result: TrainingRunScore(score: 10, qsoCount: 1, correctCount: 1),
    effectiveDurationSeconds: 60,
  ),
  armedAtUtc: DateTime.utc(2026),
);

TrainingRunMetadata _runMetadata({
  required String modeId,
  DifficultySnapshot? snapshot,
}) => TrainingRunMetadata(
  session: TrainingSession(
    contestId: 'CQ-WW-SSB',
    contestName: 'CQ WW',
    modeId: modeId,
    difficultyId: 'custom',
  ).withSnapshot(snapshot),
  environment: const TrainingRunEnvironment(
    seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
    configuredDurationMinutes: 10,
  ),
  start: TrainingRunStart(
    runId: 'run-1',
    startedAt: DateTime.utc(2026),
    appVersion: '0.5.0',
  ),
);

typedef _Harness = ({AppSettings settings, ProviderContainer container});

Future<_Harness> _pumpSheet(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
  SettingsTab initialTab = SettingsTab.training,
  bool running = false,
  TrainingRunMetadata? activeRun,
  DifficultySelection? selection,
  String? rawRecord,
  void Function(AppSettings settings)? configure,
}) async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  if (rawRecord != null) {
    await prefs.setString('setting_difficulty_record_v1', rawRecord);
  }
  final settings = AppSettings(prefs: prefs);
  if (selection != null) {
    await settings.saveDifficultySelection(selection);
  }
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
          home: Scaffold(body: SettingsSheet(initialTab: initialTab)),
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

final class _FailingWritePreferences extends InMemorySharedPreferencesAsync {
  new() : super.empty();

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) => Future<bool>.error(StateError('disk full'));
}
