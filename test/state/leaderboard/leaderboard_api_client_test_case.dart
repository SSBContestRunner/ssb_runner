import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_api_client.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_endpoint.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';

import 'leaderboard_test_support.dart';

class ApiFixture {
  new(this.transport, this.clock, this.client);

  final FakeTransport transport;
  final FakeMonotonicClock clock;
  final LeaderboardApiClient client;
}

ApiFixture buildFixture({
  LeaderboardAuthMode mode = LeaderboardAuthMode.nativeBearer,
  String? token = 'secret-token',
  Future<LeaderboardHttpResponse> Function(LeaderboardHttpRequest request)?
  handler,
}) {
  final transport = FakeTransport(handler);
  final clock = FakeMonotonicClock(100);
  final endpoint = mode == LeaderboardAuthMode.webCookie
      ? LeaderboardEndpoint.web()
      : LeaderboardEndpoint(
          apiBase: Uri.parse('https://api.example.test/api/lb/v1/'),
          entryBase: Uri.parse('https://entry.example.test/api/lb/v1/'),
          authMode: LeaderboardAuthMode.nativeBearer,
        );
  final client = LeaderboardApiClient(
    http: transport,
    endpoint: endpoint,
    tokenProvider: () async => token,
    monotonicClock: clock,
  );
  return ApiFixture(transport, clock, client);
}

Map<String, Object?> _startJson() => <String, Object?>{
  'ticketId': 'tkt_0123456789abcdef0123456789abcdef',
  'runId': 'run_0123456789abcdef0123456789abcdef',
  'startedAt': 1000,
  'serverNow': 1200,
  'expiresAt': 2000,
};

Map<String, Object?> _settledJson({bool duplicate = false}) =>
    <String, Object?>{
      'runId': 'run_0123456789abcdef0123456789abcdef',
      'initialStatus': 'verified',
      'status': 'verified',
      'reviewReason': null,
      'verifiedScore': 12,
      'verifiedQsoCount': 2,
      'normalizedScore': 0.14,
      'rejectReason': null,
      'duplicate': duplicate,
    };

SubmissionPayload _payload() {
  return const SubmissionPayload(
    ticketId: 'tkt_0123456789abcdef0123456789abcdef',
    runId: 'run_0123456789abcdef0123456789abcdef',
    packHash:
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    finishedAtMs: kDurationMs,
    served: <ServedEvent>[ServedEvent(ordinal: 0, atMs: 100)],
    answers: <AnswerEvent>[
      AnswerEvent(ordinal: 0, atMs: 500, callsign: 'JA1ABC', exchange: '001'),
    ],
  );
}

Future<LeaderboardApiFailure> _expectFailure(Future<Object?> future) async {
  try {
    await future;
  } on LeaderboardApiFailure catch (failure) {
    return failure;
  }
  fail('expected LeaderboardApiFailure');
}

void main() {
  group('request plumbing', () {
    test('native bearer call targets api base with bearer header', () async {
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(200, meJson()),
      );
      final me = await fixture.client.getMe();
      final request = fixture.transport.requests.single;
      expect(request.method, 'GET');
      expect(request.uri.host, 'api.example.test');
      expect(request.uri.path, '/api/lb/v1/me');
      expect(request.headers['authorization'], 'Bearer secret-token');
      expect(request.headers['accept'], 'application/json');
      expect(request.headers.containsKey('content-type'), isFalse);
      expect(request.body, isNull);
      expect(me.publicId, 'pb_0123456789abcdef0123456789abcdef');
      expect(me.quota.remaining, 3);
      expect(me.consentVersion, kConsentVersion);
    });

    test(
      'web cookie mode uses relative same-origin paths without auth',
      () async {
        final fixture = buildFixture(
          mode: LeaderboardAuthMode.webCookie,
          handler: (_) async => jsonResponse(200, meJson()),
        );
        await fixture.client.getMe();
        final request = fixture.transport.requests.single;
        expect(request.uri.scheme, isEmpty);
        expect(request.uri.host, isEmpty);
        expect(request.uri.path, '/api/lb/v1/me');
        expect(request.headers.containsKey('authorization'), isFalse);
      },
    );

    test('entry calls use the desktop entry host and no bearer', () async {
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(200, <String, Object?>{
          'challenge': 'tok',
          'expiresAt': 123,
          'difficultyBits': 4,
        }),
      );
      final challenge = await fixture.client.fetchChallenge(purpose: 'claim');
      final request = fixture.transport.requests.single;
      expect(request.uri.host, 'entry.example.test');
      expect(request.uri.path, '/api/lb/v1/players/challenge');
      expect(request.method, 'POST');
      expect(request.headers.containsKey('authorization'), isFalse);
      expect(
        request.headers['content-type'],
        'application/json; charset=utf-8',
      );
      expect(jsonDecode(utf8.decode(request.body!)), {'purpose': 'claim'});
      expect(challenge.challenge, 'tok');
      expect(challenge.expiresAt, 123);
      expect(challenge.difficultyBits, 4);
    });

    test('missing bearer token fails before the transport', () async {
      final fixture = buildFixture(
        token: null,
        handler: (_) async => jsonResponse(200, meJson()),
      );
      final failure = await _expectFailure(fixture.client.getMe());
      expect(failure.statusCode, 0);
      expect(failure.code, LeaderboardErrorCodes.missingCredential);
      expect(failure.isUnauthorized, isTrue);
      expect(fixture.transport.requests, isEmpty);
    });

    test('null endpoint fails closed before any HTTP request', () async {
      final transport = FakeTransport((_) async => jsonResponse(200, meJson()));
      var tokenCalls = 0;
      final client = LeaderboardApiClient(
        http: transport,
        endpoint: null,
        tokenProvider: () async {
          tokenCalls++;
          return 'secret-token';
        },
      );

      final failure = await _expectFailure(client.getMe());
      expect(failure.statusCode, 0);
      expect(failure.code, LeaderboardErrorCodes.endpointNotConfigured);
      expect(failure.isEndpointNotConfigured, isTrue);
      expect(failure.isTransport, isFalse);
      expect(transport.requests, isEmpty);
      expect(tokenCalls, 0);

      final boardFailure = await _expectFailure(
        client.fetchLeaderboard(
          LeaderboardBoardQuery(
            dimensions: defaultLeaderboardQueryDimensions(),
            windowKey: 'all',
          ),
        ),
      );
      expect(boardFailure.isEndpointNotConfigured, isTrue);
      expect(transport.requests, isEmpty);
    });

    test(
      'public leaderboard works without a token and sends query params',
      () async {
        final fixture = buildFixture(
          token: null,
          handler: (_) async => jsonResponse(
            200,
            boardPageJson(nextCursor: 'cursor-2', total: 42),
          ),
        );
        final page = await fixture.client.fetchLeaderboard(
          LeaderboardBoardQuery(
            dimensions: defaultLeaderboardDimensions(),
            windowKey: 'week:2026-W51',
            limit: 20,
            cursor: 'abc',
          ),
        );
        final request = fixture.transport.requests.single;
        expect(request.uri.host, 'api.example.test');
        expect(request.uri.path, '/api/lb/v1/leaderboards');
        expect(request.headers.containsKey('authorization'), isFalse);
        expect(request.uri.queryParameters, <String, String>{
          'contestId': kContestId,
          'modeId': kModeId,
          'difficultyId': kDifficultyId,
          'durationBucket': '1800s',
          'rulesetVersion': '$kRulesetVersion',
          'contentVersion': kContentVersion,
          'generatorVersion': '$kGeneratorVersion',
          'seedPoolVersion': '$kSeedPoolVersion',
          'window': 'week:2026-W51',
          'limit': '20',
          'cursor': 'abc',
        });
        expect(page.total, 42);
        expect(page.nextCursor, 'cursor-2');
        expect(page.entries.single.rank, 1);
        expect(page.entries.single.boardScore, 10);
        expect(page.entries.single.displayName, 'BI1QJQ');
      },
    );

    test('my rank requires bearer and parses nullable fields', () async {
      final fixture = buildFixture(
        handler: (_) async =>
            jsonResponse(200, mineJson(ranked: false, rank: null)),
      );
      final mine = await fixture.client.fetchMyRank(
        LeaderboardBoardQuery(
          dimensions: defaultLeaderboardQueryDimensions(),
          windowKey: 'all',
        ),
      );
      final request = fixture.transport.requests.single;
      expect(request.uri.path, '/api/lb/v1/leaderboards/mine');
      expect(request.headers['authorization'], 'Bearer secret-token');
      expect(request.uri.queryParameters['limit'], '50');
      expect(request.uri.queryParameters.containsKey('cursor'), isFalse);
      expect(mine.ranked, isFalse);
      expect(mine.rank, isNull);
      expect(mine.boardScore, isNull);
      expect(mine.runCount, 1);
    });

    test('default board dimensions are constant Protocol v1 values', () {
      final fixture = buildFixture();
      final dims = fixture.client.fetchBoardDimensions();
      expect(dims.contestId, kContestId);
      expect(dims.modeId, kModeId);
      expect(dims.difficultyId, kDifficultyId);
      expect(dims.durationBucket, '1800s');
      expect(dims.rulesetVersion, kRulesetVersion);
      expect(dims.contentVersion, kContentVersion);
      expect(dims.generatorVersion, kGeneratorVersion);
      expect(dims.seedPoolVersion, kSeedPoolVersion);
      expect(dims.toQueryParameters().length, 8);
    });

    test('transport exceptions map to a typed failure', () async {
      final fixture = buildFixture(
        handler: (_) async => throw const LeaderboardTransportException(
          LeaderboardTransportFailure.timeout,
        ),
      );
      final failure = await _expectFailure(fixture.client.getMe());
      expect(failure.statusCode, 0);
      expect(failure.code, 'timeout');
      expect(failure.transportFailure, LeaderboardTransportFailure.timeout);
      expect(failure.isTransport, isTrue);
      expect(failure.toString(), 'LeaderboardApiFailure(0, timeout)');
      expect(failure.toString().contains('secret-token'), isFalse);
    });
  });

  group('account endpoints', () {
    test('register sends canonical body and parses optional token', () async {
      final fixture = buildFixture(
        mode: LeaderboardAuthMode.webCookie,
        handler: (_) async => jsonResponse(201, <String, Object?>{
          'playerId': 'pl_1',
          'publicId': 'pb_1',
          'recoveryCode': 'code-1',
        }),
      );
      final result = await fixture.client.register(
        const LeaderboardRegisterRequest(
          callsign: 'BI1QJQ',
          challenge: 'ch',
          powNonce: '7',
          options: LeaderboardRegisterOptions(
            purpose: 'claim',
            turnstileToken: 'ts',
          ),
        ),
      );
      final request = fixture.transport.requests.single;
      expect(request.uri.path, '/api/lb/v1/players');
      expect(jsonDecode(utf8.decode(request.body!)), {
        'callsign': 'BI1QJQ',
        'challenge': 'ch',
        'powNonce': '7',
        'purpose': 'claim',
        'turnstileToken': 'ts',
      });
      expect(result.playerId, 'pl_1');
      expect(result.publicId, 'pb_1');
      expect(result.recoveryCode, 'code-1');
      expect(result.token, isNull);
    });

    test('register without turnstile omits the field', () async {
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(201, <String, Object?>{
          'playerId': 'pl_1',
          'publicId': 'pb_1',
          'recoveryCode': 'code-1',
          'token': 'tok',
        }),
      );
      final result = await fixture.client.register(
        const LeaderboardRegisterRequest(
          callsign: 'BI1QJQ',
          challenge: 'ch',
          powNonce: '0',
        ),
      );
      final body = jsonDecode(
        utf8.decode(fixture.transport.requests.single.body!),
      ) as Map<String, Object?>;
      expect(body.containsKey('turnstileToken'), isFalse);
      expect(body['purpose'], 'standard');
      expect(result.token, 'tok');
    });

    test('recover posts playerId and recovery code to entry host', () async {
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(200, <String, Object?>{
          'playerId': 'pl_1',
          'publicId': 'pb_1',
          'recoveryCode': 'new-code',
        }),
      );
      final result = await fixture.client.recover(
        playerId: 'pl_1',
        recoveryCode: 'old-code',
      );
      final request = fixture.transport.requests.single;
      expect(request.uri.host, 'entry.example.test');
      expect(request.uri.path, '/api/lb/v1/me/token/recover');
      expect(request.headers.containsKey('authorization'), isFalse);
      expect(jsonDecode(utf8.decode(request.body!)), {
        'playerId': 'pl_1',
        'recoveryCode': 'old-code',
      });
      expect(result.recoveryCode, 'new-code');
    });

    test('getMe parses a nested currentTicket', () async {
      final pack = testPack();
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(
          200,
          meJson(
            consentVersion: null,
            consentedAt: null,
            hideCallsign: true,
            quotaUsed: 2,
            currentTicket: testTicketJson(
              pack,
              overrides: {'status': 'open', 'startedAt': null},
            ),
          ),
        ),
      );
      final me = await fixture.client.getMe();
      expect(me.consentVersion, isNull);
      expect(me.consentedAt, isNull);
      expect(me.hideCallsign, isTrue);
      expect(me.quota.used, 2);
      expect(me.quota.remaining, 1);
      expect(me.currentTicket, isNotNull);
      expect(
        me.currentTicket!.ticketId,
        'tkt_0123456789abcdef0123456789abcdef',
      );
      expect(me.currentTicket!.isOpen, isTrue);
      expect(me.currentTicket!.isStarted, isFalse);
      expect(me.toJson()['publicId'], me.publicId);
    });

    test('acceptConsent posts the version and parses the receipt', () async {
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(200, <String, Object?>{
          'consentVersion': kConsentVersion,
          'consentedAt': 99,
        }),
      );
      final consent = await fixture.client.acceptConsent(kConsentVersion);
      final request = fixture.transport.requests.single;
      expect(request.uri.path, '/api/lb/v1/me/consent');
      expect(jsonDecode(utf8.decode(request.body!)), {
        'consentVersion': kConsentVersion,
      });
      expect(consent.consentVersion, kConsentVersion);
      expect(consent.consentedAt, 99);
      expect(consent.toJson()['consentedAt'], 99);
    });
  });

  group('security endpoints', () {
    test('rotate, revoke and recovery code rotation', () async {
      final fixture = buildFixture(
        handler: (request) async {
          switch (request.uri.path) {
            case '/api/lb/v1/me/token/rotate':
              return jsonResponse(200, <String, Object?>{
                'token': 'new-token',
                'tokenExpiresAt': 500,
              });
            case '/api/lb/v1/me/token/revoke':
              return jsonResponse(200, <String, Object?>{'revoked': true});
            case '/api/lb/v1/me/recovery-code/rotate':
              return jsonResponse(200, <String, Object?>{
                'recoveryCode': 'code-2',
                'token': 'token-2',
                'tokenExpiresAt': 600,
              });
          }
          return jsonResponse(404, null);
        },
      );
      final refresh = await fixture.client.rotateToken();
      final revoke = await fixture.client.revokeToken();
      final rotation = await fixture.client.rotateRecoveryCode('code-1');
      expect(refresh.token, 'new-token');
      expect(refresh.tokenExpiresAt, 500);
      expect(revoke.revoked, isTrue);
      expect(rotation.recoveryCode, 'code-2');
      expect(rotation.token, 'token-2');
      expect(rotation.tokenExpiresAt, 600);
      expect(fixture.transport.requests[0].method, 'POST');
      expect(utf8.decode(fixture.transport.requests[0].body!), '{}');
      expect(jsonDecode(utf8.decode(fixture.transport.requests[2].body!)), {
        'recoveryCode': 'code-1',
      });
    });

    test('web rotation responses omit token', () async {
      final fixture = buildFixture(
        mode: LeaderboardAuthMode.webCookie,
        handler: (request) async {
          if (request.uri.path.endsWith('token/rotate')) {
            return jsonResponse(200, <String, Object?>{'tokenExpiresAt': 700});
          }
          return jsonResponse(200, <String, Object?>{
            'recoveryCode': 'code-2',
            'tokenExpiresAt': 800,
          });
        },
      );
      final refresh = await fixture.client.rotateToken();
      final rotation = await fixture.client.rotateRecoveryCode('c');
      expect(refresh.token, isNull);
      expect(refresh.tokenExpiresAt, 700);
      expect(rotation.token, isNull);
    });

    test('privacy, callsign change and claim', () async {
      final fixture = buildFixture(
        handler: (request) async {
          switch (request.uri.path) {
            case '/api/lb/v1/me/privacy':
              return jsonResponse(200, <String, Object?>{'hideCallsign': true});
            case '/api/lb/v1/me/callsign':
              return jsonResponse(200, meJson());
            case '/api/lb/v1/me/callsign/claim':
              return jsonResponse(201, <String, Object?>{
                'claimId': 'clm_1',
                'status': 'pending',
              });
          }
          return jsonResponse(404, null);
        },
      );
      final privacy = await fixture.client.updatePrivacy(
        hideCallsign: true,
        recoveryCode: 'code',
      );
      final me = await fixture.client.changeCallsign(
        callsign: 'JA1ABC',
        recoveryCode: 'code',
      );
      final claim = await fixture.client.submitClaim(
        callsign: 'JA1ABC',
        evidenceRef: 'ref',
      );
      expect(privacy.hideCallsign, isTrue);
      expect(me.publicId, 'pb_0123456789abcdef0123456789abcdef');
      expect(claim.claimId, 'clm_1');
      expect(claim.status, 'pending');
      expect(jsonDecode(utf8.decode(fixture.transport.requests[0].body!)), {
        'hideCallsign': true,
        'recoveryCode': 'code',
      });
      expect(jsonDecode(utf8.decode(fixture.transport.requests[1].body!)), {
        'callsign': 'JA1ABC',
        'recoveryCode': 'code',
      });
      expect(jsonDecode(utf8.decode(fixture.transport.requests[2].body!)), {
        'callsign': 'JA1ABC',
        'evidenceRef': 'ref',
      });
    });

    test('hide and unhide run use distinct paths with recovery code', () async {
      final fixture = buildFixture(
        handler: (request) async => jsonResponse(200, <String, Object?>{
          'runId': 'run_1',
          'visibility': request.uri.path.endsWith('/hide')
              ? 'hidden'
              : 'public',
        }),
      );
      final hidden = await fixture.client.hideRun('run_1', 'code');
      final shown = await fixture.client.unhideRun('run_1', 'code');
      expect(hidden.visibility, 'hidden');
      expect(shown.visibility, 'public');
      expect(
        fixture.transport.requests[0].uri.path,
        '/api/lb/v1/me/runs/run_1/hide',
      );
      expect(
        fixture.transport.requests[1].uri.path,
        '/api/lb/v1/me/runs/run_1/unhide',
      );
    });

    test('deleteMe and cancelDeletion with and without bearer', () async {
      final fixture = buildFixture(
        handler: (request) async {
          if (request.method == 'DELETE') {
            return jsonResponse(202, <String, Object?>{
              'status': 'pending_deletion',
              'purgeAfter': 1234,
            });
          }
          return jsonResponse(200, <String, Object?>{'status': 'active'});
        },
      );
      final deleted = await fixture.client.deleteMe('code');
      final authed = await fixture.client.cancelDeletion(recoveryCode: 'code');
      final unauthed = await fixture.client.cancelDeletion(
        recoveryCode: 'code',
        playerId: 'pl_1',
      );
      expect(deleted.status, 'pending_deletion');
      expect(deleted.purgeAfter, 1234);
      expect(authed.status, 'active');
      expect(unauthed.status, 'active');
      final deleteRequest = fixture.transport.requests[0];
      expect(deleteRequest.method, 'DELETE');
      expect(deleteRequest.uri.path, '/api/lb/v1/me');
      expect(jsonDecode(utf8.decode(deleteRequest.body!)), {
        'recoveryCode': 'code',
      });
      final authedRequest = fixture.transport.requests[1];
      expect(authedRequest.uri.host, 'api.example.test');
      expect(authedRequest.headers['authorization'], 'Bearer secret-token');
      expect(jsonDecode(utf8.decode(authedRequest.body!)), {
        'recoveryCode': 'code',
      });
      final unauthedRequest = fixture.transport.requests[2];
      expect(unauthedRequest.uri.host, 'entry.example.test');
      expect(unauthedRequest.headers.containsKey('authorization'), isFalse);
      expect(jsonDecode(utf8.decode(unauthedRequest.body!)), {
        'playerId': 'pl_1',
        'recoveryCode': 'code',
      });
    });
  });

  group('ticket endpoints', () {
    test('issueTicket posts the attempt id and parses the ticket', () async {
      final pack = testPack();
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(201, testTicketJson(pack)),
      );
      final ticket = await fixture.client.issueTicket(
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      );
      final request = fixture.transport.requests.single;
      expect(request.uri.path, '/api/lb/v1/tickets');
      expect(jsonDecode(utf8.decode(request.body!)), {
        'issueAttemptId': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      });
      expect(ticket.packHash, pack.packHash);
      expect(ticket.maxScore, pack.maxScore);
      expect(ticket.stationContinent, 'AS');
    });

    test('startTicket samples monotonic send and receive times', () async {
      late final ApiFixture fixture;
      fixture = buildFixture(
        handler: (_) async {
          fixture.clock.value = 175;
          return jsonResponse(200, _startJson());
        },
      );
      final result = await fixture.client.startTicket('tkt_1');
      final request = fixture.transport.requests.single;
      expect(jsonDecode(utf8.decode(request.body!)), <String, Object?>{});
      expect(result.ticketId, 'tkt_0123456789abcdef0123456789abcdef');
      expect(result.startedAt, 1000);
      expect(result.serverNow, 1200);
      expect(result.expiresAt, 2000);
      expect(result.timing.sentMonoMs, 100);
      expect(result.timing.receivedMonoMs, 175);
    });

    test('startTicket maps 410 to ticket_expired', () async {
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(410, <String, Object?>{
          'code': 'ticket_expired',
          'status': 410,
        }),
      );
      final failure = await _expectFailure(fixture.client.startTicket('tkt'));
      expect(failure.statusCode, 410);
      expect(failure.code, 'ticket_expired');
    });

    test('abandonTicket parses confirmed 200 and pending 202', () async {
      var status = 202;
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(status, <String, Object?>{
          'ticketId': 'tkt_1',
          'status': 'consumed',
          'consumedReason': 'abandoned',
        }),
      );
      final pending = await fixture.client.abandonTicket(
        'tkt_1',
        reason: 'precheck_fail',
        precheckReason: 'packHashMismatch',
      );
      final body = jsonDecode(
        utf8.decode(fixture.transport.requests.single.body!),
      ) as Map<String, Object?>;
      expect(body, {
        'reason': 'precheck_fail',
        'precheckReason': 'packHashMismatch',
      });
      expect(pending.isConfirmed, isFalse);
      expect(pending.statusCode, 202);
      status = 200;
      final confirmed = await fixture.client.abandonTicket('tkt_1');
      expect(confirmed.isConfirmed, isTrue);
      expect(confirmed.status, 'consumed');
      expect(confirmed.consumedReason, 'abandoned');
    });
  });

  group('submission and result endpoints', () {
    test('200 maps to settled with duplicate flag', () async {
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(200, _settledJson(duplicate: true)),
      );
      final result = await fixture.client.submitResult('run_1', _payload());
      expect(result.outcome, LeaderboardSubmitOutcome.settled);
      expect(result.settled!.duplicate, isTrue);
      expect(result.settled!.runResult.state, LeaderboardRunState.settled);
      expect(result.settled!.runResult.verifiedScore, 12);
      expect(result.settled!.runResult.normalizedScore, 0.14);
      expect(result.retryAfterSeconds, isNull);
    });

    test('202 maps to pending with body or header retryAfter', () async {
      var response = jsonResponse(202, <String, Object?>{
        'state': 'pending',
        'retryAfter': 12,
      });
      final fixture = buildFixture(handler: (_) async => response);
      final first = await fixture.client.submitResult('run_1', _payload());
      expect(first.outcome, LeaderboardSubmitOutcome.pending);
      expect(first.retryAfterSeconds, 12);
      response = jsonResponse(202, null, headers: const {'retry-after': '17'});
      final second = await fixture.client.submitResult('run_1', _payload());
      expect(second.retryAfterSeconds, 17);
      response = jsonResponse(202, <String, Object?>{'state': 'pending'});
      final third = await fixture.client.submitResult('run_1', _payload());
      expect(third.retryAfterSeconds, 30);
    });

    test('422 maps to typed rejection and malformed 422 is invalid', () async {
      var response = jsonResponse(422, <String, Object?>{
        'code': 'semantic_rejection',
        'rejectReason': 'timeline_invalid',
      });
      final fixture = buildFixture(handler: (_) async => response);
      final rejected = await fixture.client.submitResult('run_1', _payload());
      expect(rejected.outcome, LeaderboardSubmitOutcome.rejected);
      expect(rejected.rejected!.code, 'semantic_rejection');
      expect(rejected.rejected!.rejectReason, 'timeline_invalid');
      response = jsonResponse(422, <String, Object?>{
        'code': 'malformed_attempts_exceeded',
      });
      final malformed = await fixture.client.submitResult('run_1', _payload());
      expect(malformed.rejected!.code, 'malformed_attempts_exceeded');
      expect(malformed.rejected!.rejectReason, isNull);
      response = jsonResponse(422, <String, Object?>{'title': 'no code'});
      final failure = await _expectFailure(
        fixture.client.submitResult('run_1', _payload()),
      );
      expect(failure.code, LeaderboardErrorCodes.invalidResponse);
    });

    test('submit sends identical canonical bytes on every retry', () async {
      late final ApiFixture fixture;
      fixture = buildFixture(
        handler: (request) async {
          if (fixture.transport.requests.length == 1) {
            return jsonResponse(503, <String, Object?>{
              'code': 'not_committed',
            });
          }
          return jsonResponse(200, _settledJson());
        },
      );
      final payload = _payload();
      final firstFailure = await _expectFailure(
        fixture.client.submitResult('run_1', payload),
      );
      expect(firstFailure.statusCode, 503);
      expect(firstFailure.code, 'not_committed');
      await fixture.client.submitResult('run_1', payload);
      final bodies = fixture.transport.requests
          .map((request) => request.body!)
          .toList();
      expect(bodies, hasLength(2));
      expect(bodies[0], orderedEquals(bodies[1]));
      final decoded =
          jsonDecode(utf8.decode(bodies[0])) as Map<String, Object?>;
      expect(decoded.keys.toList(), <String>[
        'schemaVersion',
        'ticketId',
        'runId',
        'packHash',
        'finishedAtMs',
        'served',
        'answers',
      ]);
      expect(decoded.containsKey('payload_sha256'), isFalse);
      expect(
        fixture.transport.requests.first.headers['content-type'],
        'application/json; charset=utf-8',
      );
      expect(
        fixture.transport.requests.first.uri.path,
        '/api/lb/v1/runs/run_1/result',
      );
    });

    test('submit errors surface typed problem details', () async {
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(
          429,
          <String, Object?>{
            'code': 'rate_limited',
            'rejectReason': '',
            'detail': 'slow down',
            'retryAfter': 21,
          },
          headers: const {'retry-after': '21'},
        ),
      );
      final failure = await _expectFailure(
        fixture.client.submitResult('run_1', _payload()),
      );
      expect(failure.statusCode, 429);
      expect(failure.code, 'rate_limited');
      expect(failure.retryAfterSeconds, 21);
      expect(failure.rejectReason, isNull);
      expect(failure.detail, 'slow down');
      expect(failure.isRateLimited, isTrue);
    });

    test('getResult parses every state and rejects unknown states', () async {
      var response = jsonResponse(200, <String, Object?>{
        'runId': 'run_1',
        'state': 'open',
        'retryAfter': 5,
      });
      final fixture = buildFixture(handler: (_) async => response);
      var result = await fixture.client.getResult('run_1');
      expect(result.state, LeaderboardRunState.open);
      expect(result.retryAfterSeconds, 5);
      expect(result.isSettled, isFalse);
      response = jsonResponse(200, <String, Object?>{
        'runId': 'run_1',
        'state': 'settled',
        'initialStatus': 'rejected',
        'status': 'rejected',
        'rejectReason': 'event_invalid',
      });
      result = await fixture.client.getResult('run_1');
      expect(result.isSettled, isTrue);
      expect(result.isRejected, isTrue);
      expect(result.rejectReason, 'event_invalid');
      response = jsonResponse(200, <String, Object?>{
        'runId': 'run_1',
        'state': 'bogus',
      });
      final failure = await _expectFailure(fixture.client.getResult('run_1'));
      expect(failure.code, LeaderboardErrorCodes.invalidResponse);
      expect(failure.statusCode, 200);
    });

    test('getRunDetail parses result, served and answers', () async {
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(200, <String, Object?>{
          'runId': 'run_1',
          'status': 'verified',
          'visibility': 'public',
          'result': <String, Object?>{
            'initialStatus': 'verified',
            'status': 'verified',
            'reviewReason': null,
            'verifiedScore': 10,
            'verifiedQsoCount': 2,
            'normalizedScore': 0.5,
            'rejectReason': null,
          },
          'finishedAtMs': kDurationMs,
          'served': <Object?>[
            <String, Object?>{'ordinal': 0, 'atMs': 100},
          ],
          'answers': <Object?>[
            <String, Object?>{
              'ordinal': 0,
              'atMs': 500,
              'callsign': 'JA1ABC',
              'exchange': '1',
            },
          ],
        }),
      );
      final detail = await fixture.client.getRunDetail('run_1');
      expect(detail.runId, 'run_1');
      expect(detail.status, 'verified');
      expect(detail.visibility, 'public');
      expect(detail.result!.verifiedScore, 10);
      expect(detail.finishedAtMs, kDurationMs);
      expect(detail.served.single.ordinal, 0);
      expect(detail.answers.single.callsign, 'JA1ABC');
    });

    test('getRunDetail accepts a missing result object', () async {
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(200, <String, Object?>{
          'runId': 'run_1',
          'status': 'quarantined',
          'visibility': 'public',
          'result': null,
          'finishedAtMs': 4,
          'served': <Object?>[],
          'answers': <Object?>[],
        }),
      );
      final detail = await fixture.client.getRunDetail('run_1');
      expect(detail.result, isNull);
      expect(detail.served, isEmpty);
      expect(detail.answers, isEmpty);
    });
  });

  group('error decoding and malformed bodies', () {
    test('problem body fields are decoded strictly with fallbacks', () async {
      var response = textResponse(502, '<html>bad gateway</html>');
      final fixture = buildFixture(handler: (_) async => response);
      var failure = await _expectFailure(fixture.client.getMe());
      expect(failure.statusCode, 502);
      expect(failure.code, LeaderboardErrorCodes.unexpectedResponse);
      expect(failure.retryAfterSeconds, isNull);
      expect(failure.detail, isNull);
      response = jsonResponse(
        400,
        <String, Object?>{'code': 42, 'retryAfter': -1},
        headers: const {'retry-after': 'bad'},
      );
      failure = await _expectFailure(fixture.client.getMe());
      expect(failure.code, LeaderboardErrorCodes.unexpectedResponse);
      expect(failure.retryAfterSeconds, isNull);
      response = jsonResponse(
        400,
        <String, Object?>{'code': 'bad_request'},
        headers: const {'retry-after': '-3'},
      );
      failure = await _expectFailure(fixture.client.getMe());
      expect(failure.code, 'bad_request');
      expect(failure.retryAfterSeconds, isNull);
      response = textResponse(
        400,
        '{"code":"bad_request"}',
        headers: const {'retry-after': ' 9 '},
      );
      failure = await _expectFailure(fixture.client.getMe());
      expect(failure.retryAfterSeconds, 9);
    });

    test('empty or non-JSON success bodies become invalid_response', () async {
      final fixture = buildFixture(
        handler: (_) async => textResponse(200, '   '),
      );
      var failure = await _expectFailure(fixture.client.getMe());
      expect(failure.code, LeaderboardErrorCodes.invalidResponse);
      expect(failure.statusCode, 200);
      fixture.transport.handler = (_) async => textResponse(200, '{broken');
      failure = await _expectFailure(fixture.client.getMe());
      expect(failure.code, LeaderboardErrorCodes.invalidResponse);
      fixture.transport.handler = (_) async => LeaderboardHttpResponse(
        statusCode: 200,
        headers: const <String, String>{},
        body: Uint8List.fromList(<int>[0xff, 0xfe]),
      );
      failure = await _expectFailure(fixture.client.getMe());
      expect(failure.code, LeaderboardErrorCodes.invalidResponse);
    });

    test(
      'malformed pending and rejected bodies become invalid_response',
      () async {
        final fixture = buildFixture(
          handler: (_) async => textResponse(202, 'not-json'),
        );
        var failure = await _expectFailure(
          fixture.client.submitResult('run_1', _payload()),
        );
        expect(failure.code, LeaderboardErrorCodes.invalidResponse);
        fixture.transport.handler = (_) async =>
            jsonResponse(202, <String, Object?>{'state': 'open'});
        failure = await _expectFailure(
          fixture.client.submitResult('run_1', _payload()),
        );
        expect(failure.code, LeaderboardErrorCodes.invalidResponse);
        fixture.transport.handler = (_) async =>
            jsonResponse(422, <String, Object?>{'code': 7});
        failure = await _expectFailure(
          fixture.client.submitResult('run_1', _payload()),
        );
        expect(failure.code, LeaderboardErrorCodes.invalidResponse);
      },
    );

    test('strict DTO parsing rejects unknown or missing fields', () async {
      final fixture = buildFixture(
        handler: (_) async => jsonResponse(200, <String, Object?>{
          'challenge': 'tok',
          'expiresAt': 1,
          'difficultyBits': 1,
          'extra': true,
        }),
      );
      var failure = await _expectFailure(fixture.client.fetchChallenge());
      expect(failure.code, LeaderboardErrorCodes.invalidResponse);
      fixture.transport.handler = (_) async =>
          jsonResponse(200, <String, Object?>{
            'publicId': 'pb',
            'callsignVerified': 'not-bool',
            'hideCallsign': false,
            'quota': <String, Object?>{
              'limit': 3,
              'used': 0,
              'remaining': 3,
              'resetsAt': 1,
            },
          });
      failure = await _expectFailure(fixture.client.getMe());
      expect(failure.code, LeaderboardErrorCodes.invalidResponse);
      expect(fixture.transport.requests, hasLength(2));
      expect(failure.toString().contains('token'), isFalse);
      expect(failure.detail, isNull);
      expect(failure.rejectReason, isNull);
    });
  });
}

LeaderboardDimensions defaultLeaderboardQueryDimensions() {
  return defaultLeaderboardDimensions();
}
