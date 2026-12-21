import 'package:catcher_2/model/platform_type.dart';
import 'package:catcher_2/model/report.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/crash/crash_report_mode.dart';

void main() {
  test('asks Catcher for a context and supports every platform', () {
    final mode = CrashReportMode(
      canSendReport: true,
      presenter: (_, _) async {},
    );

    expect(mode.isContextRequired(), isTrue);
    expect(mode.getSupportedPlatforms(), PlatformType.values);
  });

  testWidgets('an unmounted context releases the page latch', (tester) async {
    late BuildContext stale;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          stale = context;
          return const SizedBox();
        },
      ),
    );
    await tester.pumpWidget(const SizedBox());

    final presented = <CrashReportPageRequest>[];
    final reported = <Report>[];
    final mode = CrashReportMode(
      canSendReport: true,
      presenter: (_, request) async => presented.add(request),
      onReport: reported.add,
    )..requestAction(_report(), stale);

    await tester.pump(const Duration(milliseconds: 1));

    expect(presented, isEmpty);
    expect(reported, hasLength(1));

    late BuildContext mounted;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          mounted = context;
          return const SizedBox();
        },
      ),
    );
    mode.requestAction(_report('second'), mounted);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));

    expect(presented, hasLength(1));
    expect('${presented.single.report.displayError}', contains('second'));
  });
}

Report _report([String message = 'boom']) {
  return Report(
    StateError(message),
    StackTrace.current,
    DateTime.utc(2026, 12, 14),
    const <String, dynamic>{},
    const <String, dynamic>{},
    const <String, dynamic>{},
    null,
    PlatformType.macOS,
    null,
  );
}
