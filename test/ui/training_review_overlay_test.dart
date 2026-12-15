import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';
import 'package:ssb_runner/ui/main_page/training_review_overlay.dart';

import '../helpers/riverpod_test_harness.dart';
import 'test_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const cases = [
    (locale: Locale('en'), label: '2 pauses'),
    (locale: Locale('zh'), label: '2 次'),
    (
      locale: Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
      label: '2 次',
    ),
    (
      locale: Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      label: '2 次',
    ),
    (locale: Locale('ja'), label: '2 回'),
  ];

  for (final item in cases) {
    final language = item.locale.toString();
    testWidgets('暂停格在一行内显示时长与次数 ($language)', (tester) async {
      await _ensureAppFonts(tester);
      await _pumpOverlay(
        tester,
        item.locale,
        _review(paused: const Duration(minutes: 2, seconds: 14), count: 2),
      );

      // Wall clock 5:00 minus 2:14 paused -> the effective duration is 2:46,
      // so the paused value is unique on screen.
      final pausedValue = find.text('00:02:14');
      expect(pausedValue, findsOneWidget);
      final valueParagraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: pausedValue, matching: find.byType(RichText)),
      );
      expect(
        _lineCount(valueParagraph, '00:02:14'),
        1,
        reason: 'the paused duration must stay on one line ($language)',
      );

      final count = find.text(item.label);
      expect(count, findsOneWidget);
      final countParagraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: count, matching: find.byType(RichText)),
      );
      expect(
        _lineCount(countParagraph, item.label),
        1,
        reason: 'the pause count must stay on one line ($language)',
      );

      final cell = find.ancestor(
        of: pausedValue,
        matching: find.byType(SizedBox),
      );
      expect(tester.getSize(cell.first).width, 125);

      expect(tester.takeException(), isNull);
      await _tearDown(tester);
    });
  }

  testWidgets('暂停次数为零时不显示暂停格 (en)', (tester) async {
    await _ensureAppFonts(tester);
    await _pumpOverlay(
      tester,
      const Locale('en'),
      _review(paused: Duration.zero, count: 0),
    );

    final l10n = AppLocalizations.of(
      tester.element(find.byType(TrainingReviewOverlay)),
    );
    expect(find.text(l10n.statPaused), findsNothing);
    expect(find.text('00:05:00'), findsOneWidget);
    final value = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.text('00:05:00'),
        matching: find.byType(RichText),
      ),
    );
    expect(_lineCount(value, '00:05:00'), 1);

    expect(tester.takeException(), isNull);
    await _tearDown(tester);
  });

  testWidgets('单次暂停的英文标签使用单数 (en)', (tester) async {
    await _ensureAppFonts(tester);
    await _pumpOverlay(
      tester,
      const Locale('en'),
      _review(paused: const Duration(seconds: 30), count: 1),
    );

    expect(find.text('1 pause'), findsOneWidget);
    expect(find.text('00:00:30'), findsOneWidget);

    expect(tester.takeException(), isNull);
    await _tearDown(tester);
  });
}

/// Counts visual lines. CJK text packed with Latin runs yields one [TextBox]
/// per font run, so boxes are grouped by their vertical offset instead.
int _lineCount(RenderParagraph paragraph, String text) {
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: text.length),
  );
  final tops = <double>[];
  for (final box in boxes) {
    if (tops.every((top) => (top - box.top).abs() > 10)) tops.add(box.top);
  }
  return tops.length;
}

TrainingRunReview _review({required Duration paused, required int count}) =>
    TrainingRunReview(
      metadata: TrainingRunMetadata(
        session: const TrainingSession(
          contestId: 'CQ-WPX',
          contestName: 'CQ WPX',
          modeId: 'run',
          difficultyId: 'standard',
        ),
        environment: const TrainingRunEnvironment(
          seeds: TrainingSeeds(questionSeed: 7, audioSeed: 8),
        ),
        start: TrainingRunStart(
          runId: 'review-run',
          startedAt: DateTime.utc(2026, 1, 1, 10),
        ),
      ),
      tally: const TrainingRunTally(
        score: TrainingRunScore(score: 120, qsoCount: 12, correctCount: 10),
        errors: TrainingRunErrors(callsignErrors: 1, exchangeErrors: 1),
      ),
      timing: TrainingRunTiming(
        endedAt: DateTime.utc(2026, 1, 1, 10, 5),
        pauseCount: count,
        pausedDuration: paused,
      ),
    );

Future<void> _pumpOverlay(
  WidgetTester tester,
  Locale locale,
  TrainingRunReview review,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1024, 700);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);

  await pumpScopedApp(
    tester,
    const Scaffold(body: TrainingReviewOverlay()),
    locale: locale,
    overrides: [
      sessionReviewProvider.overrideWith(() => _StubReviewNotifier(review)),
    ],
  );
  await tester.pump();
}

Future<void> _tearDown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

bool _appFontsLoaded = false;

Future<void> _ensureAppFonts(WidgetTester tester) async {
  if (_appFontsLoaded) return;
  _appFontsLoaded = true;
  // The Flutter 3.50 engine sends a `fontsChange` system message after a font
  // loads. Loading inside runAsync lets that real async message arrive while
  // the test still owns the tree, and pumping flushes its transient frame
  // callback so it never lands after disposal or starves Priority.idle tasks.
  await tester.runAsync(loadBundledTestFonts);
  await tester.pump();
}

/// Feeds the overlay a fixed review without starting a real contest session.
class _StubReviewNotifier extends SessionReviewNotifier {
  new(this._review);

  final TrainingRunReview _review;

  @override
  TrainingRunReview? build() => _review;
}
