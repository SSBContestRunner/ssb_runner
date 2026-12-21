import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/ui/listening_review/replay_player_bar.dart';

import '../../helpers/riverpod_test_harness.dart';
import 'listening_review_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  test('playback time pads the seconds', () {
    expect(formatPlaybackTime(Duration.zero), '0:00');
    expect(formatPlaybackTime(const Duration(seconds: 5)), '0:05');
    expect(formatPlaybackTime(const Duration(seconds: 65)), '1:05');
    expect(formatPlaybackTime(const Duration(seconds: 600)), '10:00');
  });

  testWidgets('an idle replay renders nothing', (tester) async {
    final harness = await ReviewHarness.create();
    addTearDown(harness.dispose);

    await pumpScopedApp(
      tester,
      const Scaffold(body: ReplayPlayerBar()),
      overrides: harness.overrides,
    );
    await tester.pump();

    expect(find.byKey(const Key('replayPlayerBar')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty waveform paints nothing', (tester) async {
    await pumpScopedApp(
      tester,
      const Scaffold(
        body: WaveformBars(
          peaks: <double>[],
          progress: 0,
          colors: (unplayed: Color(0xFF000000), played: Color(0xFFFFFFFF)),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(WaveformBars), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the waveform repaints when only its colours change', (
    tester,
  ) async {
    final peaks = <double>[0.4, 0.8, 0.2];

    await pumpScopedApp(
      tester,
      Scaffold(
        body: WaveformBars(
          peaks: peaks,
          progress: 0.5,
          colors: (
            unplayed: const Color(0xFF000000),
            played: const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );
    await tester.pump();

    await pumpScopedApp(
      tester,
      Scaffold(
        body: WaveformBars(
          peaks: peaks,
          progress: 0.5,
          colors: (
            unplayed: const Color(0xFF00FF00),
            played: const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );
    await tester.pump();

    await pumpScopedApp(
      tester,
      Scaffold(
        body: WaveformBars(
          peaks: peaks,
          progress: 0.5,
          colors: (
            unplayed: const Color(0xFF00FF00),
            played: const Color(0xFF0000FF),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(WaveformBars), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a playing clip shows the call, progress and controls', (
    tester,
  ) async {
    final harness = await ReviewHarness.create();
    addTearDown(harness.dispose);
    harness.replay.pcm = List<int>.generate(4000, (index) => index % 256);

    await pumpScopedApp(
      tester,
      const Scaffold(body: ReplayPlayerBar()),
      overrides: harness.overrides,
    );
    await tester.pump();
    _play(tester);
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump();
    }

    expect(find.byKey(const Key('replayPlayerBar')), findsOneWidget);
    expect(find.text('K1ABC'), findsOneWidget);
    expect(find.text(l10n.playerReplaying), findsOneWidget);
    expect(find.text(l10n.playerProgress('0:00', '0:00')), findsOneWidget);
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);

    // The ticker repaints the waveform with a new progress value.
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(WaveformBars), findsOneWidget);

    await tester.tap(find.byIcon(Icons.stop_rounded));
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('replayPlayerBar')), findsNothing);
    expect(harness.replay.finishCalls, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the replay button restarts the clip', (tester) async {
    final harness = await ReviewHarness.create();
    addTearDown(harness.dispose);
    harness.replay.pcm = List<int>.generate(4000, (index) => index % 256);

    await pumpScopedApp(
      tester,
      const Scaffold(body: ReplayPlayerBar()),
      overrides: harness.overrides,
    );
    await tester.pump();
    _play(tester);
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump();
    }

    expect(harness.replay.requests, hasLength(1));

    await tester.tap(find.byKey(const Key('replayAgainButton')));
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump();
    }

    expect(harness.replay.requests, hasLength(2));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
      listen: false,
    );
    container.read(qsoVoiceReplayProvider.notifier).stop();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}

void _play(WidgetTester tester) {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(ReplayPlayerBar)),
    listen: false,
  );
  container
      .read(qsoVoiceReplayProvider.notifier)
      .playReview(
        QsoVoiceReplayTarget(
          key: const QsoVoiceReplayKey(
            runId: 'run-1',
            qsoId: 1,
            content: ReplayContent.both,
            call: 'K1ABC',
          ),
          row: reviewRow(),
        ),
      );
}
