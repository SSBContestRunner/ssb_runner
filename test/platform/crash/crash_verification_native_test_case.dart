import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/crash/crash_verification_native.dart';

void main() {
  test('desktop transport requires no browser verification', () {
    expect(crashVerificationRequired, isFalse);
  });

  testWidgets('renders an empty placeholder and never asks for a token', (
    tester,
  ) async {
    final tokens = <String?>[];

    await tester.pumpWidget(
      CrashVerificationWidget(onTokenChanged: tokens.add),
    );

    final placeholder = tester.widget<SizedBox>(find.byType(SizedBox));
    expect(placeholder.width, 0);
    expect(placeholder.height, 0);
    expect(placeholder.child, isNull);
    expect(tokens, isEmpty);
  });
}
