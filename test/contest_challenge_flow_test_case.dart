import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late AppSettings settings;
  late ContestDataManager dataManager;
  late ContestManager manager;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    settings = AppSettings(prefs: prefs);
    database = AppDatabase(NativeDatabase.memory());
    final dxcc = DxccManager(database: database);
    await dxcc.loadDxcc();
    final callsigns = CallsignLoader()
      ..callSigns.addAll(['K1ABC', 'JA1XYZ', 'DL2NBU', 'G3PQA', 'W6ZZZ']);

    dataManager = ContestDataManager(
      audio: ContestAudioPorts(
        audioLoader: _NoopAudioLoader(),
        audioPlayer: AudioPlayer(),
        appSettings: settings,
      ),
      storage: ContestStoragePorts(
        appDatabase: database,
        callsignLoader: callsigns,
        dxccManager: dxcc,
      ),
      inputHandler: ContestInputHandler(),
    );
    manager = ContestManager(contestDataManager: dataManager);
  });

  tearDown(() async {
    if (manager.isContestRunning) {
      final done = manager.reviewStream.first;
      manager.stopContest();
      await done;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    manager.dispose();
    await database.close();
  });

  test(
    'missing station exchange blocks start without consuming pendingChallenge',
    () async {
      settings
        ..stationCallsign = 'K1ABC'
        ..contestId = 'CQ-WPX'
        ..contestModeId = TrainingMode.run.id
        ..difficulty = TrainingDifficulty.beginner
        ..incomingAccent = IncomingAccent.auto
        ..contestDuration = 10
        // ARRL-DX requires US/VE stations to configure their state/province exchange.
        ..armChallenge(_challenge(contestId: 'ARRL-DX'));

      final result = await manager.startContest();
      expect(result.started, isFalse);
      expect(result.notices, isNotEmpty);
      expect(manager.activeRun, isNull);
      expect(manager.isActiveChallenge, isFalse);
      expect(
        settings.pendingChallenge,
        isNotNull,
        reason: 'failed preflight must preserve pendingChallenge for retry',
      );
    },
  );

  test('valid challenge locks seeds/duration/accent without mutating ordinary settings and records VS metadata', () async {
    settings
      ..stationCallsign = 'BG1XXX'
      ..contestId = 'CQ-WW-SSB'
      ..contestModeId = TrainingMode.run.id
      ..difficulty = TrainingDifficulty.beginner
      ..incomingAccent = IncomingAccent.auto
      ..contestDuration = 10
      ..armChallenge(_challenge());

    final reviews = <TrainingRunReview>[];
    final sub = manager.reviewStream.listen(reviews.add);
    addTearDown(sub.cancel);

    final result = await manager.startContest();
    expect(result.started, isTrue);
    expect(result.source, RunPlanSource.challenge);

    // Consumed upon start, while ordinary settings remain untouched. The
    // frozen run snapshot takes over as the live display source.
    expect(settings.pendingChallenge, isNull);
    expect(manager.activeRun, isNotNull);
    expect(manager.isActiveChallenge, isTrue);
    expect(manager.activeRun!.contestId, 'CQ-WPX');
    expect(manager.activeRun!.modeId, TrainingMode.pileup.id);
    expect(manager.activeRun!.difficultyId, TrainingDifficulty.advanced.id);
    expect(manager.activeRun!.accentId, IncomingAccent.japan.id);
    expect(manager.activeRun!.configuredDurationMinutes, 15);
    expect(manager.activeRun!.challengeTarget?.challengerCallsign, 'BA4YYY');
    expect(settings.contestId, 'CQ-WW-SSB');
    expect(settings.contestModeId, TrainingMode.run.id);
    expect(settings.difficulty, TrainingDifficulty.beginner);
    expect(settings.incomingAccent, IncomingAccent.auto);
    expect(settings.contestDuration, 10);

    // Timer locked to the challenge's 15 minutes.
    expect(manager.contestTimer.totalDuration, const Duration(minutes: 15));

    manager.stopContest();
    expect(manager.activeRun, isNull);
    expect(manager.isActiveChallenge, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(reviews, hasLength(1));
    final review = reviews.single;
    expect(review.metadata.contestId, 'CQ-WPX');
    expect(review.metadata.modeId, TrainingMode.pileup.id);
    expect(review.metadata.difficultyId, TrainingDifficulty.advanced.id);
    expect(review.metadata.accentId, IncomingAccent.japan.id);
    expect(review.metadata.questionSeed, 778899);
    expect(review.metadata.audioSeed, 112233);
    expect(review.metadata.configuredDurationMinutes, 15);
    expect(review.metadata.challengeTarget?.challengerCallsign, 'BA4YYY');
    expect(review.metadata.challengeTarget?.score, 9870);
  });

  test(
    'invalid challenge aborts to an ordinary run without live challenge state',
    () async {
      settings
        ..stationCallsign = 'BG1XXX'
        ..contestId = 'CQ-WW-SSB'
        ..contestModeId = TrainingMode.run.id
        ..difficulty = TrainingDifficulty.beginner
        ..incomingAccent = IncomingAccent.auto
        ..contestDuration = 10
        ..armChallenge(_challenge(contestId: 'FROM-THE-FUTURE'));

      final result = await manager.startContest();

      expect(result.started, isTrue);
      expect(result.abortedReason, ReplayAbortReason.challengeInvalid);
      expect(settings.pendingChallenge, isNull);
      expect(manager.activeRun, isNotNull);
      expect(manager.isActiveChallenge, isFalse);
      expect(manager.activeRun!.challengeTarget, isNull);
      expect(manager.activeRun!.contestId, 'CQ-WW-SSB');
    },
  );
}

PendingChallenge _challenge({String contestId = 'CQ-WPX'}) => PendingChallenge(
  session: TrainingSession(
    contestId: contestId,
    contestName: contestId,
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
    sourceAppVersion: '0.4.0',
  ),
  armedAtUtc: DateTime.utc(2026, 12, 10),
);

class _NoopAudioLoader extends AudioLoader {
  new() : super(primeAssetIndex: false);

  @override
  Future<void> warmUp(AudioWarmUpRequest request) async {}
}
