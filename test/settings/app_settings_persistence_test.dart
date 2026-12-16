import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferencesWithCache prefs;
  late AppSettings settings;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    settings = AppSettings(prefs: prefs);
  });

  test(
    'the language choice is mirrored to the notifier and to storage',
    () async {
      expect(settings.language, AppLanguage.auto);

      settings.language = AppLanguage.japanese;

      expect(settings.languageNotifier.value, AppLanguage.japanese);
      await pumpEventQueue();
      expect(prefs.getString('setting_language'), AppLanguage.japanese.id);
    },
  );

  test('the theme mode is mirrored to the notifier and to storage', () async {
    settings.themeMode = ThemeMode.dark;

    expect(settings.themeMode, ThemeMode.dark);
    await pumpEventQueue();
    expect(prefs.getString('setting_theme_mode'), ThemeMode.dark.name);
  });

  test('restoring a session list replaces it instead of appending', () async {
    await settings.saveSessionReview(_review('run-1'));
    await pumpEventQueue();
    expect(settings.sessionHistory, hasLength(1));

    await settings.replaceSessionHistory([_review('run-2'), _review('run-3')]);

    expect(settings.sessionHistory.map((review) => review.metadata.runId), [
      'run-2',
      'run-3',
    ]);
  });

  test('the seed summary names both seeds only when they differ', () {
    expect(settings.practiceSeedSummary, isEmpty);

    settings
      ..questionSeed = 12
      ..audioSeed = null;
    expect(settings.practiceSeedSummary, '12');

    settings.audioSeed = 12;
    expect(settings.practiceSeedSummary, '12');

    settings.audioSeed = 34;
    expect(settings.practiceSeedSummary, 'q12 / a34');
  });

  test(
    'an unreadable replay snapshot is ignored instead of crashing the UI',
    () async {
      await prefs.setString('setting_pending_replay_v2', 'not json');

      expect(settings.pendingReplay, isNull);
    },
  );

  test(
    'the seed locks and verbose logging round-trip through storage',
    () async {
      expect(settings.lockQuestionSeed, isFalse);
      expect(settings.lockAudioSeed, isFalse);
      expect(settings.verboseLogging, isFalse);

      settings
        ..lockQuestionSeed = true
        ..lockAudioSeed = true
        ..verboseLogging = true;
      await pumpEventQueue();

      expect(settings.lockQuestionSeed, isTrue);
      expect(settings.lockAudioSeed, isTrue);
      expect(settings.verboseLogging, isTrue);
      expect(prefs.getBool('setting_lock_question_seed'), isTrue);
      expect(prefs.getBool('setting_lock_audio_seed'), isTrue);
      expect(prefs.getBool('setting_verbose_logging'), isTrue);
    },
  );
}

TrainingRunReview _review(String runId) => TrainingRunReview(
  metadata: TrainingRunMetadata(
    session: const TrainingSession(
      contestId: 'CQ-WPX',
      contestName: 'CQ WPX',
      modeId: 'run',
      difficultyId: 'standard',
    ),
    environment: const TrainingRunEnvironment(
      seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
    ),
    start: TrainingRunStart(runId: runId, startedAt: DateTime.utc(2026)),
  ),
  tally: const TrainingRunTally(
    score: TrainingRunScore(score: 0, qsoCount: 0, correctCount: 0),
    errors: TrainingRunErrors(callsignErrors: 0, exchangeErrors: 0),
  ),
  timing: TrainingRunTiming(endedAt: DateTime.utc(2026, 1, 1, 1)),
);
