import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/listening_review/listening_review_restore.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';

import '../../helpers/riverpod_test_harness.dart';
import 'listening_review_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('restore refresh clears marks and marks migration complete', (
    tester,
  ) async {
    final harness = await ReviewHarness.create();
    late WidgetRef captured;
    await pumpScopedApp(
      tester,
      Consumer(
        builder: (context, ref, _) {
          captured = ref;
          return const SizedBox.shrink();
        },
      ),
      overrides: harness.overrides,
    );
    await tester.pump();

    refreshListeningReviewAfterRestore(captured, harness.settings);

    expect(harness.settings.listeningReviewMigrationCompleted, isTrue);
    expect(captured.read(qsoMarkOverlayProvider), isEmpty);
    await harness.dispose();
  });
}
