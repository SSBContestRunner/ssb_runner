import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_journal_events.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_precheck.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api_client.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';

import 'leaderboard_test_support.dart';

const LeaderboardRetryPolicy _fastRetry = LeaderboardRetryPolicy(
  maxAttempts: 2,
  baseDelay: Duration(milliseconds: 10),
  maxDelay: Duration(seconds: 1),
);

Future<LeaderboardTestHarness> _ready({
  bool web = false,
  LeaderboardRetryPolicy policy = _fastRetry,
  LeaderboardPoolLoader? poolLoader,
  LeaderboardLatencyLoader? latencyLoader,
}) async {
  final h = await createHarness(
    web: web,
    retryPolicy: policy,
    poolLoader: poolLoader,
    latencyLoader: latencyLoader,
  );
  addTearDown(h.dispose);
  if (!web) {
    seedNativeCredentials(h.store);
  }
  configureHappyMe(h.api);
  return h;
}

void _wireHappyTickets(
  LeaderboardTestHarness h, {
  RankedPack? pack,
  RankedTicket? ticket,
  StartTicketResult? startResult,
}) {
  final built = pack ?? testPack();
  final face = ticket ?? testTicket(pack: built);
  h.api.issueTicketHandler = (_) async => face;
  h.api.startTicketHandler = (_) async =>
      startResult ?? testStartResult(ticket: face);
  h.api.abandonTicketHandler = (ticketId, reason, precheckReason) async =>
      AbandonTicketResult(
        ticketId: ticketId,
        status: 'consumed',
        consumedReason: 'abandoned',
        statusCode: 202,
      );
}

LeaderboardSubmitResult _settled({
  int score = 12,
  int qso = 2,
  double normalized = 0.14,
  String status = 'verified',
  String? rejectReason,
}) {
  return LeaderboardSubmitResult(
    outcome: LeaderboardSubmitOutcome.settled,
    settled: LeaderboardSettledAck(
      runResult: testRunResult(
        verifiedScore: score,
        verifiedQsoCount: qso,
        normalizedScore: normalized,
        status: status,
        rejectReason: rejectReason,
      ),
      duplicate: false,
    ),
  );
}

Future<void> _finishWith(
  LeaderboardTestHarness h,
  Future<LeaderboardSubmitResult> Function(
    String runId,
    SubmissionPayload payload,
  )
  handler,
) async {
  h.api.submitResultHandler = handler;
  h.clock.value = h.runState.anchor!.localAnchorMs + kDurationMs;
  await h.run.handleTick();
}

int _durationClock(LeaderboardTestHarness h) =>
    h.runState.anchor!.localAnchorMs + kDurationMs;

void main() {
  group('prepare', () {
    test('not signed in fails without issuing a ticket', () async {
      final h = await createHarness();
      addTearDown(h.dispose);
      configureHappyMe(h.api);
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.failed);
      expect(h.runState.failure?.client, LeaderboardClientFailure.notSignedIn);
      expect(h.api.calls, isEmpty);
      expect(await h.pendingStore.readIssueAttemptId(), isNull);
    });

    test('account failure from refresh is propagated', () async {
      final h = await _ready();
      h.api.getMeHandler = () async => throw const LeaderboardApiFailure(
        statusCode: 401,
        code: 'unauthorized',
      );
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.failed);
      expect(h.runState.failure?.code, 'unauthorized');
      expect(h.api.calls, ['getMe']);
    });

    test(
      'null endpoint fails prepare through the API failure branch',
      () async {
        final h = await createHarness(
          apiOverride: LeaderboardApiClient(
            http: FakeTransport(),
            endpoint: null,
          ),
        );
        addTearDown(h.dispose);
        seedNativeCredentials(h.store);

        await h.run.prepare();

        expect(h.runState.phase, RankedRunPhase.failed);
        expect(h.runState.failure?.api?.isEndpointNotConfigured, isTrue);
        expect(h.runState.failure?.client, isNull);
        expect(await h.pendingStore.readIssueAttemptId(), isNull);
        expect(h.api.calls, isEmpty);
      },
    );

    test('missing endpoint provider fails prepare safely', () async {
      simulateUnconfiguredNativeEndpoint();
      final h = await createHarness(unconfiguredEndpoint: true);
      addTearDown(h.dispose);

      await h.run.prepare();

      expect(h.runState.phase, RankedRunPhase.failed);
      expect(
        h.runState.failure?.client,
        LeaderboardClientFailure.endpointNotConfigured,
      );
      expect(h.api.calls, isEmpty);
    });

    test('consent is required before issuing a ticket', () async {
      final h = await _ready();
      h.api.getMeHandler = () async => testMe(consentVersion: null);
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.failed);
      expect(
        h.runState.failure?.client,
        LeaderboardClientFailure.consentRequired,
      );
      expect(h.api.calls, ['getMe']);
    });

    test('pending deletion blocks prepare', () async {
      final h = await _ready();
      h.api.deleteMeHandler = (_) async => const LeaderboardDeletionResult(
        status: 'pending_deletion',
        purgeAfter: 5,
      );
      await h.account.refresh();
      await h.account.deleteMe('code');
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.failed);
      expect(
        h.runState.failure?.client,
        LeaderboardClientFailure.pendingDeletionRestricted,
      );
      expect(h.api.calls.where((call) => call == 'issueTicket'), isEmpty);
    });

    test('exhausted quota blocks ticket issue', () async {
      final h = await _ready();
      h.api.getMeHandler = () async => testMe(quotaUsed: 3);
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.failed);
      expect(
        h.runState.failure?.client,
        LeaderboardClientFailure.quotaExhausted,
      );
      expect(h.api.calls.where((call) => call == 'issueTicket'), isEmpty);
    });

    test(
      'happy path issues, prechecks, starts and serves question 0',
      () async {
        final h = await _ready();
        final pack = testPack();
        _wireHappyTickets(h, pack: pack);
        await h.run.prepare();
        final state = h.runState;
        expect(state.phase, RankedRunPhase.running);
        expect(state.ticket?.ticketId, 'tkt_0123456789abcdef0123456789abcdef');
        expect(state.pack?.packHash, pack.packHash);
        expect(state.anchor, isNotNull);
        expect(state.servedCount, 1);
        expect(state.answerCount, 0);
        expect(state.currentOrdinal, 0);
        expect(state.currentItem?.callsign, pack.items[0].callsign);
        expect(state.failure, isNull);
        expect(
          h.api.calls,
          containsAllInOrder(<String>['getMe', 'issueTicket', 'startTicket']),
        );
        expect(h.random.lengths, [16]);
        expect(h.api.issuedAttemptIds.single.length, 32);
        expect(await h.pendingStore.readIssueAttemptId(), isNull);
        expect(h.audio.played.single.callsign, pack.items[0].callsign);
        expect(h.audio.played.single.exchange, pack.items[0].exchange);
        final draft = await h.journal.load(state.ticket!.runId);
        expect(draft, isNotNull);
        expect(draft!.served.single.ordinal, 0);
        expect(draft.served.single.atMs, 700);
        expect(
          h.scheduler.tasks.single.delay,
          const Duration(milliseconds: 1799300),
        );
      },
    );

    test('prepare is locked while the run is active', () async {
      final h = await _ready();
      _wireHappyTickets(h);
      await h.run.prepare();
      final callCount = h.api.calls.length;
      await h.run.prepare();
      expect(h.api.calls.length, callCount);
      expect(h.runState.phase, RankedRunPhase.running);
    });

    test('resumes an unstarted open ticket from /me', () async {
      final h = await _ready();
      final pack = testPack();
      final face = testTicket(pack: pack);
      h.api.getMeHandler = () async => testMe(
        currentTicket: testTicketJson(
          pack,
          overrides: <String, Object?>{'status': 'open', 'startedAt': null},
        ),
      );
      h.api.startTicketHandler = (_) async => testStartResult(ticket: face);
      h.api.abandonTicketHandler = (ticketId, reason, precheckReason) async =>
          AbandonTicketResult(
            ticketId: ticketId,
            status: 'consumed',
            consumedReason: 'abandoned',
            statusCode: 200,
          );
      await h.journal.served(
        runId: face.runId,
        event: const RankedServed(ordinal: 0, atMs: 999),
      );
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.running);
      expect(h.api.issuedAttemptIds, isEmpty);
      expect(h.random.lengths, isEmpty);
      expect(h.api.startedTicketIds.single, face.ticketId);
      final draft = await h.journal.load(face.runId);
      expect(draft!.served.map((event) => event.atMs), [700]);
    });

    test(
      'a started current ticket surfaces interrupted and allows abandon',
      () async {
        final h = await _ready();
        final pack = testPack();
        final face = testTicket(pack: pack);
        h.api.getMeHandler = () async => testMe(
          currentTicket: testTicketJson(
            pack,
            overrides: <String, Object?>{
              'status': 'open',
              'startedAt': testStartedAt,
            },
          ),
        );
        await h.journal.served(
          runId: face.runId,
          event: const RankedServed(ordinal: 0, atMs: 100),
        );
        await h.run.prepare();
        expect(h.runState.phase, RankedRunPhase.interrupted);
        expect(h.runState.ticket?.ticketId, face.ticketId);
        expect(h.runState.anchor, isNull);
        expect(h.runState.servedCount, 0);
        expect(h.api.startedTicketIds, isEmpty);
        expect(await h.journal.load(face.runId), isNull);
        expect(h.audio.played, isEmpty);
        expect(h.scheduler.tasks, isEmpty);

        h.api.abandonTicketHandler = (ticketId, reason, precheckReason) async =>
            AbandonTicketResult(
              ticketId: ticketId,
              status: 'consumed',
              consumedReason: 'abandoned',
              statusCode: 200,
            );
        expect(await h.run.abandon(), isTrue);
        expect(h.runState.phase, RankedRunPhase.abandoned);
        expect(h.api.abandonCalls.single, <Object?>[
          face.ticketId,
          'user',
          null,
        ]);
      },
    );

    test('pending run id restores query-only unknown state', () async {
      final h = await _ready();
      await h.pendingStore.writePendingRunId('run_pending');
      await h.journal.served(
        runId: 'run_pending',
        event: const RankedServed(ordinal: 0, atMs: 10),
      );
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.unknown);
      expect(h.runState.runId, 'run_pending');
      expect(h.runState.result?.state, LeaderboardRunState.open);
      expect(h.runState.failure, isNull);
      expect(h.api.calls, isEmpty);
      expect(h.random.lengths, isEmpty);
      expect(await h.journal.load('run_pending'), isNull);
      expect(await h.pendingStore.readPendingRunId(), 'run_pending');
    });

    test(
      'pending run query can settle without local ticket metadata',
      () async {
        final h = await _ready();
        await h.pendingStore.writePendingRunId('run_pending');
        h.api.getResultHandler = (_) async => testRunResult(
          runId: 'run_pending',
          verifiedScore: 5,
          verifiedQsoCount: 1,
        );
        await h.run.prepare();
        await h.run.queryResult();
        expect(h.runState.phase, RankedRunPhase.result);
        expect(h.runState.result?.verifiedScore, 5);
        expect(h.sink.reviews, isEmpty);
        expect(await h.pendingStore.readPendingRunId(), isNull);
      },
    );

    test('unknown issue failure reuses the same attempt id', () async {
      final h = await _ready();
      final pack = testPack();
      final face = testTicket(pack: pack);
      h.api.issueTicketHandler = (_) async =>
          throw LeaderboardApiFailure.transport(
            LeaderboardTransportFailure.offline,
          );
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.failed);
      expect(h.runState.failure?.code, 'offline');
      expect(await h.pendingStore.readIssueAttemptId(), isNotNull);
      final first = h.api.issuedAttemptIds.single;
      expect(first.length, 32);

      h.api.issueTicketHandler = (_) async => face;
      h.api.startTicketHandler = (_) async => testStartResult(ticket: face);
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.running);
      expect(h.api.issuedAttemptIds, <String>[first, first]);
      expect(h.random.lengths, [16]);
      expect(await h.pendingStore.readIssueAttemptId(), isNull);
    });

    test(
      'terminal issue failure clears the attempt id for the next try',
      () async {
        final h = await _ready();
        final pack = testPack();
        final face = testTicket(pack: pack);
        h.api.issueTicketHandler = (_) async =>
            throw const LeaderboardApiFailure(
              statusCode: 429,
              code: 'rate_limited',
            );
        await h.run.prepare();
        expect(h.runState.phase, RankedRunPhase.failed);
        expect(await h.pendingStore.readIssueAttemptId(), isNull);
        expect(h.api.issuedAttemptIds.single.length, 32);

        h.api.issueTicketHandler = (_) async => face;
        h.api.startTicketHandler = (_) async => testStartResult(ticket: face);
        await h.run.prepare();
        expect(h.runState.phase, RankedRunPhase.running);
        expect(h.random.lengths, [16, 16]);
        expect(h.api.issuedAttemptIds[0], isNot(h.api.issuedAttemptIds[1]));
      },
    );

    test('precheck mismatch abandons with reason and never starts', () async {
      final h = await _ready();
      final pack = testPack();
      final bad = testTicket(
        pack: pack,
        overrides: <String, Object?>{'packHash': 'f' * 64},
      );
      _wireHappyTickets(h, pack: pack, ticket: bad);
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.failed);
      expect(
        h.runState.precheckFailure,
        RankedPrecheckFailure.packHashMismatch,
      );
      expect(
        h.runState.failure?.client,
        LeaderboardClientFailure.precheckFailed,
      );
      expect(h.runState.failure?.detail, 'packHash');
      expect(h.api.abandonCalls.single, <Object?>[
        bad.ticketId,
        'precheck_fail',
        'packHashMismatch',
      ]);
      expect(h.api.startedTicketIds, isEmpty);
      expect(h.audio.played, isEmpty);
      expect(h.scheduler.tasks, isEmpty);
      expect(h.runState.pack, isNull);
    });

    test('precheck invalid ticket shape is also abandoned', () async {
      final h = await _ready();
      final pack = testPack();
      final bad = testTicket(
        pack: pack,
        overrides: <String, Object?>{'packHash': 'short'},
      );
      _wireHappyTickets(h, pack: pack, ticket: bad);
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.failed);
      expect(h.runState.precheckFailure, RankedPrecheckFailure.invalidTicket);
      expect(h.api.abandonCalls.single[2], 'invalidTicket');
      expect(h.api.startedTicketIds, isEmpty);
    });

    test(
      'pool and latency loader failures abandon with detail reasons',
      () async {
        for (final entry
            in <(String, LeaderboardPoolLoader?, LeaderboardLatencyLoader?)>[
              ('pool_unavailable', FakePoolLoader.failing(), null),
              ('latency_unavailable', null, FakeLatencyLoader.failing()),
            ]) {
          final h = await _ready(poolLoader: entry.$2, latencyLoader: entry.$3);
          final pack = testPack();
          _wireHappyTickets(h, pack: pack);
          await h.run.prepare();
          expect(h.runState.phase, RankedRunPhase.failed);
          expect(h.runState.precheckFailure, isNull);
          expect(
            h.runState.failure?.client,
            LeaderboardClientFailure.precheckFailed,
          );
          expect(h.runState.failure?.detail, entry.$1);
          expect(h.api.abandonCalls.single[2], entry.$1);
          expect(h.api.startedTicketIds, isEmpty);
        }
      },
    );

    test(
      'abandon failure during precheck still reports precheck failure',
      () async {
        final h = await _ready();
        final pack = testPack();
        final bad = testTicket(
          pack: pack,
          overrides: <String, Object?>{'packHash': 'f' * 64},
        );
        _wireHappyTickets(h, pack: pack, ticket: bad);
        h.api.abandonTicketHandler = (_, _, _) async =>
            throw const LeaderboardApiFailure(
              statusCode: 503,
              code: 'outcome_unknown',
            );
        await h.run.prepare();
        expect(h.runState.phase, RankedRunPhase.failed);
        expect(
          h.runState.precheckFailure,
          RankedPrecheckFailure.packHashMismatch,
        );
      },
    );

    test(
      'start transport failure retries the same start then succeeds',
      () async {
        final h = await _ready();
        final pack = testPack();
        final face = testTicket(pack: pack);
        var attempts = 0;
        _wireHappyTickets(h, pack: pack, ticket: face);
        h.api.startTicketHandler = (_) async {
          attempts++;
          if (attempts == 1) {
            throw LeaderboardApiFailure.transport(
              LeaderboardTransportFailure.timeout,
            );
          }
          return testStartResult(ticket: face);
        };
        await h.run.prepare();
        expect(h.runState.phase, RankedRunPhase.starting);
        expect(h.api.startedTicketIds, hasLength(1));
        expect(
          h.scheduler.tasks.single.delay,
          const Duration(milliseconds: 10),
        );
        await h.scheduler.fireLast();
        expect(h.runState.phase, RankedRunPhase.running);
        expect(h.api.startedTicketIds, <String>[face.ticketId, face.ticketId]);
        expect(h.scheduler.tasks, hasLength(1));
        expect(
          h.scheduler.tasks.single.delay,
          const Duration(milliseconds: 1799300),
        );
      },
    );

    test(
      'start retry exhaustion enters startRetry and manual retry restarts',
      () async {
        final h = await _ready();
        final pack = testPack();
        final face = testTicket(pack: pack);
        _wireHappyTickets(h, pack: pack, ticket: face);
        h.api.startTicketHandler = (_) async =>
            throw const LeaderboardApiFailure(
              statusCode: 503,
              code: 'not_committed',
            );
        await h.run.prepare();
        expect(h.scheduler.tasks, hasLength(1));
        await h.scheduler.fireLast();
        expect(h.runState.phase, RankedRunPhase.startRetry);
        expect(h.runState.failure?.code, 'not_committed');
        expect(h.api.startedTicketIds, hasLength(2));

        await h.run.retryStart();
        expect(h.runState.phase, RankedRunPhase.starting);
        expect(h.scheduler.tasks, hasLength(1));
        await h.run.retryStart();
        expect(h.scheduler.tasks, hasLength(1));
        await h.scheduler.fireLast();
        expect(h.runState.phase, RankedRunPhase.startRetry);

        h.run.runState = const RankedRunState.idle();
        await h.run.retryStart();
        expect(h.runState.phase, RankedRunPhase.idle);
      },
    );

    test(
      'start explicit expiry and terminal errors stop without retry',
      () async {
        for (final entry in <(LeaderboardApiFailure, RankedRunPhase)>[
          (
            const LeaderboardApiFailure(
              statusCode: 410,
              code: 'ticket_expired',
            ),
            RankedRunPhase.expired,
          ),
          (
            const LeaderboardApiFailure(
              statusCode: 428,
              code: 'ticket_expired',
            ),
            RankedRunPhase.expired,
          ),
          (
            const LeaderboardApiFailure(statusCode: 400, code: 'bad_request'),
            RankedRunPhase.failed,
          ),
        ]) {
          final h = await _ready();
          final pack = testPack();
          final face = testTicket(pack: pack);
          _wireHappyTickets(h, pack: pack, ticket: face);
          h.api.startTicketHandler = (_) async => throw entry.$1;
          await h.run.prepare();
          expect(h.runState.phase, entry.$2);
          expect(h.runState.failure?.code, entry.$1.code);
          expect(h.scheduler.tasks, isEmpty);
          expect(h.api.startedTicketIds, hasLength(1));
        }
      },
    );

    test('start anchor problems fail before serving any question', () async {
      for (final entry
          in <
            (StartTicketResult Function(RankedTicket), LeaderboardClientFailure)
          >[
            (
              (face) => StartTicketResult.fromJson(
                <String, Object?>{
                  'ticketId': face.ticketId,
                  'runId': face.runId,
                  'startedAt': testStartedAt,
                  'serverNow': testStartedAt - 1,
                  'expiresAt': testStartExpiresAt,
                },
                timing: const LeaderboardRequestTiming(
                  sentMonoMs: testInitialMonoMs - 1000,
                  receivedMonoMs: testInitialMonoMs,
                ),
              ),
              LeaderboardClientFailure.invalidTimeAnchor,
            ),
            (
              (face) => testStartResult(
                ticket: face,
                sendMonoMs: 0,
                recvMonoMs: 12000,
              ),
              LeaderboardClientFailure.timeAnchorBudgetExceeded,
            ),
            (
              (face) => testStartResult(
                ticket: face,
                serverNow: testStartedAt + 66000,
              ),
              LeaderboardClientFailure.firstQuestionWindowMissed,
            ),
          ]) {
        final h = await _ready();
        final pack = testPack();
        final face = testTicket(pack: pack);
        _wireHappyTickets(h, pack: pack, ticket: face);
        h.api.startTicketHandler = (_) async => entry.$1(face);
        await h.run.prepare();
        expect(h.runState.phase, RankedRunPhase.failed);
        expect(h.runState.failure?.client, entry.$2);
        expect(h.audio.played, isEmpty);
        expect(h.scheduler.tasks, isEmpty);
        expect(h.runState.servedCount, 0);
        expect(await h.journal.load(face.runId), isNull);
      }
    });
  });

  group('running', () {
    test(
      'submitAnswer timing, next serve scheduling and single input',
      () async {
        final h = await _ready();
        expect(
          await h.run.submitAnswer('JA1ABC', '1'),
          RankedAnswerResult.notRunning,
        );
        expect(await h.run.skipQuestion(), RankedSkipResult.notRunning);
        _wireHappyTickets(h);
        await h.run.prepare();
        final anchor = h.runState.anchor!;
        final item = h.runState.currentItem!;
        final runId = h.runState.runId!;
        h.clock.value = anchor.localAnchorMs + 700 + item.minAnswerMs - 1;
        expect(
          await h.run.submitAnswer('JA1ABC', '1'),
          RankedAnswerResult.tooEarly,
        );
        expect(h.runState.answerCount, 0);

        final answerAt = 700 + item.minAnswerMs;
        h.clock.value = anchor.localAnchorMs + answerAt;
        expect(
          await h.run.submitAnswer('ja1abc', '001'),
          RankedAnswerResult.recorded,
        );
        expect(h.runState.answerCount, 1);
        expect(h.runState.servedCount, 1);
        expect(h.runState.question, isNull);
        expect(
          await h.run.submitAnswer('JA1ABC', '1'),
          RankedAnswerResult.notRunning,
        );
        expect(await h.run.skipQuestion(), RankedSkipResult.notRunning);
        final draft = await h.journal.load(runId);
        expect(draft!.answers.single.atMs, answerAt);
        expect(draft.answers.single.callsign, 'ja1abc');
        expect(h.scheduler.tasks, hasLength(2));
        await h.scheduler.fireLast();
        expect(h.runState.currentOrdinal, 1);
        expect(h.runState.servedCount, 2);
        expect(h.audio.played, hasLength(2));
        final nextServeAt = h.runState.answerCount == 1
            ? (await h.journal.load(runId))!.served[1].atMs
            : -1;
        expect(nextServeAt, greaterThanOrEqualTo(answerAt + 1));
        expect(nextServeAt, greaterThanOrEqualTo(700 + item.minServeMs));
      },
    );

    test(
      'skip enforces spacing, advances ordinals and exhausts the pack',
      () async {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        final anchor = h.runState.anchor!;
        final pack = h.runState.pack!;
        expect(await h.run.skipQuestion(), RankedSkipResult.tooEarly);
        var elapsed = 700;
        for (var ordinal = 0; ordinal < pack.items.length; ordinal++) {
          elapsed += pack.items[ordinal].minServeMs;
          h.clock.value = anchor.localAnchorMs + elapsed;
          final result = await h.run.skipQuestion();
          if (ordinal == pack.items.length - 1) {
            expect(result, RankedSkipResult.exhausted);
          } else {
            expect(result, RankedSkipResult.served);
            expect(h.runState.currentOrdinal, ordinal + 1);
          }
        }
        expect(h.runState.currentOrdinal, isNull);
        expect(h.runState.servedCount, pack.items.length);
        expect(h.audio.played, hasLength(pack.items.length));
        expect(h.runState.answerCount, 0);
        expect(await h.run.skipQuestion(), RankedSkipResult.notRunning);
      },
    );

    test('submitAnswer at duration finishes the run', () async {
      final h = await _ready();
      _wireHappyTickets(h);
      await h.run.prepare();
      h.api.submitResultHandler = (_, _) async =>
          _settled(score: 0, qso: 0, normalized: 0);
      h.clock.value = _durationClock(h);
      expect(
        await h.run.submitAnswer('JA1ABC', '1'),
        RankedAnswerResult.finished,
      );
      expect(h.runState.phase, RankedRunPhase.result);
      expect(h.runState.previewMismatch, isFalse);
    });

    test('skip at duration finishes the run', () async {
      final h = await _ready();
      _wireHappyTickets(h);
      await h.run.prepare();
      h.api.submitResultHandler = (_, _) async =>
          _settled(score: 0, qso: 0, normalized: 0);
      h.clock.value = _durationClock(h);
      expect(await h.run.skipQuestion(), RankedSkipResult.finished);
      expect(h.runState.phase, RankedRunPhase.result);
    });

    test('answer near duration schedules no next question', () async {
      final h = await _ready();
      _wireHappyTickets(h);
      await h.run.prepare();
      final anchor = h.runState.anchor!;
      h.api.submitResultHandler = (_, _) async =>
          _settled(score: 0, qso: 0, normalized: 0);
      h.clock.value = anchor.localAnchorMs + kDurationMs - 1;
      expect(
        await h.run.submitAnswer('JA1ABC', '1'),
        RankedAnswerResult.recorded,
      );
      expect(h.runState.question, isNull);
      expect(h.scheduler.tasks, hasLength(1));
      h.clock.value = _durationClock(h);
      await h.run.handleTick();
      expect(h.runState.phase, RankedRunPhase.result);
    });

    test(
      'scheduled next serve skips when the clock reached duration',
      () async {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        final anchor = h.runState.anchor!;
        final item = h.runState.currentItem!;
        h.clock.value = anchor.localAnchorMs + 700 + item.minAnswerMs;
        expect(
          await h.run.submitAnswer('JA1ABC', '1'),
          RankedAnswerResult.recorded,
        );
        final nextTask = h.scheduler.tasks.last;
        h.clock.value = _durationClock(h);
        h.api.submitResultHandler = (_, _) async =>
            _settled(score: 0, qso: 0, normalized: 0);
        await nextTask.callback();
        expect(h.runState.question, isNull);
        expect(h.runState.servedCount, 1);
        await h.run.handleTick();
        expect(h.runState.phase, RankedRunPhase.result);
      },
    );

    test('handleTick is a no-op outside running or without anchor', () async {
      final h = await _ready();
      await h.run.handleTick();
      expect(h.runState.phase, RankedRunPhase.idle);
      h.run.runState = const RankedRunState(
        phase: RankedRunPhase.running,
        session: RankedRunSession(),
        progress: RankedRunProgress(),
        outcome: RankedRunOutcome(),
      );
      await h.run.handleTick();
      expect(h.runState.phase, RankedRunPhase.running);
    });

    test('finish timer fires the submission flow', () async {
      final h = await _ready();
      _wireHappyTickets(h);
      await h.run.prepare();
      final finishTask = h.scheduler.tasks.single;
      h.api.submitResultHandler = (_, _) async => _settled();
      h.clock.value = _durationClock(h);
      await finishTask.callback();
      expect(h.runState.phase, RankedRunPhase.result);
      expect(h.sink.reviews, hasLength(1));
    });

    test('audio playback and stop errors are ignored', () async {
      final h = await _ready();
      h.audio.throwOnPlay = true;
      h.audio.throwOnStop = true;
      _wireHappyTickets(h);
      await h.run.prepare();
      expect(h.runState.phase, RankedRunPhase.running);
      h.api.submitResultHandler = (_, _) async => _settled();
      h.clock.value = _durationClock(h);
      await h.run.handleTick();
      expect(h.runState.phase, RankedRunPhase.result);
      expect(h.audio.stopCalls, 1);
    });

    test('abandon invalid state, failure, success and stale timer', () async {
      final h = await _ready();
      expect(await h.run.abandon(), isFalse);
      expect(h.runState.phase, RankedRunPhase.idle);
      expect(h.runState.failure?.client, LeaderboardClientFailure.invalidState);
      expect(h.api.abandonCalls, isEmpty);

      _wireHappyTickets(h);
      await h.run.prepare();
      final anchor = h.runState.anchor!;
      final item = h.runState.currentItem!;
      h.clock.value = anchor.localAnchorMs + 700 + item.minAnswerMs;
      await h.run.submitAnswer('JA1ABC', '1');
      final staleTask = h.scheduler.tasks.last;
      h.api.abandonTicketHandler = (_, _, _) async =>
          throw const LeaderboardApiFailure(statusCode: 503, code: 'down');
      expect(await h.run.abandon(), isFalse);
      expect(h.runState.phase, RankedRunPhase.running);
      expect(h.runState.failure?.code, 'down');

      h.audio.throwOnStop = true;
      h.api.abandonTicketHandler = (ticketId, reason, precheckReason) async =>
          AbandonTicketResult(
            ticketId: ticketId,
            status: 'consumed',
            consumedReason: 'abandoned',
            statusCode: 200,
          );
      expect(await h.run.abandon(), isTrue);
      expect(h.runState.phase, RankedRunPhase.abandoned);
      expect(h.runState.answerCount, 0);
      expect(h.runState.question, isNull);
      expect(await h.journal.load(h.runState.runId!), isNull);
      expect(await h.pendingStore.readPendingRunId(), isNull);
      expect(await h.pendingStore.readIssueAttemptId(), isNull);
      await staleTask.callback();
      expect(h.runState.phase, RankedRunPhase.abandoned);
    });

    test('disposed controller ignores scheduled callbacks', () async {
      final h = await createHarness();
      seedNativeCredentials(h.store);
      configureHappyMe(h.api);
      _wireHappyTickets(h);
      await h.run.prepare();
      final finishTask = h.scheduler.tasks.single;
      h.container.dispose();
      await finishTask.callback();
      expect(h.audio.stopCalls, 0);
      expect(h.sink.reviews, isEmpty);
      await h.database.close();
    });
  });

  group('submission results', () {
    test(
      '200 settled saves one review, verifies payload and mismatch',
      () async {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        final anchor = h.runState.anchor!;
        final item = h.runState.currentItem!;
        h.clock.value = anchor.localAnchorMs + 700 + item.minAnswerMs;
        await h.run.submitAnswer('JA1ABC', '001');
        h.api.submitResultHandler = (_, _) async => _settled();
        await h.scheduler.fireLast();
        final nextServedTask = h.scheduler.tasks.single;
        expect(nextServedTask.delay.inMilliseconds, greaterThan(0));
        h.api.submitResultHandler = (_, _) async => _settled();
        h.clock.value = _durationClock(h);
        await h.run.handleTick();
        expect(h.runState.phase, RankedRunPhase.result);
        expect(h.runState.result?.verifiedScore, 12);
        expect(h.runState.previewMismatch, isTrue);
        expect(h.runState.failure, isNull);
        expect(h.sink.reviews, hasLength(1));
        final review = h.sink.reviews.single;
        expect(review.ranked?.verifiedScore, 12);
        expect(review.ranked?.verifiedQsoCount, 2);
        expect(review.ranked?.packHash, h.runState.ticket!.packHash);
        expect(review.metadata.runId, h.runState.ticket!.runId);
        expect(review.endReason, 'ranked');
        expect(review.metadata.generationProfile, 'ranked');
        expect(h.api.submissions.single.answers.single.callsign, 'JA1ABC');
        expect(h.api.submissions.single.served.map((event) => event.ordinal), [
          0,
          1,
        ]);
        expect(await h.journal.load(h.runState.runId!), isNull);
        expect(await h.pendingStore.readPendingRunId(), isNull);
        expect(h.audio.stopCalls, 1);

        h.api.getResultHandler = (_) async => testRunResult();
        await h.run.queryResult();
        expect(h.runState.phase, RankedRunPhase.result);
        expect(h.sink.reviews, hasLength(1));
      },
    );

    test('200 rejected verdict maps to rejected without a review', () async {
      final h = await _ready();
      _wireHappyTickets(h);
      await h.run.prepare();
      await _finishWith(
        h,
        (_, _) async =>
            _settled(status: 'rejected', rejectReason: 'timeline_invalid'),
      );
      expect(h.runState.phase, RankedRunPhase.rejected);
      expect(h.runState.rejectReason, 'timeline_invalid');
      expect(h.runState.result?.isRejected, isTrue);
      expect(h.sink.reviews, isEmpty);
      expect(await h.pendingStore.readPendingRunId(), isNull);
    });

    test(
      'settled result without scores yields zero mismatch and zeros',
      () async {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        final nameless = LeaderboardRunResult.fromJson(<String, Object?>{
          'runId': 'run_0123456789abcdef0123456789abcdef',
          'state': 'settled',
          'initialStatus': 'verified',
          'status': 'verified',
        });
        await _finishWith(
          h,
          (_, _) async => LeaderboardSubmitResult(
            outcome: LeaderboardSubmitOutcome.settled,
            settled: LeaderboardSettledAck(
              runResult: nameless,
              duplicate: false,
            ),
          ),
        );
        expect(h.runState.phase, RankedRunPhase.result);
        expect(h.runState.previewMismatch, isFalse);
        expect(h.sink.reviews.single.ranked?.verifiedScore, 0);
        expect(h.sink.reviews.single.ranked?.normalizedScore, 0);
        expect(h.runState.result?.initialStatus, 'verified');
      },
    );

    test('review sink failure does not change the verdict', () async {
      final h = await _ready();
      _wireHappyTickets(h);
      await h.run.prepare();
      h.sink.throwOnSave = true;
      await _finishWith(h, (_, _) async => _settled());
      expect(h.runState.phase, RankedRunPhase.result);
      expect(h.sink.reviews, isEmpty);
    });

    test('202 pending polls by Retry-After and clears once settled', () async {
      final h = await _ready();
      _wireHappyTickets(h);
      await h.run.prepare();
      await _finishWith(
        h,
        (_, _) async => const LeaderboardSubmitResult(
          outcome: LeaderboardSubmitOutcome.pending,
          retryAfterSeconds: -1,
        ),
      );
      expect(h.runState.phase, RankedRunPhase.pending);
      expect(h.runState.result?.state, LeaderboardRunState.pending);
      expect(h.runState.result?.retryAfterSeconds, -1);
      expect(await h.pendingStore.readPendingRunId(), isNotNull);
      expect(h.scheduler.tasks.single.delay, Duration.zero);

      h.api.getResultHandler = (_) async =>
          testRunResult(state: 'pending', retryAfter: 3);
      await h.scheduler.fireLast();
      expect(h.runState.phase, RankedRunPhase.pending);
      expect(h.runState.result?.retryAfterSeconds, 3);
      expect(h.scheduler.tasks.single.delay, const Duration(seconds: 3));

      h.api.getResultHandler = (_) async => testRunResult();
      await h.scheduler.fireLast();
      expect(h.runState.phase, RankedRunPhase.result);
      expect(h.sink.reviews, hasLength(1));
      expect(await h.pendingStore.readPendingRunId(), isNull);
    });

    test('poll failure keeps pending state with the query error', () async {
      final h = await _ready();
      _wireHappyTickets(h);
      await h.run.prepare();
      await _finishWith(
        h,
        (_, _) async => const LeaderboardSubmitResult(
          outcome: LeaderboardSubmitOutcome.pending,
          retryAfterSeconds: 5,
        ),
      );
      h.api.getResultHandler = (_) async => throw const LeaderboardApiFailure(
        statusCode: 401,
        code: 'unauthorized',
      );
      await h.scheduler.fireLast();
      expect(h.runState.phase, RankedRunPhase.pending);
      expect(h.runState.failure?.code, 'unauthorized');
      expect(h.runState.result?.state, LeaderboardRunState.pending);
    });

    test(
      'poll returning open becomes unknown; voided becomes failed',
      () async {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        await _finishWith(
          h,
          (_, _) async => const LeaderboardSubmitResult(
            outcome: LeaderboardSubmitOutcome.pending,
            retryAfterSeconds: 5,
          ),
        );
        h.api.getResultHandler = (_) async =>
            testRunResult(state: 'open', retryAfter: 5);
        await h.scheduler.fireLast();
        expect(h.runState.phase, RankedRunPhase.unknown);
        expect(h.runState.result?.state, LeaderboardRunState.open);

        final h2 = await _ready();
        _wireHappyTickets(h2);
        await h2.run.prepare();
        await _finishWith(
          h2,
          (_, _) async => const LeaderboardSubmitResult(
            outcome: LeaderboardSubmitOutcome.pending,
            retryAfterSeconds: 5,
          ),
        );
        h2.api.getResultHandler = (_) async => testRunResult(state: 'voided');
        await h2.scheduler.fireLast();
        expect(h2.runState.phase, RankedRunPhase.failed);
        expect(h2.runState.failure?.client, LeaderboardClientFailure.runVoided);
        expect(await h2.pendingStore.readPendingRunId(), isNull);
      },
    );

    test('error matrix terminal and malformed responses', () async {
      final cases = <(LeaderboardApiFailure, RankedRunPhase, bool, bool)>[
        (
          const LeaderboardApiFailure(
            statusCode: 400,
            code: 'malformed_payload',
          ),
          RankedRunPhase.failed,
          true,
          false,
        ),
        (
          const LeaderboardApiFailure(
            statusCode: 413,
            code: 'payload_too_large',
          ),
          RankedRunPhase.failed,
          true,
          false,
        ),
        (
          const LeaderboardApiFailure(statusCode: 403, code: 'forbidden'),
          RankedRunPhase.failed,
          true,
          true,
        ),
        (
          const LeaderboardApiFailure(statusCode: 404, code: 'not_found'),
          RankedRunPhase.failed,
          true,
          true,
        ),
        (
          const LeaderboardApiFailure(statusCode: 428, code: 'ticket_expired'),
          RankedRunPhase.expired,
          true,
          true,
        ),
        (
          const LeaderboardApiFailure(statusCode: 418, code: 'teapot'),
          RankedRunPhase.failed,
          true,
          true,
        ),
      ];
      for (final entry in cases) {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        final runId = h.runState.runId!;
        await _finishWith(h, (_, _) async => throw entry.$1);
        expect(h.runState.phase, entry.$2);
        expect(h.runState.failure?.code, entry.$1.code);
        expect(await h.journal.load(runId), entry.$3 ? isNull : isNotNull);
        expect(
          await h.pendingStore.readPendingRunId(),
          entry.$4 ? isNull : runId,
        );
        expect(h.scheduler.tasks, isEmpty);
      }
    });

    test(
      '401 stops submission and allows a manual retry within deadline',
      () async {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        final runId = h.runState.runId!;
        await _finishWith(
          h,
          (_, _) async => throw const LeaderboardApiFailure(
            statusCode: 401,
            code: 'unauthorized',
          ),
        );
        expect(h.runState.phase, RankedRunPhase.failed);
        expect(h.runState.failure?.code, 'unauthorized');
        expect(await h.journal.load(runId), isNotNull);
        expect(await h.pendingStore.readPendingRunId(), runId);
        expect(h.scheduler.tasks, isEmpty);

        h.api.submitResultHandler = (_, _) async => _settled();
        expect(await h.run.retrySubmit(), isTrue);
        expect(h.runState.phase, RankedRunPhase.result);
        expect(h.api.submissions, hasLength(2));
        expect(
          jsonEncode(h.api.submissions[0].toPayloadMap()),
          jsonEncode(h.api.submissions[1].toPayloadMap()),
        );
        expect(h.sink.reviews, hasLength(1));
      },
    );

    test('422 rejections are typed and terminal', () async {
      final cases = <(LeaderboardRejection, String)>[
        (
          const LeaderboardRejection(
            code: 'semantic_rejection',
            rejectReason: 'timeline_invalid',
          ),
          'timeline_invalid',
        ),
        (const LeaderboardRejection(code: 'malformed_attempts_exceeded'), ''),
      ];
      for (final entry in cases) {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        final runId = h.runState.runId!;
        await _finishWith(
          h,
          (_, _) async => LeaderboardSubmitResult(
            outcome: LeaderboardSubmitOutcome.rejected,
            rejected: entry.$1,
          ),
        );
        expect(h.runState.phase, RankedRunPhase.rejected);
        expect(h.runState.rejectReason, entry.$2.isEmpty ? isNull : entry.$2);
        expect(
          h.runState.failure?.client,
          LeaderboardClientFailure.submissionRejected,
        );
        expect(h.runState.failure?.detail, entry.$1.code);
        expect(await h.journal.load(runId), isNull);
        expect(await h.pendingStore.readPendingRunId(), isNull);
        expect(await h.run.retrySubmit(), isFalse);
      }
    });

    test(
      '429 never retries automatically and supports manual resend',
      () async {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        await _finishWith(
          h,
          (_, _) async => throw const LeaderboardApiFailure(
            statusCode: 429,
            code: 'rate_limited',
            details: LeaderboardApiFailureDetails(retryAfterSeconds: 9),
          ),
        );
        expect(h.runState.phase, RankedRunPhase.failed);
        expect(h.runState.retryAfterSeconds, 9);
        expect(h.scheduler.tasks, isEmpty);
        expect(h.api.submissions, hasLength(1));

        h.api.submitResultHandler = (_, _) async => _settled();
        expect(await h.run.retrySubmit(), isTrue);
        expect(h.runState.phase, RankedRunPhase.result);
        expect(h.api.submissions, hasLength(2));

        final h2 = await _ready();
        _wireHappyTickets(h2);
        await h2.run.prepare();
        await _finishWith(
          h2,
          (_, _) async => throw const LeaderboardApiFailure(
            statusCode: 429,
            code: 'rate_limited',
          ),
        );
        h2.clock.value = h2.runState.deadlineMonoMs! + 1;
        expect(await h2.run.retrySubmit(), isFalse);
        expect(h2.api.submissions, hasLength(1));
        final state = h2.runState;
        h2.run.runState = RankedRunState(
          phase: RankedRunPhase.running,
          session: state.session,
          progress: state.progress,
          outcome: state.outcome,
        );
        expect(await h2.run.retrySubmit(), isFalse);
      },
    );

    test(
      '409 queries result: abandoned, settled, conflict stop and query failure',
      () async {
        final abandoned = await _ready();
        _wireHappyTickets(abandoned);
        await abandoned.run.prepare();
        abandoned.api.getResultHandler = (_) async =>
            testRunResult(state: 'abandoned');
        await _finishWith(
          abandoned,
          (_, _) async => throw const LeaderboardApiFailure(
            statusCode: 409,
            code: 'run_payload_conflict',
          ),
        );
        expect(abandoned.runState.phase, RankedRunPhase.abandoned);
        expect(abandoned.api.queriedRunIds, hasLength(1));
        expect(await abandoned.pendingStore.readPendingRunId(), isNull);
        expect(await abandoned.journal.load(abandoned.runState.runId!), isNull);

        final settled = await _ready();
        _wireHappyTickets(settled);
        await settled.run.prepare();
        settled.api.getResultHandler = (_) async => testRunResult();
        await _finishWith(
          settled,
          (_, _) async => throw const LeaderboardApiFailure(
            statusCode: 409,
            code: 'run_mismatch',
          ),
        );
        expect(settled.runState.phase, RankedRunPhase.result);
        expect(settled.sink.reviews, hasLength(1));

        final open = await _ready();
        _wireHappyTickets(open);
        await open.run.prepare();
        final openRunId = open.runState.runId!;
        open.api.getResultHandler = (_) async =>
            testRunResult(state: 'open', retryAfter: 5);
        await _finishWith(
          open,
          (_, _) async => throw const LeaderboardApiFailure(
            statusCode: 409,
            code: 'run_payload_conflict',
          ),
        );
        expect(open.runState.phase, RankedRunPhase.failed);
        expect(open.runState.failure?.code, 'run_payload_conflict');
        expect(open.runState.result?.state, LeaderboardRunState.open);
        expect(await open.pendingStore.readPendingRunId(), openRunId);
        expect(await open.journal.load(openRunId), isNull);

        final queryFail = await _ready();
        _wireHappyTickets(queryFail);
        await queryFail.run.prepare();
        queryFail.api.getResultHandler = (_) async =>
            throw const LeaderboardApiFailure(
              statusCode: 401,
              code: 'unauthorized',
            );
        await _finishWith(
          queryFail,
          (_, _) async => throw const LeaderboardApiFailure(
            statusCode: 409,
            code: 'run_mismatch',
          ),
        );
        expect(queryFail.runState.phase, RankedRunPhase.failed);
        expect(queryFail.runState.failure?.code, 'run_mismatch');
      },
    );

    test(
      '503/network recovers via query then resends same payload with backoff',
      () async {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        var submitCount = 0;
        h.api.getResultHandler = (_) async =>
            testRunResult(state: 'open', retryAfter: 5);
        h.api.submitResultHandler = (_, _) async {
          submitCount++;
          if (submitCount == 1) {
            throw const LeaderboardApiFailure(
              statusCode: 503,
              code: 'outcome_unknown',
            );
          }
          return _settled();
        };
        h.clock.value = _durationClock(h);
        await h.run.handleTick();
        expect(h.api.queriedRunIds, hasLength(1));
        expect(h.runState.phase, RankedRunPhase.submitting);
        expect(h.runState.result?.state, LeaderboardRunState.open);
        expect(
          h.scheduler.tasks.single.delay,
          const Duration(milliseconds: 10),
        );
        await h.scheduler.fireLast();
        expect(h.runState.phase, RankedRunPhase.result);
        expect(h.api.submissions, hasLength(2));
        expect(
          jsonEncode(h.api.submissions[0].toPayloadMap()),
          jsonEncode(h.api.submissions[1].toPayloadMap()),
        );
        expect(h.sink.reviews, hasLength(1));
      },
    );

    test('503 retry exhaustion or deadline stops writing as unknown', () async {
      final h = await _ready();
      _wireHappyTickets(h);
      await h.run.prepare();
      h.api.getResultHandler = (_) async =>
          testRunResult(state: 'open', retryAfter: 5);
      h.api.submitResultHandler = (_, _) async =>
          throw LeaderboardApiFailure.transport(
            LeaderboardTransportFailure.timeout,
          );
      h.clock.value = _durationClock(h);
      await h.run.handleTick();
      expect(h.scheduler.tasks, hasLength(1));
      await h.scheduler.fireLast();
      expect(h.runState.phase, RankedRunPhase.unknown);
      expect(h.runState.failure?.code, 'timeout');
      expect(h.runState.result?.state, LeaderboardRunState.open);
      expect(h.api.submissions, hasLength(2));
      expect(h.scheduler.tasks, isEmpty);
      expect(await h.pendingStore.readPendingRunId(), isNotNull);
      expect(await h.journal.load(h.runState.runId!), isNull);
      expect(await h.run.retrySubmit(), isFalse);

      final late = await _ready();
      _wireHappyTickets(late);
      await late.run.prepare();
      late.api.getResultHandler = (_) async =>
          testRunResult(state: 'open', retryAfter: 5);
      late.api.submitResultHandler = (_, _) async =>
          throw LeaderboardApiFailure.transport(
            LeaderboardTransportFailure.offline,
          );
      late.clock.value = late.runState.deadlineMonoMs! + 1;
      await late.run.handleTick();
      expect(late.runState.phase, RankedRunPhase.unknown);
      expect(late.scheduler.tasks, isEmpty);
      expect(late.api.submissions, hasLength(1));
    });

    test(
      '503 recovery result query failure keeps unknown with error',
      () async {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        h.api.getResultHandler = (_) async => throw const LeaderboardApiFailure(
          statusCode: 401,
          code: 'unauthorized',
        );
        await _finishWith(
          h,
          (_, _) async => throw LeaderboardApiFailure.transport(
            LeaderboardTransportFailure.offline,
          ),
        );
        expect(h.runState.phase, RankedRunPhase.unknown);
        expect(h.runState.failure?.code, 'unauthorized');
        expect(h.scheduler.tasks, isEmpty);
      },
    );

    test(
      '503 recovery handles pending, expired and rejected query states',
      () async {
        final pending = await _ready();
        _wireHappyTickets(pending);
        await pending.run.prepare();
        pending.api.getResultHandler = (_) async =>
            testRunResult(state: 'pending', retryAfter: 4);
        await _finishWith(
          pending,
          (_, _) async => throw const LeaderboardApiFailure(
            statusCode: 503,
            code: 'outcome_unknown',
          ),
        );
        expect(pending.runState.phase, RankedRunPhase.pending);
        expect(
          pending.scheduler.tasks.single.delay,
          const Duration(seconds: 4),
        );

        final expired = await _ready();
        _wireHappyTickets(expired);
        await expired.run.prepare();
        expired.api.getResultHandler = (_) async =>
            testRunResult(state: 'expired');
        await _finishWith(
          expired,
          (_, _) async => throw const LeaderboardApiFailure(
            statusCode: 503,
            code: 'outcome_unknown',
          ),
        );
        expect(expired.runState.phase, RankedRunPhase.expired);
        expect(await expired.pendingStore.readPendingRunId(), isNull);

        final rejected = await _ready();
        _wireHappyTickets(rejected);
        await rejected.run.prepare();
        rejected.api.getResultHandler = (_) async =>
            testRunResult(status: 'rejected', rejectReason: 'event_invalid');
        await _finishWith(
          rejected,
          (_, _) async => throw const LeaderboardApiFailure(
            statusCode: 503,
            code: 'outcome_unknown',
          ),
        );
        expect(rejected.runState.phase, RankedRunPhase.rejected);
        expect(rejected.runState.rejectReason, 'event_invalid');
      },
    );

    test(
      'in-flight submit is single-flight and manual retry returns false',
      () async {
        final h = await _ready();
        _wireHappyTickets(h);
        await h.run.prepare();
        await _finishWith(
          h,
          (_, _) async => throw const LeaderboardApiFailure(
            statusCode: 429,
            code: 'rate_limited',
          ),
        );
        final completer = Completer<LeaderboardSubmitResult>();
        h.api.submitResultHandler = (_, _) => completer.future;
        final firstRetry = h.run.retrySubmit();
        await Future<void>.delayed(Duration.zero);
        final snapshot = h.runState;
        h.run.runState = RankedRunState(
          phase: RankedRunPhase.failed,
          session: snapshot.session,
          progress: snapshot.progress,
          outcome: snapshot.outcome,
        );
        expect(await h.run.retrySubmit(), isFalse);
        expect(h.api.submissions, hasLength(2));
        completer.complete(_settled());
        expect(await firstRetry, isTrue);
        expect(h.runState.phase, RankedRunPhase.result);
        expect(h.api.submissions, hasLength(2));
      },
    );
  });

  group('query and review', () {
    test('query guards and interrupted open query', () async {
      final h = await _ready();
      await h.run.queryResult();
      expect(h.api.queriedRunIds, isEmpty);

      _wireHappyTickets(h);
      await h.run.prepare();
      await h.run.queryResult();
      expect(h.api.queriedRunIds, isEmpty);
      expect(h.runState.phase, RankedRunPhase.running);

      h.run.runState = const RankedRunState(
        phase: RankedRunPhase.unknown,
        session: RankedRunSession(),
        progress: RankedRunProgress(),
        outcome: RankedRunOutcome(),
      );
      await h.run.queryResult();
      expect(h.api.queriedRunIds, isEmpty);

      final interrupted = await _ready();
      final pack = testPack();
      interrupted.api.getMeHandler = () async => testMe(
        currentTicket: testTicketJson(
          pack,
          overrides: <String, Object?>{
            'status': 'open',
            'startedAt': testStartedAt,
          },
        ),
      );
      await interrupted.run.prepare();
      expect(interrupted.runState.phase, RankedRunPhase.interrupted);
      interrupted.api.getResultHandler = (_) async =>
          testRunResult(state: 'open', retryAfter: 5);
      await interrupted.run.queryResult();
      expect(interrupted.runState.phase, RankedRunPhase.interrupted);
      expect(interrupted.runState.result?.state, LeaderboardRunState.open);
    });

    test('query failure preserves the previous result', () async {
      final h = await _ready();
      await h.pendingStore.writePendingRunId('run_pending');
      await h.run.prepare();
      h.api.getResultHandler = (_) async =>
          throw const LeaderboardApiFailure(statusCode: 503, code: 'down');
      await h.run.queryResult();
      expect(h.runState.phase, RankedRunPhase.unknown);
      expect(h.runState.failure?.code, 'down');
      expect(h.runState.result?.runId, 'run_pending');
    });

    test('query rejected settled result maps to rejected', () async {
      final h = await _ready();
      await h.pendingStore.writePendingRunId('run_pending');
      await h.run.prepare();
      h.api.getResultHandler = (_) async => testRunResult(
        runId: 'run_pending',
        status: 'rejected',
        rejectReason: 'pack_hash_mismatch',
      );
      await h.run.queryResult();
      expect(h.runState.phase, RankedRunPhase.rejected);
      expect(h.runState.rejectReason, 'pack_hash_mismatch');
      expect(h.sink.reviews, isEmpty);
      expect(await h.pendingStore.readPendingRunId(), isNull);
    });
  });
}
