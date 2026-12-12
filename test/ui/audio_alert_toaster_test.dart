import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_alert_state.dart';
import 'package:ssb_runner/audio/audio_output_monitor.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/main_page/audio_alert_toaster.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';
import 'package:toastification/toastification.dart';

import 'qso_voice_replay_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('a mute during a run is repeated as one non-modal toast', (
    tester,
  ) async {
    final harness = await _Harness.create(phase: ContestSessionPhase.running);

    await harness.pump(tester);
    harness.monitor.snapshot.value = const AudioMonitorSnapshot(
      reason: AudioAlertReason.muted,
      muted: true,
      volume: 0.8,
    );
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(
      find.text('System output is muted; call audio will not be heard'),
      findsOneWidget,
    );

    // The same fault repeated must not stack a second toast.
    harness.monitor.snapshot.value = const AudioMonitorSnapshot(
      reason: AudioAlertReason.muted,
      muted: true,
    );
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(
      find.text('System output is muted; call audio will not be heard'),
      findsOneWidget,
    );

    // Leaving the run gives the next session a fresh allowance.
    harness.manager.endRun();
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a low volume fault names the measured percentage', (
    tester,
  ) async {
    final harness = await _Harness.create(phase: ContestSessionPhase.running);

    await harness.pump(tester);
    harness.monitor.snapshot.value = const AudioMonitorSnapshot(
      reason: AudioAlertReason.low,
      volume: 0.04,
    );
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(
      find.text('System volume is only 4%; call audio may be hard to hear'),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a fault on standby stays in the badge', (tester) async {
    final harness = await _Harness.create(phase: ContestSessionPhase.idle);

    await harness.pump(tester);
    harness.monitor.snapshot.value = const AudioMonitorSnapshot(
      reason: AudioAlertReason.noDevice,
    );
    await tester.pump();
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    expect(find.byType(SnackBar), findsNothing);
    expect(
      find.text('No audio output device was found'),
      findsNothing,
      reason: 'a session that is not running must not be interrupted',
    );
    expect(
      harness.monitor.snapshot.value.reason,
      AudioAlertReason.noDevice,
      reason: 'the monitor still owns the state for the badge',
    );
    expect(tester.takeException(), isNull);
  });

  test('recovering clears the allowance for a later relapse', () {
    final announcer = AudioAlertAnnouncer();

    expect(
      announcer.shouldAnnounce(
        previous: AudioAlertReason.none,
        current: AudioAlertReason.engineDown,
        running: true,
      ),
      isTrue,
    );
    expect(
      announcer.shouldAnnounce(
        previous: AudioAlertReason.engineDown,
        current: AudioAlertReason.engineDown,
        running: true,
      ),
      isFalse,
    );
    // Recovering clears the memory, so the next engine drop is announced.
    expect(
      announcer.shouldAnnounce(
        previous: AudioAlertReason.engineDown,
        current: AudioAlertReason.none,
        running: true,
      ),
      isFalse,
    );
    expect(
      announcer.shouldAnnounce(
        previous: AudioAlertReason.none,
        current: AudioAlertReason.engineDown,
        running: true,
      ),
      isTrue,
    );
  });
}

class _FakeMonitor extends AudioOutputMonitor {
  new() : super(disabled: true);

  final _snapshot = ValueNotifier<AudioMonitorSnapshot>(
    AudioMonitorSnapshot.initial,
  );

  @override
  ValueNotifier<AudioMonitorSnapshot> get snapshot => _snapshot;
}

class _PhaseManager extends ContestManager {
  new({required super.contestDataManager, required this.phase});

  final ContestSessionPhase phase;
  final _phases = StreamController<ContestSessionPhase>.broadcast();

  @override
  ContestSessionPhase get sessionPhase => phase;

  @override
  Stream<ContestSessionPhase> get sessionPhaseStream => _phases.stream;

  /// Ends the run without changing the phase the widget reads synchronously.
  void endRun() => _phases.add(ContestSessionPhase.paused);
}

class _Harness {
  new({required this.monitor, required this.manager});

  static Future<_Harness> create({required ContestSessionPhase phase}) async {
    final settings = await createTestSettings();
    return _Harness(
      monitor: _FakeMonitor(),
      manager: _PhaseManager(
        contestDataManager: buildTestDataManager(settings),
        phase: phase,
      ),
    );
  }

  final _FakeMonitor monitor;
  final _PhaseManager manager;

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      ToastificationWrapper(
        child: MaterialApp(
          theme: AppTheme.light,
          locale: const Locale('en'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MultiRepositoryProvider(
            providers: [
              RepositoryProvider<AudioOutputMonitor>.value(value: monitor),
              RepositoryProvider<ContestManager>.value(value: manager),
            ],
            child: const Scaffold(body: AudioAlertToaster()),
          ),
        ),
      ),
    );
    await tester.pump();
  }
}
