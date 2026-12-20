import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_alert_state.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_output_monitor.dart';
import 'package:ssb_runner/audio/audio_output_probe.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_page/app_topbar.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_providers.dart';
import 'package:ssb_runner/ui/main_page/main_page.dart';
import 'package:ssb_runner/ui/main_page/qso_console.dart';
import 'package:ssb_runner/ui/main_page/qso_log_panel.dart';
import 'package:ssb_runner/ui/main_page/session_panel.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

import 'test_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  for (final size in const [Size(1280, 720), Size(1024, 700), Size(900, 640)]) {
    testWidgets(
      'A Console layout fits ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        await _pumpMainPage(tester, size);

        expect(tester.takeException(), isNull);
        expect(find.text('SSB Runner'), findsWidgets);
        expect(find.byKey(const Key('appBrandMark')), findsOneWidget);
        // The session header and the rules card both name the contest.
        expect(find.text('CQ WPX'), findsWidgets);
        expect(find.text('QSO Records'), findsOneWidget);
        // The console and the log header both name the received exchange.
        expect(find.text('Rcvd'), findsNWidgets(2));
        expect(find.text('Sent'), findsOneWidget);
        expect(find.text('This session'), findsOneWidget);
        expect(find.text('Contest rules'), findsOneWidget);
        expect(find.text('Start training'), findsOneWidget);

        // The topbar and the action row both expose the keyboard reference,
        // including when the action buttons wrap at the minimum width.
        expect(find.byIcon(Icons.keyboard_outlined), findsNWidgets(2));

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('A Console layout fits Japanese at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      await _pumpMainPage(tester, size, locale: const Locale('ja'));

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('appBrandMark')), findsOneWidget);
      expect(find.text('CQ WPX'), findsWidgets);
      expect(find.text('今回の練習'), findsOneWidget);
      expect(find.text('コンテストルール'), findsOneWidget);
      expect(find.text('練習を開始'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });
  }

  // Design §7.2: the badge may insert a 40 dp slot, but the topbar must stay
  // 64 dp high and overflow-free at the minimum window with the largest text.
  for (final locale in const [Locale('en'), Locale('ja')]) {
    testWidgets('the audio badge keeps the topbar whole at 1108x796 '
        '(${locale.languageCode}, 1.3x)', (tester) async {
      final monitor = AudioOutputMonitor(
        sources: AudioMonitorSources(
          probe: const UnsupportedAudioOutputProbe(),
          readEngine: () => AudioEngineStatus.unknown,
        ),
        disabled: true,
      );
      monitor.snapshot.value = const AudioMonitorSnapshot(
        output: AudioOutputStatus(
          volume: 0.05,
          device: AudioOutputDevice(deviceName: 'Speakers'),
        ),
        reason: AudioAlertReason.low,
      );

      await _pumpMainPage(
        tester,
        const Size(1108, 796),
        locale: locale,
        textScale: 1.3,
        audioMonitor: monitor,
      );

      expect(find.byKey(const Key('audioStatusBadge')), findsOneWidget);
      expect(tester.getSize(find.byType(AppTopbar)).height, 64);
      expect(tester.takeException(), isNull);
      monitor.dispose();
    });
  }

  testWidgets(
    'topbar trailing actions run primary to secondary, left to right',
    (tester) async {
      await _pumpMainPage(tester, const Size(1280, 720));

      final topbar = find.byType(AppTopbar);
      Finder inTopbar(Finder finder) =>
          find.descendant(of: topbar, matching: finder);

      // Material 3: most-used trailing actions sit closest to the leading edge.
      // The wide tonal listening review action leads the icon-only utilities.
      final trailing = <Finder>[
        inTopbar(find.byKey(const Key('listeningReviewTopbarButton'))),
        inTopbar(find.byKey(const Key('leaderboardEntryButton'))),
        inTopbar(find.byIcon(Icons.emoji_events_outlined)),
        inTopbar(find.byIcon(Icons.keyboard_outlined)),
        inTopbar(find.byIcon(Icons.dark_mode_outlined)),
        inTopbar(find.byIcon(Icons.settings_outlined)),
      ];
      final centers = trailing.map((finder) {
        expect(finder, findsOneWidget);
        return tester.getCenter(finder).dx;
      }).toList();
      for (var i = 1; i < centers.length; i++) {
        expect(
          centers[i],
          greaterThan(centers[i - 1]),
          reason: 'trailing actions must be ranked from most to least used',
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the topbar keeps the listening review as its only tonal action',
    (tester) async {
      await _pumpMainPage(tester, const Size(1280, 720));

      final topbar = find.byType(AppTopbar);
      final review = tester.widget<FilledButton>(
        find.byKey(const Key('listeningReviewTopbarButton')),
      );
      expect(
        review.style?.backgroundColor?.resolve(<WidgetState>{}),
        isNotNull,
        reason: 'the primary action keeps its tonal emphasis',
      );

      final iconButtons = tester.widgetList<IconButton>(
        find.descendant(of: topbar, matching: find.byType(IconButton)),
      );
      expect(iconButtons, isNotEmpty);
      for (final button in iconButtons) {
        expect(
          button.style?.backgroundColor?.resolve(<WidgetState>{}),
          isNull,
          reason: 'only the listening review action may carry a tonal fill',
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  // Issue #97: crossing the 1000 px threshold used to swap the console grid's
  // root widget, unmounting the console and re-subscribing to a stream that
  // only accepted one listener. The draft survives only if nothing was rebuilt.
  testWidgets(
    'resizing across 1000 px keeps the console mounted with its draft',
    (tester) async {
      await _pumpMainPage(tester, const Size(1280, 800));

      final callField = find.byKey(const Key('call-field'));
      await tester.enterText(callField, 'BH4XYZ');
      await tester.pump();
      expect(tester.widget<TextField>(callField).controller!.text, 'BH4XYZ');

      tester.view.physicalSize = const Size(900, 800);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(QsoConsole), findsOneWidget);
      expect(find.byType(QsoLogPanel), findsOneWidget);
      expect(
        tester.widget<TextField>(callField).controller!.text,
        'BH4XYZ',
        reason: 'narrowing must not rebuild the console',
      );
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(1280, 800);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        tester.widget<TextField>(callField).controller!.text,
        'BH4XYZ',
        reason: 'widening back must not rebuild the console either',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a muted output blocks RUN before the session starts', (
    tester,
  ) async {
    final monitor = AudioOutputMonitor(
      sources: AudioMonitorSources(
        probe: const UnsupportedAudioOutputProbe(),
        readEngine: () => AudioEngineStatus.unknown,
      ),
      disabled: true,
    );
    monitor.snapshot.value = const AudioMonitorSnapshot(
      reason: AudioAlertReason.muted,
    );

    final settings = await _pumpMainPage(
      tester,
      const Size(1280, 720),
      audioMonitor: monitor,
    );
    settings
      ..stationCallsign = 'BI1QJQ'
      ..contestDuration = 30;
    await tester.pump();
    expect(find.text('Ready'), findsOneWidget);

    await tester.tap(find.text('Start training'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      find.text('System output is muted; call audio will not be heard'),
      findsOneWidget,
    );
    expect(find.text('Start anyway'), findsOneWidget);

    // Dismissing the dialog must not start the session.
    await tester.tapAt(const Offset(4, 4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Start anyway'), findsNothing);
    expect(find.text('Pause training'), findsNothing);

    expect(tester.takeException(), isNull);
    monitor.dispose();
  });

  testWidgets('fixing the gaps flips the chip to ready and clears the badge', (
    tester,
  ) async {
    final settings = await _pumpMainPage(tester, const Size(1280, 720));

    expect(find.text('2 to fix'), findsOneWidget);
    expect(find.byKey(const Key('settingsIssueBadge')), findsOneWidget);

    settings
      ..stationCallsign = 'BI1QJQ'
      ..contestDuration = 30;
    await tester.pump();

    // CQ WPX needs no exchange field, so these two values make it ready.
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('2 to fix'), findsNothing);
    expect(find.byKey(const Key('settingsIssueBadge')), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('start shows a checklist that links into the settings drawer', (
    tester,
  ) async {
    await _pumpMainPage(tester, const Size(1280, 720));

    expect(find.text('2 to fix'), findsOneWidget);
    expect(find.text('Ready'), findsNothing);

    await tester.tap(find.text('Start training'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Cannot start yet'), findsOneWidget);
    expect(find.text('Please set station callsign'), findsOneWidget);
    expect(
      find.text('Duration must be set and greater than 0'),
      findsOneWidget,
    );
    expect(
      find.text('Settings › Contest & station › My station'),
      findsOneWidget,
    );
    expect(find.text('Settings › Training'), findsOneWidget);

    // A row is a deep link: the dialog closes and the drawer opens on the tab
    // that owns the field, with the issue shown inline.
    await tester.tap(find.text('Please set station callsign'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Cannot start yet'), findsNothing);
    expect(find.text('My station'), findsOneWidget);
    expect(find.text('Please set station callsign'), findsOneWidget);
    expect(find.text('Duration must be set and greater than 0'), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('the pending chip opens the checklist without pressing start', (
    tester,
  ) async {
    await _pumpMainPage(tester, const Size(1280, 720));

    expect(find.text('2 to fix'), findsOneWidget);
    expect(find.text('Cannot start yet'), findsNothing);

    await tester.tap(find.byKey(const Key('sessionStatusChip')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Cannot start yet'), findsOneWidget);
    expect(find.text('Please set station callsign'), findsOneWidget);
    expect(
      find.text('Duration must be set and greater than 0'),
      findsOneWidget,
    );

    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Cannot start yet'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the ready chip is inert and the footer has no banner', (
    tester,
  ) async {
    final settings = await _pumpMainPage(tester, const Size(1280, 720));

    settings
      ..stationCallsign = 'BI1QJQ'
      ..contestDuration = 30;
    await tester.pump();

    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('2 to fix'), findsNothing);

    // V2: the chip keeps the primary container fill but the check and label
    // use the brand blue, not the darker onPrimaryContainer role.
    final chip = tester.widget<Container>(
      find.byKey(const Key('sessionStatusChip')),
    );
    expect(
      (chip.decoration! as BoxDecoration).color,
      AppTheme.lightScheme.primaryContainer,
    );
    expect(
      tester.widget<Text>(find.text('Ready')).style?.color,
      AppTheme.lightScheme.primary,
    );

    await tester.tap(find.byKey(const Key('sessionStatusChip')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Cannot start yet'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an armed replay drives the topbar, rules and sent preview', (
    tester,
  ) async {
    final settings = await _pumpMainPage(tester, const Size(1280, 720));
    settings
      ..contestId = 'CQ-WW-SSB'
      ..stationCallsign = 'BI1QJQ'
      ..contestDuration = 30
      ..setStationExchangeValue('CQ-WW-SSB', 'cqZone', '5');
    await tester.pump();

    settings.armReplay(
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
    await tester.pump();

    // The ordinary setting is still CQ WW; the whole UI shows the snapshot.
    expect(settings.contestId, 'CQ-WW-SSB');
    expect(find.text('CQ WPX'), findsWidgets);
    expect(find.text('Replay armed'), findsOneWidget);
    expect(find.textContaining('You send: 59 + serial number'), findsOneWidget);
    expect(find.text('001'), findsOneWidget);

    settings.clearPendingReplay();
    await tester.pump();

    expect(find.text('CQ WW'), findsWidgets);
    expect(find.text('Replay armed'), findsNothing);
    expect(find.text('05'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final replayCase in _replayHeaderCases) {
    final language = replayCase.locale.languageCode;

    testWidgets('armed replay header fits 1024x700 ($language)', (
      tester,
    ) async {
      final settings = await _pumpMainPage(
        tester,
        const Size(1024, 700),
        locale: replayCase.locale,
      );
      settings.armReplay(_armedReplay());
      await tester.pump();

      final header = find.byKey(const Key('sessionHeader'));
      final capsule = find.byKey(const Key('replayStatusCapsule'));
      final panel = find.byKey(const Key('replayDetailPanel'));

      // The card reserves no body strip for the replay.
      expect(find.byKey(const Key('replayArmedBanner')), findsNothing);
      expect(
        find.descendant(of: header, matching: find.text(replayCase.mode)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: header, matching: find.text(replayCase.difficulty)),
        findsOneWidget,
      );
      expect(find.descendant(of: header, matching: capsule), findsOneWidget);
      _expectNoClippedText(tester, header);

      // The capsule keeps a 48dp tap target.
      expect(tester.getSize(capsule).height, greaterThanOrEqualTo(48));
      expect(find.text(replayCase.startReplay), findsOneWidget);

      // Opening the panel never pushes the timer: the body keeps its place.
      final timerTop = tester.getTopLeft(find.text('00:00:00'));
      await tester.tap(capsule);
      await tester.pump();
      await tester.pump();

      expect(panel, findsOneWidget);
      expect(
        find.descendant(of: panel, matching: find.text(replayCase.panelTitle)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: panel, matching: find.text(replayCase.cancel)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: panel, matching: find.text(replayCase.collapse)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: panel,
          matching: find.textContaining(replayCase.armedAt),
        ),
        findsWidgets,
      );
      _expectNoClippedText(tester, panel);
      expect(
        tester.getSize(find.byKey(const Key('replayPanelCancel'))).height,
        48,
      );
      expect(tester.getTopLeft(find.text('00:00:00')), timerTop);

      // The popover is a fixed 320dp card, stays inside the window and keeps
      // its right edge on the capsule instead of filling the overlay.
      final panelRect = tester.getRect(panel);
      final capsuleRect = tester.getRect(capsule);
      expect(panelRect.width, 320);
      expect(panelRect.width, lessThanOrEqualTo(340));
      expect(panelRect.height, lessThanOrEqualTo(440));
      expect(panelRect.height, lessThanOrEqualTo(700 * 0.8));
      expect(panelRect.right, closeTo(capsuleRect.right, 1));
      expect(panelRect.left, greaterThanOrEqualTo(8));
      expect(panelRect.right, lessThanOrEqualTo(1024 - 8));
      expect(panelRect.bottom, lessThanOrEqualTo(700 - 8));

      // "收起" closes the panel and leaves the replay armed.
      await tester.tap(find.byKey(const Key('replayPanelCollapse')));
      await tester.pump();
      expect(panel, findsNothing);
      expect(settings.pendingReplay, isNotNull);

      // Esc closes it too.
      await tester.tap(capsule);
      await tester.pump();
      await tester.pump();
      expect(panel, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(panel, findsNothing);

      // Tapping outside closes it as well. The tap lands on the inert brand
      // mark, away from any text field that consumes outside taps itself.
      await tester.tap(capsule);
      await tester.pump();
      await tester.pump();
      expect(panel, findsOneWidget);
      await tester.tap(find.byKey(const Key('appBrandMark')));
      await tester.pump();
      expect(panel, findsNothing);

      expect(tester.takeException(), isNull);
    });

    testWidgets('cancelling an armed replay offers an undo ($language)', (
      tester,
    ) async {
      final settings = await _pumpMainPage(
        tester,
        const Size(1024, 700),
        locale: replayCase.locale,
      );
      settings.armReplay(_armedReplay());
      await tester.pump();

      final capsule = find.byKey(const Key('replayStatusCapsule'));
      final panel = find.byKey(const Key('replayDetailPanel'));
      final cancel = find.byKey(const Key('replayPanelCancel'));

      await tester.tap(capsule);
      await tester.pump();
      await tester.pump();
      expect(panel, findsOneWidget);

      // The cancel path is a labelled 48dp button, not an icon-only ✕.
      expect(tester.getSize(cancel).height, 48);
      expect(
        find.descendant(of: panel, matching: find.text(replayCase.cancel)),
        findsOneWidget,
      );

      await tester.tap(cancel);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(settings.pendingReplay, isNull);
      expect(panel, findsNothing);
      expect(capsule, findsNothing);
      expect(find.text(replayCase.startReplay), findsNothing);

      // The toast can undo the cancellation.
      expect(find.text(replayCase.undo), findsOneWidget);
      await tester.tap(find.text(replayCase.undo));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(settings.pendingReplay, isNotNull);
      expect(capsule, findsOneWidget);

      // Let the toast close so no timer stays pending.
      await tester.pump(const Duration(seconds: 6));
      expect(tester.takeException(), isNull);
    });

    testWidgets('large text keeps the replay popover inside 1024x700 '
        '($language)', (tester) async {
      final settings = await _pumpMainPage(
        tester,
        const Size(1024, 700),
        locale: replayCase.locale,
        textScale: 1.5,
      );
      settings.armReplay(_armedReplay());
      await tester.pump();
      expect(tester.takeException(), isNull);

      final capsule = find.byKey(const Key('replayStatusCapsule'));
      final panel = find.byKey(const Key('replayDetailPanel'));
      await tester.tap(capsule);
      await tester.pump();
      await tester.pump();

      expect(panel, findsOneWidget);
      final panelRect = tester.getRect(panel);
      final capsuleRect = tester.getRect(capsule);
      expect(panelRect.width, 320);
      expect(panelRect.width, lessThanOrEqualTo(340));
      expect(panelRect.height, lessThanOrEqualTo(440));
      expect(panelRect.height, lessThanOrEqualTo(700 * 0.8));
      expect(panelRect.right, closeTo(capsuleRect.right, 1));
      expect(panelRect.left, greaterThanOrEqualTo(8));
      expect(panelRect.right, lessThanOrEqualTo(1024 - 8));
      expect(panelRect.top, greaterThanOrEqualTo(0));
      expect(panelRect.bottom, lessThanOrEqualTo(700 - 8));

      // The footer stays pinned while the enlarged details scroll.
      expect(find.byKey(const Key('replayPanelCancel')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('replayPanelCancel'))).height,
        48,
      );
      _expectNoClippedText(tester, panel);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the armed card needs no scrolling at 1024x700 ($language)', (
      tester,
    ) async {
      final settings = await _pumpMainPage(
        tester,
        const Size(1024, 700),
        locale: replayCase.locale,
      );
      settings.armReplay(_armedReplay());
      await tester.pump();

      final card = _sessionCard();
      final cardRect = tester.getRect(card);
      final position = _sessionBodyScroll(tester);

      // The whole body is laid out: nothing is left hidden above the footer.
      expect(position.maxScrollExtent, 0);
      expect(position.pixels, 0);

      // The main button and its status note sit in the footer and are in full
      // view inside the card.
      final button = find.descendant(
        of: card,
        matching: find.byType(FilledButton),
      );
      expect(button, findsOneWidget);
      expect(
        find.descendant(
          of: button,
          matching: find.text(replayCase.startReplay),
        ),
        findsOneWidget,
      );
      final buttonRect = tester.getRect(button);
      expect(buttonRect.top, greaterThanOrEqualTo(cardRect.top));
      expect(buttonRect.bottom, lessThanOrEqualTo(cardRect.bottom));

      final note = find.descendant(
        of: card,
        matching: find.text(replayCase.idleNote),
      );
      expect(note, findsOneWidget);
      final noteRect = tester.getRect(note);
      expect(noteRect.top, greaterThan(buttonRect.bottom));
      expect(noteRect.bottom, lessThanOrEqualTo(cardRect.bottom - 8));
      _expectNoClippedText(tester, button);
      _expectNoClippedText(tester, note);

      expect(tester.takeException(), isNull);
    });

    testWidgets('the timer row fits the card at 1024 ($language)', (
      tester,
    ) async {
      final settings = await _pumpMainPage(
        tester,
        const Size(1024, 700),
        locale: replayCase.locale,
      );
      settings.armReplay(_armedReplay());
      await tester.pump();

      final card = _sessionCard();
      final cardRect = tester.getRect(card);
      expect(cardRect.width, greaterThanOrEqualTo(362));

      for (final key in const [
        Key('timerElapsedLabel'),
        Key('timerRemainingLabel'),
      ]) {
        final label = find.byKey(key);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: label, matching: find.byType(RichText)),
        );
        // No ellipsis: the fixed side column must give the label its full
        // width, with at least 12dp of slack for a longer time value. The
        // paragraph shrink-wraps, so compare its intrinsic width with the
        // width the column offers it.
        expect(paragraph.didExceedMaxLines, isFalse);
        expect(
          paragraph.constraints.maxWidth -
              paragraph.getMaxIntrinsicWidth(double.infinity),
          greaterThanOrEqualTo(12),
        );
        // The label never touches the card's edge: the 20dp padding remains.
        expect(
          cardRect.right - tester.getRect(label).right,
          greaterThanOrEqualTo(8),
        );
      }

      _expectNoClippedText(tester, card);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the replay capsule hover stays inside the 26dp pill', (
    tester,
  ) async {
    final settings = await _pumpMainPage(tester, const Size(1024, 700));
    settings.armReplay(_armedReplay());
    await tester.pump();

    final capsule = find.byKey(const Key('replayStatusCapsule'));
    final pill = find.byKey(const Key('replayStatusCapsulePill'));
    final capsuleRect = tester.getRect(capsule);
    final pillRect = tester.getRect(pill);

    // The 48dp hit band wraps a 26dp visual pill of the same width.
    expect(capsuleRect.height, 48);
    expect(pillRect.height, 26);
    expect(pillRect.width, capsuleRect.width);

    final pillBox = tester.widget<Container>(pill);
    final baseDecoration = pillBox.decoration! as BoxDecoration;
    final baseColor = baseDecoration.color;
    expect(baseDecoration.borderRadius, BorderRadius.circular(8));

    // The InkWell is only the hit target: none of its own ink surfaces may
    // paint over the 48dp band.
    final inkWell = tester.widget<InkWell>(capsule);
    expect(inkWell.hoverColor, Colors.transparent);
    expect(inkWell.highlightColor, Colors.transparent);
    expect(inkWell.splashColor, Colors.transparent);
    expect(inkWell.focusColor, Colors.transparent);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump();

    // Hover tint lands on the pill only and does not grow it.
    await mouse.moveTo(tester.getCenter(pill));
    await tester.pump();
    final hoverDecoration =
        tester.widget<Container>(pill).decoration! as BoxDecoration;
    expect(hoverDecoration.color, isNot(baseColor));
    expect(hoverDecoration.borderRadius, BorderRadius.circular(8));
    expect(tester.getSize(pill).height, 26);

    // Leaving the pill restores its fill.
    await mouse.moveTo(const Offset(120, 500));
    await tester.pump();
    expect(
      (tester.widget<Container>(pill).decoration! as BoxDecoration).color,
      baseColor,
    );

    // Pressing uses the same pill rect with a stronger tint.
    await mouse.moveTo(tester.getCenter(pill));
    await mouse.down(tester.getCenter(pill));
    await tester.pump();
    final pressedColor =
        (tester.widget<Container>(pill).decoration! as BoxDecoration).color;
    expect(pressedColor, isNot(baseColor));
    expect(pressedColor, isNot(hoverDecoration.color));
    expect(tester.getSize(pill).height, 26);
    await mouse.up();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('replayDetailPanel')), findsOneWidget);

    // The focus ring is drawn on the pill, and still appears after Esc.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    final focusedDecoration =
        tester.widget<Container>(pill).decoration! as BoxDecoration;
    expect(focusedDecoration.border!.top.color, AppTheme.lightScheme.primary);
    expect(tester.getSize(pill).height, 26);

    // Any point inside the 48dp band, including 8dp above the pill, still
    // opens the panel.
    await tester.tapAt(Offset(pillRect.center.dx, pillRect.top - 8));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('replayDetailPanel')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the old 650 frame still scrolls the armed session card', (
    tester,
  ) async {
    // The minimum is a content-area size now. The old 650 window frame leaves
    // about 622 logical pixels of content under the macOS title bar, below the
    // 1108x772 baseline, so the armed card does not fit: the body keeps a
    // hidden remainder.
    for (final locale in const [Locale('zh'), Locale('en'), Locale('ja')]) {
      final settings = await _pumpMainPage(
        tester,
        const Size(1024, 622),
        locale: locale,
      );
      settings.armReplay(_armedReplay());
      await tester.pump();

      expect(
        _sessionBodyScroll(tester).maxScrollExtent,
        greaterThan(0),
        reason: '${locale.languageCode} used to scroll at the old minimum',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('the log column keeps its labels at the 1024 minimum', (
    tester,
  ) async {
    for (final locale in const [Locale('en'), Locale('zh'), Locale('ja')]) {
      await _pumpMainPage(tester, const Size(1024, 700), locale: locale);

      // The narrowed log column still leaves the console its full width.
      expect(tester.getRect(find.byType(QsoConsole)).width, 606);
      _expectNoClippedText(tester, find.byType(QsoLogPanel));
      _expectNoClippedText(tester, find.byType(QsoConsole));

      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('pauses a running session on hide only when platform pauses', (
    tester,
  ) async {
    addTearDown(PlatformCapabilities.resetForTesting);
    final reasons = <String>[];
    await _pumpMainPage(
      tester,
      const Size(1280, 720),
      contestManagerBuilder: (dataManager) => _SpyContestManager(
        contestDataManager: dataManager,
        onPause: reasons.add,
      ),
    );

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(reasons, isEmpty);

    PlatformCapabilities.debugIsWebOverride = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(reasons, <String>['hidden']);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'an active challenge keeps its context and live target at 1024x700',
    (tester) async {
      late _ChallengeStateContestManager manager;
      final settings = await _pumpMainPage(
        tester,
        const Size(1024, 700),
        contestManagerBuilder: (dataManager) =>
            manager = _ChallengeStateContestManager(
              contestDataManager: dataManager,
              run: _activeChallengeRun(),
            ),
      );
      addTearDown(manager.dispose);

      settings
        ..contestId = 'CQ-WW-SSB'
        ..contestModeId = TrainingMode.run.id
        ..difficulty = TrainingDifficulty.beginner
        ..incomingAccent = IncomingAccent.auto
        ..contestDuration = 10
        ..armChallenge(_armedChallenge());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('challengeStatusCapsule')), findsOneWidget);

      manager.start();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const Key('challengeStatusCapsule')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('sessionHeaderMetadata')),
          matching: find.text('CQ WPX'),
        ),
        findsOneWidget,
      );
      expect(find.text('CQ WPX'), findsWidgets);
      expect(find.byKey(const Key('challengeLiveTargetRow')), findsOneWidget);
      expect(find.textContaining('vs BA4YYY · 9870 pts'), findsOneWidget);
      expect(find.text('Behind by 9870 pts'), findsOneWidget);
      expect(_sessionBodyScroll(tester).maxScrollExtent, lessThanOrEqualTo(1));
      expect(tester.takeException(), isNull);

      // Pause keeps all the same frozen context.
      manager.pause();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('challengeStatusCapsule')), findsOneWidget);
      expect(find.byKey(const Key('challengeLiveTargetRow')), findsOneWidget);

      await tester.tap(find.byKey(const Key('challengeStatusCapsule')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Challenge active'), findsOneWidget);
      expect(find.byKey(const Key('challengePanelCancel')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      manager.stop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('challengeStatusCapsule')), findsNothing);
      expect(find.byKey(const Key('challengeLiveTargetRow')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('sessionHeaderMetadata')),
          matching: find.text('CQ WW'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final locale in const [Locale('en'), Locale('zh'), Locale('ja')]) {
    testWidgets(
      'active challenge body never scrolls at 1024x700 (${locale.languageCode})',
      (tester) async {
        late _ChallengeStateContestManager manager;
        await _pumpMainPage(
          tester,
          const Size(1024, 700),
          locale: locale,
          contestManagerBuilder: (dataManager) =>
              manager = _ChallengeStateContestManager(
                contestDataManager: dataManager,
                run: _activeChallengeRun(),
              ),
        );
        addTearDown(manager.dispose);
        manager.start();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(
          _sessionBodyScroll(tester).maxScrollExtent,
          lessThanOrEqualTo(1),
          reason: '${locale.languageCode} active challenge body scrolled',
        );
        _expectNoClippedText(tester, _sessionCard());
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _ReplayHeaderCase {
  const new({
    required this.locale,
    required this.mode,
    required this.difficulty,
    required this.startReplay,
    required this.panelTitle,
    required this.cancel,
    required this.collapse,
    required this.undo,
    required this.armedAt,
    required this.idleNote,
  });

  final Locale locale;
  final String mode;
  final String difficulty;
  final String startReplay;
  final String panelTitle;
  final String cancel;
  final String collapse;
  final String undo;
  final String armedAt;
  final String idleNote;
}

const _replayHeaderCases = [
  _ReplayHeaderCase(
    locale: Locale('en'),
    mode: 'S&P',
    difficulty: 'Standard',
    startReplay: 'Start replay',
    panelTitle: 'Replay details',
    cancel: 'Cancel replay',
    collapse: 'Hide',
    undo: 'Undo',
    armedAt: 'Armed at',
    idleNote: 'Stopped · data is kept',
  ),
  _ReplayHeaderCase(
    locale: Locale('zh'),
    mode: '搜索应答',
    difficulty: '标准',
    startReplay: '开始重放',
    panelTitle: '重放详情',
    cancel: '取消重放',
    collapse: '收起',
    undo: '撤销',
    armedAt: '安排于',
    idleNote: '已停止 · 数据会保留',
  ),
  _ReplayHeaderCase(
    locale: Locale('ja'),
    mode: 'S&P',
    difficulty: '標準',
    startReplay: 'リプレイを開始',
    panelTitle: 'リプレイの詳細',
    cancel: 'リプレイをキャンセル',
    collapse: '閉じる',
    undo: '元に戻す',
    armedAt: '予約日時',
    idleNote: '停止中 · データは保持されます',
  ),
];

PendingReplay _armedReplay() => PendingReplay(
  runId: 'wpx-run',
  session: const TrainingSession(
    contestId: 'CQ-WPX',
    contestName: 'CQ WPX',
    modeId: 'search-and-pounce',
    difficultyId: 'standard',
  ),
  seeds: const TrainingSeeds(questionSeed: 42, audioSeed: 43),
  armedAtUtc: DateTime.utc(2026, 1, 1, 10, 30),
);

PendingChallenge _armedChallenge() => PendingChallenge(
  session: TrainingSession(
    contestId: 'CQ-WPX',
    contestName: 'CQ WPX',
    modeId: TrainingMode.pileup.id,
    difficultyId: TrainingDifficulty.advanced.id,
  ),
  setup: TrainingSetup(
    seeds: const TrainingSeeds(questionSeed: 778899, audioSeed: 112233),
    durationMinutes: 15,
    accentId: IncomingAccent.japan.id,
  ),
  target: const ChallengeTarget(
    result: TrainingRunScore(score: 9870, qsoCount: 33, correctCount: 32),
    effectiveDurationSeconds: 900,
    challengerCallsign: 'BA4YYY',
  ),
  armedAtUtc: DateTime.utc(2026, 12, 13),
);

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
    runId: 'challenge-layout-run',
    startedAt: DateTime.utc(2026, 12, 13),
  ),
  challengeTarget: const ChallengeTarget(
    result: TrainingRunScore(score: 9870, qsoCount: 33, correctCount: 32),
    effectiveDurationSeconds: 900,
    challengerCallsign: 'BA4YYY',
  ),
);

/// Every text inside [scope] must fit on its line: no `…`, no silent clip.
void _expectNoClippedText(WidgetTester tester, Finder scope) {
  final paragraphs = tester.renderObjectList<RenderParagraph>(
    find.descendant(of: scope, matching: find.byType(RichText)),
  );
  final clipped = paragraphs.where((paragraph) => paragraph.didExceedMaxLines);
  expect(clipped, isEmpty);
}

/// The session card itself (the clipped container around the header).
Finder _sessionCard() => find
    .ancestor(
      of: find.byKey(const Key('sessionHeader')),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container && widget.clipBehavior == Clip.antiAlias,
      ),
    )
    .first;

/// The scrollable "本次练习" body between the header and the run footer.
ScrollPosition _sessionBodyScroll(WidgetTester tester) {
  final scroller = find.descendant(
    of: find.byType(SessionPanel),
    matching: find.byType(SingleChildScrollView),
  );
  final scrollable = find.descendant(
    of: scroller,
    matching: find.byType(Scrollable),
  );
  return tester.state<ScrollableState>(scrollable).position;
}

Future<AppSettings> _pumpMainPage(
  WidgetTester tester,
  Size size, {
  Locale locale = const Locale('en'),
  double textScale = 1,
  AudioOutputMonitor? audioMonitor,
  ContestManager Function(ContestDataManager dataManager)?
  contestManagerBuilder,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  // Measure with the real faces: the header hides whole items based on these
  // advances, and the Ahem test font would misreport every width.
  await _ensureAppFonts(tester);

  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  final settings = AppSettings(prefs: prefs);
  final database = _createNeverOpenedDatabase();
  final dxccManager = DxccManager(database: database);
  final inputHandler = ContestInputHandler();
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
    inputHandler: inputHandler,
  );
  final contestManager =
      contestManagerBuilder?.call(dataManager) ??
      ContestManager(contestDataManager: dataManager);

  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        appSettingsProvider.overrideWithValue(settings),
        appDatabaseProvider.overrideWithValue(database),
        dxccManagerProvider.overrideWithValue(dxccManager),
        audioLoaderProvider.overrideWithValue(dataManager.audioLoader),
        audioPlayerProvider.overrideWithValue(dataManager.audioPlayer),
        audioOutputMonitorProvider.overrideWithValue(audioMonitor),
        contestInputHandlerProvider.overrideWithValue(inputHandler),
        contestManagerProvider.overrideWithValue(contestManager),
        contestTimerProvider.overrideWithValue(contestManager.contestTimer),
      ],
      child: ToastificationWrapper(
        child: MaterialApp(
          theme: AppTheme.light,
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const Scaffold(body: MainPage()),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return settings;
}

bool _appFontsLoaded = false;

Future<void> _ensureAppFonts(WidgetTester tester) async {
  if (_appFontsLoaded) return;
  _appFontsLoaded = true;
  // The Flutter 3.50 engine sends a `fontsChange` system message after a font
  // loads. Loading inside runAsync lets that real async message arrive while
  // the test still owns the tree, and pumping flushes its transient frame
  // callback so it never lands after disposal or starves Priority.idle tasks.
  await tester.runAsync(() async {
    await loadBundledTestFonts();
  });
  await tester.pump();
}

AppDatabase? _neverOpenedDatabase;

AppDatabase _createNeverOpenedDatabase() =>
    _neverOpenedDatabase ??= AppDatabase(
      LazyDatabase(
        () async =>
            throw StateError('The layout widgets must not touch the database.'),
      ),
    );

/// Minimal phase/snapshot driver: the layout test exercises what the UI does
/// with a live challenge, not audio capture or database persistence.
class _ChallengeStateContestManager extends ContestManager {
  new({required super.contestDataManager, required this.run});

  final TrainingRunMetadata run;
  final _running = StreamController<bool>.broadcast();
  final _phases = StreamController<ContestSessionPhase>.broadcast();
  ContestSessionPhase _phase = ContestSessionPhase.idle;
  TrainingRunMetadata? _active;

  @override
  Stream<bool> get isContestRunningStream => _running.stream;

  @override
  bool get isContestRunning => _active != null;

  @override
  Stream<ContestSessionPhase> get sessionPhaseStream => _phases.stream;

  @override
  ContestSessionPhase get sessionPhase => _phase;

  @override
  TrainingRunMetadata? get activeRun => _active;

  void start() {
    // Mirror the real startContest order: freeze the run, then consume the
    // armed snapshot so a refresh cannot re-arm it.
    _active = run;
    appSettings.clearPendingChallenge();
    _running.add(true);
    _setPhase(ContestSessionPhase.running);
  }

  void pause() => _setPhase(ContestSessionPhase.paused);

  void stop() {
    _active = null;
    _running.add(false);
    _setPhase(ContestSessionPhase.idle);
  }

  void _setPhase(ContestSessionPhase phase) {
    if (_phase == phase) return;
    _phase = phase;
    _phases.add(phase);
  }

  @override
  void dispose() {
    unawaited(_running.close());
    unawaited(_phases.close());
    super.dispose();
  }
}

class _SpyContestManager extends ContestManager {
  new({required super.contestDataManager, required this.onPause});

  final void Function(String reason) onPause;

  @override
  void pauseContest({String reason = 'user'}) {
    onPause(reason);
  }
}
