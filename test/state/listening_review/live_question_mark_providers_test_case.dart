import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/listening_review/live_question_mark_providers.dart';

import '../../helpers/riverpod_test_harness.dart';
import '../../ui/qso_voice_replay_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('the live star follows the manager and toggles through it', () async {
    final settings = await createTestSettings();
    final manager = ReplayTestManager(
      contestDataManager: buildTestDataManager(settings),
    );
    addTearDown(manager.dispose);
    final container = createTestContainer(
      overrides: [contestManagerProvider.overrideWithValue(manager)],
    );
    addTearDown(container.dispose);

    final notifier = container.read(currentQuestionMarkProvider.notifier);
    expect(container.read(currentQuestionMarkProvider), isFalse);

    manager.questionMarks.toggle();
    await pumpEventQueue();
    expect(container.read(currentQuestionMarkProvider), isTrue);

    // The notifier delegates to the manager; an idle manager refuses.
    notifier.toggle();
    expect(container.read(currentQuestionMarkProvider), isTrue);
  });
}
