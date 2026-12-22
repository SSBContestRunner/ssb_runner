import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/platform/leaderboard/credential_store.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_board_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_board_state.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_endpoint.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/training/session_review.dart';

const String testVariantNonce = '00112233445566778899aabbccddeeff';
const int testIssuedAt = 1767225600000;
const int testStartedAt = 1767225620000;
const int testStartExpiresAt = testIssuedAt + kExpiresAfterIssueMs;
const int testInitialMonoMs = 100000;

List<PoolEntry> testPool() => const <PoolEntry>[
  PoolEntry(callsign: 'K1AAA', prefix: 'K1', continent: 'NA'),
  PoolEntry(callsign: 'W2BBB', prefix: 'W2', continent: 'NA'),
  PoolEntry(callsign: 'JA1AAA', prefix: 'JA1', continent: 'AS'),
  PoolEntry(callsign: 'JH2BBB', prefix: 'JH2', continent: 'AS'),
  PoolEntry(callsign: 'DL1AAA', prefix: 'DL1', continent: 'EU'),
  PoolEntry(callsign: 'G2BBB', prefix: 'G2', continent: 'EU'),
  PoolEntry(callsign: 'VK1AAA', prefix: 'VK1', continent: 'OC'),
  PoolEntry(callsign: 'ZL2BBB', prefix: 'ZL2', continent: 'OC'),
  PoolEntry(callsign: 'PY1AAA', prefix: 'PY1', continent: 'SA'),
  PoolEntry(callsign: 'LU2BBB', prefix: 'LU2', continent: 'SA'),
  PoolEntry(callsign: 'ZS1AAA', prefix: 'ZS1', continent: 'AF'),
  PoolEntry(callsign: '5N2BBB', prefix: '5N2', continent: 'AF'),
];

ContentLatencyManifest testManifest({String contentVersion = kContentVersion}) {
  return ContentLatencyManifest(
    contentVersion: contentVersion,
    allowedAccents: const ['US'],
    allowedSpeeds: const [1],
    maxSpeed: 1,
    sourceAssets: const ContentSourceAssets(
      digest:
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      fileCount: 1,
      byAccent: {
        'US':
            'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      },
    ),
    segments: <String, int>{
      for (final token in kContentLatencySegments.split('')) token: 120,
    },
    formula: const ContentLatencyFormula(
      answerFloorMs: 100,
      serveFloorMs: 500,
      exchangeAudioWidths: {kContestId: 3},
    ),
  );
}

RankedPack testPack({
  List<PoolEntry>? pool,
  ContentLatencyManifest? manifest,
  int packLength = 4,
  int questionSeed = 424242,
}) {
  return generateRankedPack(
    pool: pool ?? testPool(),
    latencyResolver: contentLatencyResolver(manifest ?? testManifest()),
    questionSeed: questionSeed,
    stationContinent: 'AS',
    variantNonce: testVariantNonce,
    packLength: packLength,
  );
}

Map<String, Object?> testTicketJson(
  RankedPack pack, {
  Map<String, Object?> overrides = const <String, Object?>{},
}) {
  return <String, Object?>{
    'ticketId': 'tkt_0123456789abcdef0123456789abcdef',
    'runId': 'run_0123456789abcdef0123456789abcdef',
    'contestId': pack.contestId,
    'modeId': pack.modeId,
    'difficultyId': pack.difficultyId,
    'accentId': 'auto',
    'durationSeconds': pack.durationSeconds,
    'stationCallsign': 'BI1QJQ',
    'stationContinent': pack.stationContinent,
    'questionSeed': 424242,
    'audioSeed': 424243,
    'variantNonce': pack.variantNonce,
    'packHash': pack.packHash,
    'packLength': pack.packLength,
    'maxScore': pack.maxScore,
    'manifestVersion': 1,
    'rulesetVersion': pack.rulesetVersion,
    'generatorVersion': pack.generatorVersion,
    'contentVersion': pack.contentVersion,
    'seedPoolVersion': pack.seedPoolVersion,
    'startGraceSeconds': 60,
    'submitGraceSeconds': 30,
    'issuedAt': testIssuedAt,
    'expiresAt': testStartExpiresAt,
    ...overrides,
  };
}

RankedTicket testTicket({
  RankedPack? pack,
  Map<String, Object?> overrides = const {},
}) => RankedTicket.fromJson(
  testTicketJson(pack ?? testPack(), overrides: overrides),
);

StartTicketResult testStartResult({
  RankedTicket? ticket,
  int startedAt = testStartedAt,
  int? serverNow,
  int expiresAt = testStartExpiresAt,
  int sendMonoMs = testInitialMonoMs - 1000,
  int recvMonoMs = testInitialMonoMs,
}) {
  final face = ticket ?? testTicket();
  return StartTicketResult.fromJson(
    <String, Object?>{
      'ticketId': face.ticketId,
      'runId': face.runId,
      'startedAt': startedAt,
      'serverNow': serverNow ?? startedAt + 200,
      'expiresAt': expiresAt,
    },
    timing: LeaderboardRequestTiming(
      sentMonoMs: sendMonoMs,
      receivedMonoMs: recvMonoMs,
    ),
  );
}

Map<String, Object?> meJson({
  String? consentVersion = kConsentVersion,
  int? consentedAt = 1767225600000,
  int? tokenExpiresAt = 1767225600000 + 7776000000,
  int quotaLimit = 3,
  int quotaUsed = 0,
  bool hideCallsign = false,
  Map<String, Object?>? currentTicket,
}) {
  return <String, Object?>{
    'publicId': 'pb_0123456789abcdef0123456789abcdef',
    'displayName': 'BI1QJQ',
    'stationCallsign': 'BI1QJQ',
    'stationContinent': 'AS',
    'callsignVerified': false,
    'hideCallsign': hideCallsign,
    'consentVersion': consentVersion,
    'consentedAt': consentedAt,
    'tokenExpiresAt': tokenExpiresAt,
    'quota': <String, Object?>{
      'limit': quotaLimit,
      'used': quotaUsed,
      'remaining': quotaLimit - quotaUsed,
      'resetsAt': 1767312000000,
    },
    'currentTicket': currentTicket,
  };
}

LeaderboardMe testMe({
  String? consentVersion = kConsentVersion,
  int quotaUsed = 0,
  int quotaLimit = 3,
  bool hideCallsign = false,
  Map<String, Object?>? currentTicket,
}) {
  return LeaderboardMe.fromJson(
    meJson(
      consentVersion: consentVersion,
      quotaUsed: quotaUsed,
      quotaLimit: quotaLimit,
      hideCallsign: hideCallsign,
      currentTicket: currentTicket,
    ),
  );
}

LeaderboardRunResult testRunResult({
  String runId = 'run_0123456789abcdef0123456789abcdef',
  String state = 'settled',
  String status = 'verified',
  int verifiedScore = 12,
  int verifiedQsoCount = 2,
  double normalizedScore = 0.14,
  String? rejectReason,
  int? retryAfter,
}) {
  return LeaderboardRunResult.fromJson(<String, Object?>{
    'runId': runId,
    'state': state,
    if (state == 'settled') ...<String, Object?>{
      'initialStatus': status,
      'status': status,
      'verifiedScore': verifiedScore,
      'verifiedQsoCount': verifiedQsoCount,
      'normalizedScore': normalizedScore,
      'rejectReason': rejectReason,
    },
    'retryAfter': ?retryAfter,
  });
}

LeaderboardHttpResponse jsonResponse(
  int statusCode,
  Object? body, {
  Map<String, String> headers = const <String, String>{},
}) {
  return LeaderboardHttpResponse(
    statusCode: statusCode,
    headers: headers,
    body: body == null
        ? Uint8List(0)
        : Uint8List.fromList(utf8.encode(jsonEncode(body))),
  );
}

LeaderboardHttpResponse textResponse(
  int statusCode,
  String body, {
  Map<String, String> headers = const <String, String>{},
}) {
  return LeaderboardHttpResponse(
    statusCode: statusCode,
    headers: headers,
    body: Uint8List.fromList(utf8.encode(body)),
  );
}

class FakeTransport implements LeaderboardHttpClient {
  new([this.handler]);

  Future<LeaderboardHttpResponse> Function(LeaderboardHttpRequest request)?
  handler;
  final List<LeaderboardHttpRequest> requests = <LeaderboardHttpRequest>[];
  int closeCalls = 0;

  @override
  Future<LeaderboardHttpResponse> send(LeaderboardHttpRequest request) async {
    requests.add(request);
    final current = handler;
    if (current == null) {
      throw const LeaderboardTransportException(
        LeaderboardTransportFailure.offline,
      );
    }
    return await current(request);
  }

  @override
  void close() {
    closeCalls++;
  }
}

class FakeMonotonicClock implements MonotonicClock {
  new(this.value);

  int value;

  @override
  int nowMs() => value;
}

class ManualTask {
  new(this.delay, this.callback);

  final Duration delay;
  final Future<void> Function() callback;
}

class ManualScheduler implements LeaderboardScheduler {
  final List<ManualTask> tasks = <ManualTask>[];
  int cancelAllCalls = 0;

  @override
  void schedule(Duration delay, Future<void> Function() callback) {
    tasks.add(ManualTask(delay, callback));
  }

  @override
  void cancelAll() {
    cancelAllCalls++;
    tasks.clear();
  }

  Future<void> fireIndex(int index) async {
    final task = tasks.removeAt(index);
    await task.callback();
  }

  Future<void> fireLast() => fireIndex(tasks.length - 1);

  Future<void> fireAll() async {
    final copy = List<ManualTask>.of(tasks);
    tasks.clear();
    for (final task in copy) {
      await task.callback();
    }
  }
}

class FakeCredentialStore implements LeaderboardCredentialStore {
  LeaderboardCredentials? credentials;
  bool readUnavailable = false;
  bool saveUnavailable = false;
  bool clearUnavailable = false;
  int readCalls = 0;
  int saveCalls = 0;
  int clearCalls = 0;

  @override
  Future<LeaderboardCredentials?> read() async {
    readCalls++;
    if (readUnavailable) {
      throw const LeaderboardCredentialStoreUnavailable();
    }
    return credentials;
  }

  @override
  Future<void> save(LeaderboardCredentials value) async {
    saveCalls++;
    if (saveUnavailable) {
      throw const LeaderboardCredentialStoreUnavailable();
    }
    credentials = value;
  }

  @override
  Future<void> clear() async {
    clearCalls++;
    if (clearUnavailable) {
      throw const LeaderboardCredentialStoreUnavailable();
    }
    credentials = null;
  }
}

class FakeRandomPort implements LeaderboardRandomPort {
  final List<String> queue = <String>[];
  final List<int> lengths = <int>[];
  int _counter = 0;

  @override
  String hexBytes(int byteCount) {
    lengths.add(byteCount);
    if (queue.isNotEmpty) {
      return queue.removeAt(0);
    }
    _counter++;
    final hex = _counter.toRadixString(16).padLeft(2, '0');
    return hex * byteCount;
  }
}

class PlayedQuestion {
  const new(this.callsign, this.exchange);

  final String callsign;
  final String exchange;
}

class FakeAudioPort implements RankedAudioPort {
  final List<PlayedQuestion> played = <PlayedQuestion>[];
  int stopCalls = 0;
  bool throwOnPlay = false;
  bool throwOnStop = false;

  @override
  Future<void> playQuestion({
    required String callsign,
    required String exchange,
  }) async {
    played.add(PlayedQuestion(callsign, exchange));
    if (throwOnPlay) {
      throw StateError('audio failed');
    }
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    if (throwOnStop) {
      throw StateError('stop failed');
    }
  }
}

class RecordingReviewSink {
  final List<TrainingRunReview> reviews = <TrainingRunReview>[];
  bool throwOnSave = false;

  Future<void> call(TrainingRunReview review) async {
    if (throwOnSave) {
      throw StateError('save failed');
    }
    reviews.add(review);
  }
}

class FakePoolLoader implements LeaderboardPoolLoader {
  new([this.pool]) : throwOnLoad = false;

  new failing() : pool = null, throwOnLoad = true;

  final List<PoolEntry>? pool;
  final bool throwOnLoad;

  @override
  Future<List<PoolEntry>> load() async {
    if (throwOnLoad) {
      throw StateError('pool unavailable');
    }
    return pool ?? testPool();
  }
}

class FakeLatencyLoader implements LeaderboardLatencyLoader {
  new([this.manifest]) : throwOnLoad = false;

  new failing() : manifest = null, throwOnLoad = true;

  final ContentLatencyManifest? manifest;
  final bool throwOnLoad;

  @override
  Future<ContentLatencyManifest> load() async {
    if (throwOnLoad) {
      throw StateError('latency unavailable');
    }
    return manifest ?? testManifest();
  }
}

class FakeLeaderboardApi implements LeaderboardApi {
  final List<String> calls = <String>[];
  final List<LeaderboardRegisterRequest> registerRequests = [];
  final List<String> issuedAttemptIds = [];
  final List<String> startedTicketIds = [];
  final List<List<Object?>> abandonCalls = [];
  final List<SubmissionPayload> submissions = [];
  final List<String> queriedRunIds = [];
  final List<LeaderboardBoardQuery> boardQueries = [];
  final List<LeaderboardBoardQuery> mineQueries = [];

  LeaderboardDimensions dimensions = defaultLeaderboardDimensions();

  Future<LeaderboardChallenge> Function(String purpose)? fetchChallengeHandler;
  Future<LeaderboardAuthResult> Function(LeaderboardRegisterRequest request)?
  registerHandler;
  Future<LeaderboardAuthResult> Function(String playerId, String recoveryCode)?
  recoverHandler;
  Future<LeaderboardMe> Function()? getMeHandler;
  Future<LeaderboardConsent> Function(String version)? acceptConsentHandler;
  Future<LeaderboardTokenRefresh> Function()? rotateTokenHandler;
  Future<LeaderboardRevokeResult> Function()? revokeTokenHandler;
  Future<LeaderboardRecoveryRotation> Function(String recoveryCode)?
  rotateRecoveryCodeHandler;
  Future<LeaderboardPrivacyResult> Function(
    bool hideCallsign,
    String recoveryCode,
  )?
  updatePrivacyHandler;
  Future<LeaderboardMe> Function(String callsign, String recoveryCode)?
  changeCallsignHandler;
  Future<LeaderboardClaimResult> Function(String callsign, String evidenceRef)?
  submitClaimHandler;
  Future<RankedTicket> Function(String issueAttemptId)? issueTicketHandler;
  Future<StartTicketResult> Function(String ticketId)? startTicketHandler;
  Future<AbandonTicketResult> Function(
    String ticketId,
    String? reason,
    String? precheckReason,
  )?
  abandonTicketHandler;
  Future<LeaderboardSubmitResult> Function(
    String runId,
    SubmissionPayload payload,
  )?
  submitResultHandler;
  Future<LeaderboardRunResult> Function(String runId)? getResultHandler;
  Future<LeaderboardRunDetail> Function(String runId)? getRunDetailHandler;
  Future<LeaderboardRunVisibilityResult> Function(
    String runId,
    String recoveryCode,
  )?
  hideRunHandler;
  Future<LeaderboardRunVisibilityResult> Function(
    String runId,
    String recoveryCode,
  )?
  unhideRunHandler;
  Future<LeaderboardDeletionResult> Function(String recoveryCode)?
  deleteMeHandler;
  Future<LeaderboardCancelDeletionResult> Function(
    String recoveryCode,
    String? playerId,
  )?
  cancelDeletionHandler;
  Future<LeaderboardPage> Function(LeaderboardBoardQuery query)?
  fetchLeaderboardHandler;
  Future<LeaderboardMine> Function(LeaderboardBoardQuery query)?
  fetchMyRankHandler;

  Never _unexpected(String name) {
    calls.add(name);
    throw StateError('unexpected $name');
  }

  @override
  LeaderboardDimensions fetchBoardDimensions() => dimensions;

  @override
  Future<LeaderboardChallenge> fetchChallenge({String purpose = 'standard'}) {
    calls.add('fetchChallenge');
    final handler = fetchChallengeHandler;
    if (handler == null) {
      return Future<LeaderboardChallenge>.error(StateError('no challenge'));
    }
    return handler(purpose);
  }

  @override
  Future<LeaderboardAuthResult> register(LeaderboardRegisterRequest request) {
    calls.add('register');
    registerRequests.add(request);
    final handler = registerHandler;
    if (handler == null) {
      return Future<LeaderboardAuthResult>.error(StateError('no register'));
    }
    return handler(request);
  }

  @override
  Future<LeaderboardAuthResult> recover({
    required String playerId,
    required String recoveryCode,
  }) {
    calls.add('recover');
    final handler = recoverHandler;
    if (handler == null) {
      return Future<LeaderboardAuthResult>.error(StateError('no recover'));
    }
    return handler(playerId, recoveryCode);
  }

  @override
  Future<LeaderboardMe> getMe() {
    calls.add('getMe');
    final handler = getMeHandler;
    if (handler == null) {
      return Future<LeaderboardMe>.error(StateError('no getMe'));
    }
    return handler();
  }

  @override
  Future<LeaderboardConsent> acceptConsent(String consentVersion) {
    calls.add('acceptConsent');
    final handler = acceptConsentHandler;
    if (handler == null) {
      return Future<LeaderboardConsent>.error(StateError('no consent'));
    }
    return handler(consentVersion);
  }

  @override
  Future<LeaderboardTokenRefresh> rotateToken() {
    calls.add('rotateToken');
    final handler = rotateTokenHandler;
    if (handler == null) {
      return Future<LeaderboardTokenRefresh>.error(StateError('no rotate'));
    }
    return handler();
  }

  @override
  Future<LeaderboardRevokeResult> revokeToken() {
    calls.add('revokeToken');
    final handler = revokeTokenHandler;
    if (handler == null) {
      return Future<LeaderboardRevokeResult>.error(StateError('no revoke'));
    }
    return handler();
  }

  @override
  Future<LeaderboardRecoveryRotation> rotateRecoveryCode(String recoveryCode) {
    calls.add('rotateRecoveryCode');
    final handler = rotateRecoveryCodeHandler;
    if (handler == null) {
      return Future<LeaderboardRecoveryRotation>.error(StateError('no code'));
    }
    return handler(recoveryCode);
  }

  @override
  Future<LeaderboardPrivacyResult> updatePrivacy({
    required bool hideCallsign,
    required String recoveryCode,
  }) {
    calls.add('updatePrivacy');
    final handler = updatePrivacyHandler;
    if (handler == null) {
      return Future<LeaderboardPrivacyResult>.error(StateError('no privacy'));
    }
    return handler(hideCallsign, recoveryCode);
  }

  @override
  Future<LeaderboardMe> changeCallsign({
    required String callsign,
    required String recoveryCode,
  }) {
    calls.add('changeCallsign');
    final handler = changeCallsignHandler;
    if (handler == null) {
      return Future<LeaderboardMe>.error(StateError('no callsign'));
    }
    return handler(callsign, recoveryCode);
  }

  @override
  Future<LeaderboardClaimResult> submitClaim({
    required String callsign,
    required String evidenceRef,
  }) {
    calls.add('submitClaim');
    final handler = submitClaimHandler;
    if (handler == null) {
      return Future<LeaderboardClaimResult>.error(StateError('no claim'));
    }
    return handler(callsign, evidenceRef);
  }

  @override
  Future<RankedTicket> issueTicket(String issueAttemptId) {
    calls.add('issueTicket');
    issuedAttemptIds.add(issueAttemptId);
    final handler = issueTicketHandler;
    if (handler == null) {
      return Future<RankedTicket>.error(StateError('no issue'));
    }
    return handler(issueAttemptId);
  }

  @override
  Future<StartTicketResult> startTicket(String ticketId) {
    calls.add('startTicket');
    startedTicketIds.add(ticketId);
    final handler = startTicketHandler;
    if (handler == null) {
      return Future<StartTicketResult>.error(StateError('no start'));
    }
    return handler(ticketId);
  }

  @override
  Future<AbandonTicketResult> abandonTicket(
    String ticketId, {
    String? reason,
    String? precheckReason,
  }) {
    calls.add('abandonTicket');
    abandonCalls.add(<Object?>[ticketId, reason, precheckReason]);
    final handler = abandonTicketHandler;
    if (handler == null) {
      return Future<AbandonTicketResult>.error(StateError('no abandon'));
    }
    return handler(ticketId, reason, precheckReason);
  }

  @override
  Future<LeaderboardSubmitResult> submitResult(
    String runId,
    SubmissionPayload payload,
  ) {
    calls.add('submitResult');
    submissions.add(payload);
    final handler = submitResultHandler;
    if (handler == null) {
      return Future<LeaderboardSubmitResult>.error(StateError('no submit'));
    }
    return handler(runId, payload);
  }

  @override
  Future<LeaderboardRunResult> getResult(String runId) {
    calls.add('getResult');
    queriedRunIds.add(runId);
    final handler = getResultHandler;
    if (handler == null) {
      return Future<LeaderboardRunResult>.error(StateError('no result'));
    }
    return handler(runId);
  }

  @override
  Future<LeaderboardRunDetail> getRunDetail(String runId) {
    calls.add('getRunDetail');
    final handler = getRunDetailHandler;
    if (handler == null) {
      return _unexpected('run detail');
    }
    return handler(runId);
  }

  @override
  Future<LeaderboardRunVisibilityResult> hideRun(
    String runId,
    String recoveryCode,
  ) {
    calls.add('hideRun');
    final handler = hideRunHandler;
    if (handler == null) {
      return Future<LeaderboardRunVisibilityResult>.error(
        StateError('no hide'),
      );
    }
    return handler(runId, recoveryCode);
  }

  @override
  Future<LeaderboardRunVisibilityResult> unhideRun(
    String runId,
    String recoveryCode,
  ) {
    calls.add('unhideRun');
    final handler = unhideRunHandler;
    if (handler == null) {
      return Future<LeaderboardRunVisibilityResult>.error(
        StateError('no unhide'),
      );
    }
    return handler(runId, recoveryCode);
  }

  @override
  Future<LeaderboardDeletionResult> deleteMe(String recoveryCode) {
    calls.add('deleteMe');
    final handler = deleteMeHandler;
    if (handler == null) {
      return Future<LeaderboardDeletionResult>.error(StateError('no delete'));
    }
    return handler(recoveryCode);
  }

  @override
  Future<LeaderboardCancelDeletionResult> cancelDeletion({
    required String recoveryCode,
    String? playerId,
  }) {
    calls.add('cancelDeletion');
    final handler = cancelDeletionHandler;
    if (handler == null) {
      return Future<LeaderboardCancelDeletionResult>.error(
        StateError('no cancel'),
      );
    }
    return handler(recoveryCode, playerId);
  }

  @override
  Future<LeaderboardPage> fetchLeaderboard(LeaderboardBoardQuery query) {
    calls.add('fetchLeaderboard');
    boardQueries.add(query);
    final handler = fetchLeaderboardHandler;
    if (handler == null) {
      return Future<LeaderboardPage>.error(StateError('no board'));
    }
    return handler(query);
  }

  @override
  Future<LeaderboardMine> fetchMyRank(LeaderboardBoardQuery query) {
    calls.add('fetchMyRank');
    mineQueries.add(query);
    final handler = fetchMyRankHandler;
    if (handler == null) {
      return Future<LeaderboardMine>.error(StateError('no mine'));
    }
    return handler(query);
  }
}

class LeaderboardTestHarness {
  new({
    required this.container,
    required this.api,
    required this.store,
    required this.clock,
    required this.scheduler,
    required this.random,
    required this.audio,
    required this.sink,
    required this.database,
    required this.journal,
    required this.pendingStore,
  });

  final ProviderContainer container;
  final FakeLeaderboardApi api;
  final FakeCredentialStore store;
  final FakeMonotonicClock clock;
  final ManualScheduler scheduler;
  final FakeRandomPort random;
  final FakeAudioPort audio;
  final RecordingReviewSink sink;
  final AppDatabase database;
  final RankedJournal journal;
  final MemoryLeaderboardPendingStore pendingStore;

  LeaderboardAccountController get account =>
      container.read(leaderboardAccountControllerProvider.notifier);
  LeaderboardAccountState get accountState =>
      container.read(leaderboardAccountControllerProvider);
  RankedRunController get run =>
      container.read(rankedRunControllerProvider.notifier);
  RankedRunState get runState => container.read(rankedRunControllerProvider);
  LeaderboardBoardController get board =>
      container.read(leaderboardBoardControllerProvider.notifier);
  LeaderboardBoardState get boardState =>
      container.read(leaderboardBoardControllerProvider);

  void dispose() {
    container.dispose();
    unawaited(database.close());
  }
}

Future<LeaderboardTestHarness> createHarness({
  bool web = false,
  LeaderboardAuthMode? authMode,
  List<Override> overrides = const <Override>[],
  LeaderboardRetryPolicy retryPolicy = const LeaderboardRetryPolicy(
    maxAttempts: 2,
    baseDelay: Duration(milliseconds: 10),
    maxDelay: Duration(seconds: 1),
  ),
  LeaderboardPoolLoader? poolLoader,
  LeaderboardLatencyLoader? latencyLoader,
  RankedJournal? journalOverride,
  bool unconfiguredEndpoint = false,
  LeaderboardApi? apiOverride,
}) async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final api = FakeLeaderboardApi();
  final store = FakeCredentialStore();
  final clock = FakeMonotonicClock(testInitialMonoMs);
  final scheduler = ManualScheduler();
  final random = FakeRandomPort();
  final audio = FakeAudioPort();
  final sink = RecordingReviewSink();
  final database = AppDatabase(NativeDatabase.memory());
  final journal =
      journalOverride ??
      RankedJournal(database, clock: () => DateTime.utc(2026, 12, 19, 10));
  final pendingStore = MemoryLeaderboardPendingStore();
  final endpoint = LeaderboardEndpoint(
    apiBase: Uri.parse('https://api.example.test/api/lb/v1/'),
    entryBase: Uri.parse('https://entry.example.test/api/lb/v1/'),
    authMode:
        authMode ??
        (web
            ? LeaderboardAuthMode.webCookie
            : LeaderboardAuthMode.nativeBearer),
  );
  final container = ProviderContainer.test(
    retry: (_, _) => null,
    overrides: <Override>[
      leaderboardApiProvider.overrideWithValue(apiOverride ?? api),
      if (!unconfiguredEndpoint)
        leaderboardEndpointProvider.overrideWithValue(endpoint),
      leaderboardCredentialStoreProvider.overrideWithValue(store),
      leaderboardMonotonicClockProvider.overrideWithValue(clock),
      leaderboardSchedulerProvider.overrideWithValue(scheduler),
      leaderboardRandomProvider.overrideWithValue(random),
      leaderboardAudioPortProvider.overrideWithValue(audio),
      leaderboardReviewSinkProvider.overrideWithValue(sink.call),
      leaderboardPendingStoreProvider.overrideWithValue(pendingStore),
      leaderboardJournalProvider.overrideWithValue(journal),
      leaderboardPoolLoaderProvider.overrideWithValue(
        poolLoader ?? FakePoolLoader(),
      ),
      leaderboardLatencyLoaderProvider.overrideWithValue(
        latencyLoader ?? FakeLatencyLoader(),
      ),
      leaderboardRetryPolicyProvider.overrideWithValue(retryPolicy),
      ...overrides,
    ],
  );
  return LeaderboardTestHarness(
    container: container,
    api: api,
    store: store,
    clock: clock,
    scheduler: scheduler,
    random: random,
    audio: audio,
    sink: sink,
    database: database,
    journal: journal,
    pendingStore: pendingStore,
  );
}

/// Simulates a native desktop build without any leaderboard endpoint defines.
void simulateUnconfiguredNativeEndpoint() {
  PlatformCapabilities.debugIsWebOverride = false;
  LeaderboardEndpoint.debugApiBaseOverride = null;
  LeaderboardEndpoint.debugEntryBaseOverride = null;
  addTearDown(PlatformCapabilities.resetForTesting);
  addTearDown(() {
    LeaderboardEndpoint.debugApiBaseOverride = null;
    LeaderboardEndpoint.debugEntryBaseOverride = null;
  });
}

void seedNativeCredentials(FakeCredentialStore store) {
  store.credentials = const LeaderboardCredentials(
    playerId: 'pl_0123456789abcdef0123456789abcdef',
    publicId: 'pb_0123456789abcdef0123456789abcdef',
    token: 'token-value',
  );
}

void configureHappyMe(FakeLeaderboardApi api, {LeaderboardMe? me}) {
  final value = me ?? testMe();
  api.getMeHandler = () async => value;
}

void expectCalledOnce(LeaderboardTestHarness h, String name) {
  expect(h.api.calls.where((call) => call == name).length, 1);
}

Future<void> startHappyRun(LeaderboardTestHarness h, {RankedPack? pack}) async {
  final built = pack ?? testPack();
  final ticket = testTicket(pack: built);
  h.api.issueTicketHandler = (_) async => ticket;
  h.api.startTicketHandler = (_) async => testStartResult(ticket: ticket);
  if (h.accountState.status == LeaderboardAccountStatus.initial) {
    await h.account.refresh();
  }
  await h.run.prepare();
}

Map<String, Object?> boardEntryJson({
  int rank = 1,
  String publicId = 'pb_0123456789abcdef0123456789abcdef',
  String? callsign = 'BI1QJQ',
}) {
  return <String, Object?>{
    'rank': rank,
    'publicId': publicId,
    'displayName': callsign,
    'callsign': callsign,
    'callsignVerified': false,
    'continent': 'AS',
    'runCount': 3,
    'boardTotal': 30,
    'boardScore': 10,
    'bestQso': 10,
    'bestRate': 20,
    'bestEndedAt': 1767225600000,
  };
}

Map<String, Object?> boardPageJson({
  List<Map<String, Object?>>? entries,
  String? nextCursor,
  int total = 1,
}) {
  return <String, Object?>{
    'boardKey': 'lb1:board',
    'windowKey': 'all',
    'total': total,
    'nextCursor': nextCursor,
    'entries': entries ?? <Map<String, Object?>>[boardEntryJson()],
  };
}

Map<String, Object?> mineJson({bool ranked = true, int? rank = 1}) {
  return <String, Object?>{
    'boardKey': 'lb1:board',
    'windowKey': 'all',
    'ranked': ranked,
    'rank': rank,
    'total': 1,
    'runCount': ranked ? 3 : 1,
    'boardTotal': ranked ? 30 : 10,
    'boardScore': ranked ? 10 : null,
    'bestQso': 10,
    'bestRate': 20,
    'bestEndedAt': 1767225600000,
  };
}
