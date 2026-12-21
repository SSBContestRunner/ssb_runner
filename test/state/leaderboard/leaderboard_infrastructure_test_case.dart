import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/db/practice_run_detail_store.dart';
import 'package:ssb_runner/db/practice_run_list_store.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/leaderboard/credential_store.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api_client.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_credential_vault.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_endpoint.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_json_reader.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/ranked_run_summary.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

import 'leaderboard_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  tearDown(() {
    PlatformCapabilities.resetForTesting();
    LeaderboardEndpoint.debugApiBaseOverride = null;
    LeaderboardEndpoint.debugEntryBaseOverride = null;
  });

  test('operation failure exposes machine getters', () {
    const apiFailure = LeaderboardApiFailure(
      statusCode: 429,
      code: 'rate_limited',
      details: LeaderboardApiFailureDetails(
        rejectReason: 'timeline_invalid',
        retryAfterSeconds: 7,
        detail: 'slow',
        transportFailure: LeaderboardTransportFailure.timeout,
      ),
    );
    const failure = LeaderboardOperationFailure(api: apiFailure);
    expect(failure.code, 'rate_limited');
    expect(failure.statusCode, 429);
    expect(failure.retryAfterSeconds, 7);
    expect(failure.rejectReason, 'timeline_invalid');
    expect(failure.transport, LeaderboardTransportFailure.timeout);
    expect(failure.isUnauthorized, isFalse);
    expect(failure.isRateLimited, isTrue);
    const clientFailure = LeaderboardOperationFailure(
      client: LeaderboardClientFailure.invalidState,
      detail: 'x',
    );
    expect(clientFailure.code, 'invalidState');
    expect(clientFailure.statusCode, isNull);
    expect(clientFailure.isUnauthorized, isFalse);
    expect(clientFailure.isRateLimited, isFalse);
    expect(const LeaderboardOperationFailure().code, 'unknown');
  });

  test('account DTO serialization round-trips', () {
    const challenge = LeaderboardChallenge(
      challenge: 'chal',
      expiresAt: 10,
      difficultyBits: 4,
    );
    expect(challenge.toJson(), {
      'challenge': 'chal',
      'expiresAt': 10,
      'difficultyBits': 4,
    });
    const auth = LeaderboardAuthResult(
      playerId: 'pl',
      publicId: 'pb',
      recoveryCode: 'code',
      token: 'tok',
    );
    expect(auth.toJson()['token'], 'tok');
    const authNoToken = LeaderboardAuthResult(
      playerId: 'pl',
      publicId: 'pb',
      recoveryCode: 'code',
    );
    expect(authNoToken.toJson().containsKey('token'), isFalse);
    const consent = LeaderboardConsent(consentVersion: 'v1', consentedAt: 3);
    expect(consent.toJson(), {'consentVersion': 'v1', 'consentedAt': 3});
    expect(const LeaderboardRegisterOptions().purpose, 'standard');
    final me = testMe();
    expect(me.toJson()['publicId'], me.publicId);
    expect(me.withConsent(consent).consentVersion, 'v1');
    expect(me.withHideCallsign(hideCallsign: true).hideCallsign, isTrue);
    expect(me.withTokenExpiresAt(99).tokenExpiresAt, 99);
  });

  test('json reader rejects wrong types and empty strings', () {
    expect(
      () => LeaderboardJson.parseObject('not json'),
      throwsFormatException,
    );
    expect(() => LeaderboardJson.parseObject('[]'), throwsFormatException);
    expect(() => LeaderboardJson.map(1, 'x'), throwsFormatException);
    expect(() => LeaderboardJson.list('x', 'x'), throwsFormatException);
    expect(() => LeaderboardJson.string(1, 'x'), throwsFormatException);
    expect(
      () => LeaderboardJson.nonEmptyString('', 'x'),
      throwsFormatException,
    );
    expect(() => LeaderboardJson.integer('1', 'x'), throwsFormatException);
    expect(() => LeaderboardJson.boolean('true', 'x'), throwsFormatException);
    expect(() => LeaderboardJson.number('1', 'x'), throwsFormatException);
    final json = <String, Object?>{
      'text': 'v',
      'int': 1,
      'bool': true,
      'number': 2,
      'map': <String, Object?>{'a': 1},
      'list': <Object?>[1],
    };
    expect(LeaderboardJson.map(json, 'map'), isNotNull);
    expect(LeaderboardJson.list(json['list'], 'list'), hasLength(1));
    expect(LeaderboardJson.string('s', 's'), 's');
    expect(LeaderboardJson.integer(1, 'i'), 1);
    expect(LeaderboardJson.boolean(true, 'b'), isTrue);
    expect(LeaderboardJson.number(2, 'n'), 2.0);
    expect(LeaderboardJson.optionalNumber(json, 'missing'), isNull);
    expect(LeaderboardJson.optionalMap(json, 'map'), isNotNull);
    expect(LeaderboardJson.optionalMap(json, 'missing'), isNull);
    expect(LeaderboardJson.optionalList(json, 'list'), isNotNull);
    expect(LeaderboardJson.optionalList(json, 'missing'), isNull);
    expect(LeaderboardJson.optionalInt(json, 'missing'), isNull);
    expect(LeaderboardJson.optionalText(json, 'missing'), isNull);
    expect(LeaderboardJson.optionalText(json, 'text'), 'v');
    expect(
      () => LeaderboardJson.optionalMap(json, 'text'),
      throwsFormatException,
    );
    expect(
      () => LeaderboardJson.optionalList(json, 'text'),
      throwsFormatException,
    );
    expect(
      () => LeaderboardJson.rejectUnknown(json, const {'a'}, 'label'),
      throwsFormatException,
    );
  });

  test('run result serialization and detail parsing', () {
    final result = testRunResult(retryAfter: 5);
    final encoded = result.toJson();
    expect(encoded['state'], 'settled');
    expect(encoded['retryAfter'], 5);
    final decoded = LeaderboardRunResult.fromJson(encoded);
    expect(decoded.verifiedScore, 12);
    expect(decoded.initialStatus, 'verified');
    expect(testRunResult(state: 'open').toJson()['status'], isNull);
    expect(testRunResult(state: 'pending', retryAfter: 9).retryAfterSeconds, 9);
    final detail = LeaderboardRunDetail.fromJson(<String, Object?>{
      'runId': 'run_1',
      'status': 'verified',
      'visibility': 'public',
      'result': <String, Object?>{
        'initialStatus': 'verified',
        'status': 'verified',
        'verifiedScore': 1,
        'verifiedQsoCount': 1,
        'normalizedScore': 0.1,
      },
      'finishedAtMs': 1800000,
      'served': <Object?>[
        <String, Object?>{'ordinal': 0, 'atMs': 100},
      ],
      'answers': <Object?>[
        <String, Object?>{
          'ordinal': 0,
          'atMs': 500,
          'callsign': 'K1AAA',
          'exchange': '1',
        },
      ],
    });
    expect(detail.result?.verifiedScore, 1);
    expect(
      () => LeaderboardRunResult.fromJson(<String, Object?>{'runId': 'r'}),
      throwsFormatException,
    );
    expect(
      () => LeaderboardRunDetail.fromJson(<String, Object?>{
        'runId': 'run_1',
        'status': 'verified',
        'visibility': 'public',
        'result': null,
        'finishedAtMs': 1,
        'served': <Object?>[
          <String, Object?>{'ordinal': 0},
        ],
        'answers': <Object?>[],
      }),
      throwsFormatException,
    );
  });

  test('clock ports and retry policy behave deterministically', () async {
    final clock = SystemMonotonicClock();
    final first = clock.nowMs();
    final second = clock.nowMs();
    expect(second, greaterThanOrEqualTo(first));

    final scheduler = TimerLeaderboardScheduler();
    final completer = Completer<void>();
    scheduler.schedule(Duration.zero, () async {
      completer.complete();
    });
    await completer.future;
    var cancelledRan = false;
    scheduler
      ..schedule(const Duration(hours: 1), () async {
        cancelledRan = true;
      })
      ..cancelAll();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(cancelledRan, isFalse);

    const policy = LeaderboardRetryPolicy(
      maxAttempts: 3,
      baseDelay: Duration(milliseconds: 100),
      maxDelay: Duration(milliseconds: 250),
    );
    expect(policy.delayForAttempt(-2), const Duration(milliseconds: 100));
    expect(policy.delayForAttempt(1), const Duration(milliseconds: 100));
    expect(policy.delayForAttempt(2), const Duration(milliseconds: 200));
    expect(policy.delayForAttempt(3), const Duration(milliseconds: 250));
    expect(policy.delayForAttempt(50), const Duration(milliseconds: 250));
  });

  test('credential vault mirrors the secure store and fail-closes', () async {
    final store = FakeCredentialStore();
    final vault = LeaderboardCredentialVault(store: store);
    const credentials = LeaderboardCredentials(
      playerId: 'pl_1',
      publicId: 'pb_1',
      token: 'tok',
    );
    await vault.save(credentials);
    expect(vault.credentials, same(credentials));
    expect(vault.token, 'tok');
    expect(vault.playerId, 'pl_1');
    expect(vault.publicId, 'pb_1');
    expect(store.credentials, same(credentials));
    expect(await vault.load(), same(credentials));
    await vault.clear();
    expect(vault.credentials, isNull);
    expect(store.credentials, isNull);

    final failingStore = FakeCredentialStore()..saveUnavailable = true;
    final failingVault = LeaderboardCredentialVault(store: failingStore);
    await expectLater(
      failingVault.save(credentials),
      throwsA(isA<LeaderboardCredentialStoreUnavailable>()),
    );
    expect(failingVault.credentials, isNull);
  });

  test('endpoint resolves web and native bases', () {
    final web = LeaderboardEndpoint.web();
    expect(web.usesCookies, isTrue);
    expect(web.apiBase.path, LeaderboardEndpoint.kLeaderboardApiBasePath);
    expect(web.resolveApi('me').path, '/api/lb/v1/me');
    expect(web.resolveApi('leaderboards', {'limit': '2'}).query, 'limit=2');
    expect(web.resolveEntry('players').path, '/api/lb/v1/players');
    expect(web.resolveEntry('players', {'x': '1'}).query, 'x=1');

    final native = LeaderboardEndpoint.forPlatform(
      isWeb: false,
      apiBase: Uri.parse('https://api.example.test/api/lb/v1'),
      entryBase: Uri.parse('https://entry.example.test/api/lb/v1/'),
    );
    expect(native.usesCookies, isFalse);
    expect(native.apiBase.path, '/api/lb/v1/');
    expect(native.entryBase.path, '/api/lb/v1/');
    expect(native.resolveApi('me').host, 'api.example.test');
    expect(native.resolveEntry('players').host, 'entry.example.test');

    final trailing = LeaderboardEndpoint.forPlatform(
      isWeb: false,
      apiBase: Uri.parse('https://api.example.test/api/lb/v1/'),
      entryBase: Uri.parse('https://entry.example.test/api/lb/v1/'),
    );
    expect(trailing.apiBase.path, '/api/lb/v1/');
    expect(LeaderboardEndpoint.forPlatform(isWeb: true).usesCookies, isTrue);
    expect(
      () => LeaderboardEndpoint.forPlatform(isWeb: false),
      throwsStateError,
    );
    expect(
      () => LeaderboardEndpoint.forPlatform(
        isWeb: false,
        apiBase: Uri.parse('https://api.example.test/api/lb/v1/'),
      ),
      throwsStateError,
    );
    final unslashed = LeaderboardEndpoint(
      apiBase: Uri.parse('https://api.example.test/api/lb/v1'),
      entryBase: Uri.parse('https://entry.example.test/api/lb/v1'),
      authMode: LeaderboardAuthMode.nativeBearer,
    );
    expect(unslashed.resolveApi('me').path, '/api/lb/v1/me');
    expect(unslashed.resolveApi('me').host, 'api.example.test');
    expect(unslashed.resolveEntry('players').host, 'entry.example.test');
    LeaderboardEndpoint.debugApiBaseOverride =
        'https://api.example.test/api/lb/v1';
    LeaderboardEndpoint.debugEntryBaseOverride =
        'https://entry.example.test/api/lb/v1';
    final configured = LeaderboardEndpoint.forPlatform(isWeb: false);
    expect(configured.apiBase.host, 'api.example.test');
    expect(configured.entryBase.host, 'entry.example.test');
  });

  test('tryForPlatform fails closed for missing or invalid native bases', () {
    PlatformCapabilities.debugIsWebOverride = false;
    LeaderboardEndpoint.debugApiBaseOverride = null;
    LeaderboardEndpoint.debugEntryBaseOverride = null;

    final web = LeaderboardEndpoint.tryForPlatform(isWeb: true);
    expect(web, isNotNull);
    expect(web!.usesCookies, isTrue);
    expect(web.apiBase.path, LeaderboardEndpoint.kLeaderboardApiBasePath);

    expect(LeaderboardEndpoint.tryForPlatform(isWeb: false), isNull);

    LeaderboardEndpoint.debugApiBaseOverride = '   ';
    LeaderboardEndpoint.debugEntryBaseOverride = '   ';
    expect(LeaderboardEndpoint.tryForPlatform(isWeb: false), isNull);

    LeaderboardEndpoint.debugApiBaseOverride = 'https://[::1';
    LeaderboardEndpoint.debugEntryBaseOverride =
        'https://entry.example.test/api/lb/v1/';
    expect(LeaderboardEndpoint.tryForPlatform(isWeb: false), isNull);

    LeaderboardEndpoint.debugApiBaseOverride =
        'https://api.example.test/api/lb/v1/';
    LeaderboardEndpoint.debugEntryBaseOverride = '/api/lb/v1/';
    expect(LeaderboardEndpoint.tryForPlatform(isWeb: false), isNull);

    LeaderboardEndpoint.debugApiBaseOverride =
        'ftp://api.example.test/api/lb/v1/';
    expect(LeaderboardEndpoint.tryForPlatform(isWeb: false), isNull);

    LeaderboardEndpoint.debugApiBaseOverride =
        'https://api.example.test/api/lb/v1/';
    LeaderboardEndpoint.debugEntryBaseOverride =
        'https://entry.example.test/api/lb/v1/';
    expect(LeaderboardEndpoint.tryForPlatform(isWeb: false), isNotNull);

    expect(
      LeaderboardEndpoint.tryForPlatform(
        isWeb: false,
        apiBase: Uri.parse('/api/lb/v1/'),
        entryBase: Uri.parse('https://entry.example.test/api/lb/v1/'),
      ),
      isNull,
    );
    expect(
      LeaderboardEndpoint.tryForPlatform(
        isWeb: false,
        apiBase: Uri.parse('https://api.example.test/api/lb/v1/'),
        entryBase: Uri.parse('ftp://entry.example.test/api/lb/v1/'),
      ),
      isNull,
    );
  });

  test('tryForPlatform trims and normalizes valid native bases', () {
    PlatformCapabilities.debugIsWebOverride = false;
    LeaderboardEndpoint.debugApiBaseOverride =
        ' https://api.example.test/api/lb/v1 ';
    LeaderboardEndpoint.debugEntryBaseOverride =
        ' http://entry.example.test/api/lb/v1 ';
    final endpoint = LeaderboardEndpoint.tryForPlatform();
    expect(endpoint, isNotNull);
    expect(endpoint!.authMode, LeaderboardAuthMode.nativeBearer);
    expect(endpoint.apiBase.scheme, 'https');
    expect(endpoint.apiBase.host, 'api.example.test');
    expect(endpoint.apiBase.path, '/api/lb/v1/');
    expect(endpoint.entryBase.scheme, 'http');
    expect(endpoint.entryBase.host, 'entry.example.test');
    expect(endpoint.entryBase.path, '/api/lb/v1/');
  });

  test('forPlatform describes the missing or invalid endpoint fields', () {
    PlatformCapabilities.debugIsWebOverride = false;
    LeaderboardEndpoint.debugApiBaseOverride = null;
    LeaderboardEndpoint.debugEntryBaseOverride = null;

    expect(
      () => LeaderboardEndpoint.forPlatform(isWeb: false),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          allOf(
            contains('LEADERBOARD_API_BASE'),
            contains('LEADERBOARD_ENTRY_BASE'),
          ),
        ),
      ),
    );
    expect(
      () => LeaderboardEndpoint.forPlatform(
        isWeb: false,
        apiBase: Uri.parse('https://api.example.test/api/lb/v1/'),
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          allOf(
            contains('LEADERBOARD_ENTRY_BASE'),
            isNot(contains('LEADERBOARD_API_BASE')),
          ),
        ),
      ),
    );
    expect(
      () => LeaderboardEndpoint.forPlatform(
        isWeb: false,
        entryBase: Uri.parse('https://entry.example.test/api/lb/v1/'),
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('LEADERBOARD_API_BASE'),
        ),
      ),
    );
    expect(
      () => LeaderboardEndpoint.forPlatform(
        isWeb: false,
        apiBase: Uri.parse('ftp://api.example.test/api/lb/v1/'),
        entryBase: Uri.parse('https://entry.example.test/api/lb/v1/'),
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('API client defaults to a system monotonic clock', () {
    final client = LeaderboardApiClient(
      http: FakeTransport(),
      endpoint: LeaderboardEndpoint.web(),
    );
    expect(client.clock, isA<SystemMonotonicClock>());
    expect(client.tokenProvider, isNull);
  });

  test('abandonTicket maps non-2xx responses to failures', () async {
    final fixture = FakeTransport(
      (_) async => jsonResponse(404, <String, Object?>{'code': 'not_found'}),
    );
    final client = LeaderboardApiClient(
      http: fixture,
      endpoint: LeaderboardEndpoint.web(),
    );
    await expectLater(
      client.abandonTicket('tkt_1'),
      throwsA(
        isA<LeaderboardApiFailure>().having((f) => f.code, 'code', 'not_found'),
      ),
    );
  });

  test(
    'runtime ports provide silent audio, secure hex and unconfigured loader',
    () async {
      final audio = SilentRankedAudioPort();
      await audio.playQuestion(callsign: 'K1AAA', exchange: '1');
      await audio.stop();
      final random = SecureLeaderboardRandomPort();
      final hex = random.hexBytes(16);
      expect(hex, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(random.hexBytes(0), isEmpty);
      await expectLater(
        UnconfiguredLeaderboardLatencyLoader().load(),
        throwsStateError,
      );
      final store = MemoryLeaderboardPendingStore();
      await store.writeIssueAttemptId('a');
      await store.writePendingRunId('r');
      expect(await store.readIssueAttemptId(), 'a');
      expect(await store.readPendingRunId(), 'r');
      expect(await store.readPendingRunId(), isNotNull);
    },
  );

  test('transport providers wire defaults and desktop token lookup', () async {
    PlatformCapabilities.debugIsWebOverride = true;
    final container = ProviderContainer.test(
      overrides: <Override>[
        leaderboardCredentialStoreProvider.overrideWithValue(
          FakeCredentialStore(),
        ),
        leaderboardHttpClientProvider.overrideWithValue(FakeTransport()),
      ],
    );
    addTearDown(container.dispose);
    final endpoint = container.read(leaderboardEndpointProvider);
    expect(endpoint?.usesCookies, isTrue);
    final http = container.read(leaderboardHttpClientProvider);
    expect(http, isA<FakeTransport>());
    final store = container.read(leaderboardCredentialStoreProvider);
    expect(store, isA<FakeCredentialStore>());
    final vault = container.read(leaderboardCredentialVaultProvider);
    expect(vault.store, same(store));
    final clock = container.read(leaderboardMonotonicClockProvider);
    expect(clock.nowMs(), greaterThanOrEqualTo(0));
    final scheduler = container.read(leaderboardSchedulerProvider);
    var scheduled = false;
    scheduler.schedule(Duration.zero, () async {
      scheduled = true;
    });
    final client = container.read(leaderboardApiClientProvider);
    expect(client.endpoint?.usesCookies, isTrue);
    expect(await client.tokenProvider!(), isNull);
    final api = container.read(leaderboardApiProvider);
    expect(api, isA<LeaderboardApiClient>());
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(scheduled, isTrue);
  });

  test('transport provider reads a missing native endpoint as null', () async {
    PlatformCapabilities.debugIsWebOverride = false;
    LeaderboardEndpoint.debugApiBaseOverride = null;
    LeaderboardEndpoint.debugEntryBaseOverride = null;
    final container = ProviderContainer.test();
    addTearDown(container.dispose);
    expect(container.read(leaderboardEndpointProvider), isNull);
    final client = container.read(leaderboardApiClientProvider);
    expect(client.endpoint, isNull);
    final api = container.read(leaderboardApiProvider);
    expect(api, isA<LeaderboardApiClient>());
    expect((api as LeaderboardApiClient).endpoint, isNull);
    final http = container.read(leaderboardHttpClientProvider);
    expect(http, isNotNull);
    final store = container.read(leaderboardCredentialStoreProvider);
    expect(store, isNotNull);
  });

  test('run providers expose working production defaults', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final callsignLoader = CallsignLoader()..callSigns.add('K1AAA');
    final shared = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = AppSettings(prefs: shared);
    final container = ProviderContainer.test(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(database),
        appSettingsProvider.overrideWithValue(settings),
        callsignLoaderProvider.overrideWithValue(callsignLoader),
        dxccManagerProvider.overrideWithValue(DxccManager(database: database)),
        audioLoaderProvider.overrideWithValue(_ToneLoader()),
        audioPlayerProvider.overrideWithValue(_FakePlayer()),
      ],
    );
    addTearDown(container.dispose);
    final wall = container.read(leaderboardWallClockProvider);
    expect(wall(), isA<DateTime>());
    final pending = container.read(leaderboardPendingStoreProvider);
    await pending.writePendingRunId('r');
    expect(await pending.readPendingRunId(), 'r');
    final random = container.read(leaderboardRandomProvider);
    expect(random.hexBytes(4), hasLength(8));
    final audio = container.read(leaderboardAudioPortProvider);
    await audio.stop();
    final policy = container.read(leaderboardRetryPolicyProvider);
    expect(policy.maxAttempts, greaterThan(0));
    final latency = container.read(leaderboardLatencyLoaderProvider);
    expect(latency, isNotNull);
    final pool = await container.read(leaderboardPoolLoaderProvider).load();
    expect(pool, isEmpty);
    final journal = container.read(leaderboardJournalProvider);
    expect(journal, isA<RankedJournal>());
    expect(await journal.load('missing'), isNull);

    final sink = container.read(leaderboardReviewSinkProvider);
    expect(container.read(listeningReviewRevisionProvider), 0);
    final review =
        TrainingRunReview(
          metadata: TrainingRunMetadata(
            session: const TrainingSession(
              contestId: kContestId,
              contestName: kContestId,
              modeId: kModeId,
              difficultyId: kDifficultyId,
            ),
            environment: const TrainingRunEnvironment(
              seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
            ),
            start: TrainingRunStart(
              runId: 'run_1',
              startedAt: DateTime.utc(2026),
            ),
          ),
          tally: const TrainingRunTally(
            score: TrainingRunScore(score: 12, qsoCount: 4, correctCount: 4),
            errors: TrainingRunErrors(callsignErrors: 0, exchangeErrors: 0),
          ),
          timing: TrainingRunTiming(endedAt: DateTime.utc(2026, 1, 1, 0, 30)),
        ).withRanked(
          const RankedRunSummary(
            verdict: RankedVerdict(
              initialStatus: 'verified',
              status: 'verified',
            ),
            score: RankedScore(
              verifiedScore: 12,
              verifiedQsoCount: 4,
              normalizedScore: 40,
            ),
            pack: RankedPackIdentity(packHash: 'pack-1', packLength: 10),
            versions: RankedVersions(
              contentVersion: 'c1',
              generatorVersion: 1,
              rulesetVersion: 1,
              seedPoolVersion: 1,
            ),
          ),
        );
    await sink(review);
    expect(settings.sessionHistory, hasLength(1));
    expect(settings.sessionHistory.single.metadata.runId, 'run_1');
    expect(jsonEncode(review.toJson()).contains('run_1'), isTrue);

    final page = await PracticeRunListStore(database)
        .queryPage(PracticeRunFilter.all);
    expect(page.items.map((item) => item.runId), ['run_1']);
    expect(page.items.single.setup.source, PracticeRunSource.review);
    expect(page.items.single.counts.hasDetails, isFalse);

    final entry = await PracticeRunDetailStore(database).findEntry('run_1');
    expect(entry, isNotNull);
    expect(entry!.summary.counts.effectiveQsoCount, 4);
    expect(entry.summary.counts.correctQsoCount, 4);
    expect(entry.summary.counts.totalRecordCount, 0);
    expect(entry.summary.counts.errorRecordCount, 0);
    final decoded = decodePracticeReview(entry.reviewJson);
    expect(decoded?.ranked?.verdict.status, 'verified');
    expect(decoded?.ranked?.pack.packHash, 'pack-1');
    expect(container.read(listeningReviewRevisionProvider), 1);
  });
}

class _ToneLoader extends AudioLoader {
  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async => Uint8List.fromList(List<int>.filled(16, 1));

  @override
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async => [Uint8List.fromList(List<int>.filled(16, 1))];
}

class _FakePlayer extends AudioPlayer {
  @override
  bool get isStarted => false;

  @override
  void setTrainingProfile(AudioTrainingProfile? profile) {}

  @override
  Future<void> startPlay() async {}

  @override
  void stopPlay() {}

  @override
  void addAudioData(
    Uint8List pcmData, {
    bool isResetCurrentStream = false,
    AudioClipOptions clip = const AudioClipOptions(),
    int? loadMs,
  }) {}
}
